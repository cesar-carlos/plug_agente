import 'dart:async';
import 'dart:developer' as developer;

import 'package:plug_agente/application/actions/action_trigger_schedule_calculator.dart';
import 'package:plug_agente/application/actions/agent_action_failure_diagnostics.dart';
import 'package:plug_agente/application/actions/agent_action_trigger_definition_validator.dart';
import 'package:plug_agente/application/use_cases/dispatch_agent_action_trigger.dart';
import 'package:plug_agente/core/config/feature_flags.dart';
import 'package:plug_agente/core/constants/agent_action_gate_constants.dart';
import 'package:plug_agente/core/constants/agent_action_trigger_constants.dart';
import 'package:plug_agente/domain/actions/actions.dart';
import 'package:plug_agente/domain/repositories/i_agent_action_repository.dart';
import 'package:plug_agente/domain/repositories/i_agent_action_scheduler_instance_lock.dart';
import 'package:result_dart/result_dart.dart';

abstract class AgentActionSchedulerTimer {
  void cancel();
}

typedef AgentActionSchedulerTimerFactory =
    AgentActionSchedulerTimer Function(
      Duration delay,
      void Function() callback,
    );

class AgentActionSchedulerIssue {
  const AgentActionSchedulerIssue({
    required this.triggerId,
    required this.message,
    this.code,
  });

  final String triggerId;
  final String message;
  final String? code;
}

class AgentActionSchedulerSnapshot {
  const AgentActionSchedulerSnapshot({
    required this.scheduledCount,
    required this.skippedCount,
    this.issues = const [],
  });

  final int scheduledCount;
  final int skippedCount;
  final List<AgentActionSchedulerIssue> issues;

  bool get hasIssues => issues.isNotEmpty;
}

class AgentActionTriggerScheduler {
  AgentActionTriggerScheduler(
    this._repository,
    this._dispatchTrigger, {
    AgentActionTriggerScheduleCalculator calculator = const AgentActionTriggerScheduleCalculator(),
    AgentActionSchedulerTimerFactory? timerFactory,
    FeatureFlags? featureFlags,
    IAgentActionSchedulerInstanceLock? schedulerInstanceLock,
    DateTime Function()? now,
  }) : _calculator = calculator,
       _timerFactory = timerFactory ?? _defaultTimerFactory,
       _featureFlags = featureFlags,
       _schedulerInstanceLock = schedulerInstanceLock,
       _now = now ?? DateTime.now;

  final IAgentActionRepository _repository;
  final DispatchAgentActionTrigger _dispatchTrigger;
  final AgentActionTriggerScheduleCalculator _calculator;
  final AgentActionSchedulerTimerFactory _timerFactory;
  final FeatureFlags? _featureFlags;
  final IAgentActionSchedulerInstanceLock? _schedulerInstanceLock;
  final DateTime Function() _now;
  final Map<String, AgentActionSchedulerTimer> _timersByTriggerId = <String, AgentActionSchedulerTimer>{};

  bool _started = false;
  bool _bootstrapDisabled = false;
  String? _lastStartIssueReason;
  int _scheduleGeneration = 0;
  final Map<String, int> _triggerRevisions = {};
  bool _appStartDispatchedThisProcess = false;
  bool _appCloseDispatchedThisProcess = false;
  Future<Result<int>>? _appStartDispatchInFlight;
  Future<Result<int>>? _appCloseDispatchInFlight;
  Future<void>? _lockReleaseInFlight;

  int get scheduledTimerCount => _timersByTriggerId.length;

  bool get isBootstrapDisabled => _bootstrapDisabled;

  bool get isTemporalSchedulerStarted => _started;

  /// Stable `AgentActionTriggerConstants.*Reason` when [start] did not arm temporal timers.
  String? get lastStartIssueReason => _lastStartIssueReason;

  Future<Result<AgentActionSchedulerSnapshot>> start() async {
    final featureGateResult = _ensureSchedulerFeatureGateAllows();
    if (featureGateResult.isError()) {
      _lastStartIssueReason = _reasonFromFailure(featureGateResult.exceptionOrNull()!);
      await _pauseScheduling();
      return Failure(featureGateResult.exceptionOrNull()!);
    }

    final operationalResult = _ensureSchedulerOperational();
    if (operationalResult.isError()) {
      _lastStartIssueReason = AgentActionTriggerConstants.schedulerBootstrapFailedReason;
      return Failure(operationalResult.exceptionOrNull()!);
    }

    if (_started) {
      return Success(
        AgentActionSchedulerSnapshot(
          scheduledCount: _timersByTriggerId.length,
          skippedCount: 0,
        ),
      );
    }

    await _awaitLockRelease();

    final lock = _schedulerInstanceLock;
    if (lock != null) {
      final lockResult = await lock.tryAcquire();
      if (lockResult.isError()) {
        _lastStartIssueReason = _reasonFromFailure(lockResult.exceptionOrNull()!);
        return Failure(lockResult.exceptionOrNull()!);
      }
    }

    _started = true;
    final reloadResult = await reloadTemporalTriggers();
    if (reloadResult.isError()) {
      if (_isTransientSchedulerGateFailure(reloadResult.exceptionOrNull())) {
        await _pauseScheduling();
        return reloadResult;
      }
      await _disableAfterBootstrapFailure();
      return reloadResult;
    }

    _lastStartIssueReason = null;
    return reloadResult;
  }

  Future<Result<AgentActionSchedulerSnapshot>> reloadTemporalTriggers() async {
    final featureGateResult = _ensureSchedulerFeatureGateAllows();
    if (featureGateResult.isError()) {
      await _pauseScheduling();
      return Failure(featureGateResult.exceptionOrNull()!);
    }

    final operationalResult = _ensureSchedulerOperational();
    if (operationalResult.isError()) {
      _cancelAllTimers();
      return Failure(operationalResult.exceptionOrNull()!);
    }

    if (!_started) {
      return const Success(
        AgentActionSchedulerSnapshot(
          scheduledCount: 0,
          skippedCount: 0,
        ),
      );
    }

    _cancelAllTimers();

    final triggersResult = await _repository.listTriggers(
      isEnabled: true,
      types: const {
        AgentActionTriggerType.once,
        AgentActionTriggerType.interval,
        AgentActionTriggerType.daily,
        AgentActionTriggerType.weekly,
        AgentActionTriggerType.monthly,
      },
    );
    if (triggersResult.isError()) {
      await _disableAfterBootstrapFailure();
      return Failure(triggersResult.exceptionOrNull()!);
    }

    final issues = <AgentActionSchedulerIssue>[];
    var skippedCount = 0;
    for (final trigger in triggersResult.getOrThrow()) {
      final scheduled = await _scheduleTemporalTrigger(trigger);
      scheduled.fold(
        (didSchedule) {
          if (!didSchedule) {
            skippedCount += 1;
          }
        },
        (failure) {
          skippedCount += 1;
          issues.add(_issueFor(trigger.id, failure));
        },
      );
    }

    return Success(
      AgentActionSchedulerSnapshot(
        scheduledCount: _timersByTriggerId.length,
        skippedCount: skippedCount,
        issues: issues,
      ),
    );
  }

  Future<Result<int>> dispatchAppStartTriggers() {
    final featureGateResult = _ensureLifecycleFeatureGateAllows();
    if (featureGateResult.isError()) {
      return Future<Result<int>>.syncValue(Failure(featureGateResult.exceptionOrNull()!));
    }

    final operationalResult = _ensureSchedulerOperational();
    if (operationalResult.isError()) {
      return Future<Result<int>>.syncValue(Failure(operationalResult.exceptionOrNull()!));
    }

    return _dispatchLifecycleTriggersOnce(
      type: AgentActionTriggerType.appStart,
      alreadyDispatched: () => _appStartDispatchedThisProcess,
      markDispatched: () => _appStartDispatchedThisProcess = true,
      inFlight: () => _appStartDispatchInFlight,
      setInFlight: (future) => _appStartDispatchInFlight = future,
    );
  }

  Future<Result<int>> dispatchAppCloseTriggers({
    Duration timeoutPerTrigger = AgentActionTriggerConstants.appCloseExecutionBudget,
  }) {
    final featureGateResult = _ensureLifecycleFeatureGateAllows();
    if (featureGateResult.isError()) {
      return Future<Result<int>>.syncValue(Failure(featureGateResult.exceptionOrNull()!));
    }

    final operationalResult = _ensureSchedulerOperational();
    if (operationalResult.isError()) {
      return Future<Result<int>>.syncValue(Failure(operationalResult.exceptionOrNull()!));
    }

    return _dispatchLifecycleTriggersOnce(
      type: AgentActionTriggerType.appClose,
      timeoutPerTrigger: timeoutPerTrigger,
      alreadyDispatched: () => _appCloseDispatchedThisProcess,
      markDispatched: () => _appCloseDispatchedThisProcess = true,
      inFlight: () => _appCloseDispatchInFlight,
      setInFlight: (future) => _appCloseDispatchInFlight = future,
    );
  }

  void resetAppCloseAfterMaintenance() {
    if (_appCloseDispatchInFlight != null) throw StateError('App-close triggers are still running');
    _appCloseDispatchedThisProcess = false;
  }

  void unscheduleTrigger(String triggerId) {
    _triggerRevisions[triggerId] = (_triggerRevisions[triggerId] ?? 0) + 1;
    _unscheduleTrigger(triggerId);
  }

  Future<Result<int>> dispatchExecutionTriggers(AgentActionExecution execution) async {
    if (!_started || _bootstrapDisabled) return const Success(0);
    final gate = _ensureSchedulerFeatureGateAllows();
    if (gate.isError()) return Failure(gate.exceptionOrNull()!);
    final AgentActionTriggerType type;
    switch (execution.status) {
      case AgentActionExecutionStatus.succeeded:
        type = AgentActionTriggerType.actionSucceeded;
      case AgentActionExecutionStatus.failed:
      case AgentActionExecutionStatus.timedOut:
        type = AgentActionTriggerType.actionFailed;
      default:
        return const Success(0);
    }
    final result = await _repository.listTriggers(isEnabled: true, types: {type});
    if (result.isError()) return Failure(result.exceptionOrNull()!);
    final inherited = execution.idempotencyKey?.split(':');
    final isEventExecution =
        execution.triggerType == AgentActionTriggerType.actionSucceeded ||
        execution.triggerType == AgentActionTriggerType.actionFailed;
    final root = isEventExecution && inherited != null && inherited.length == 3 && inherited.first == 'action-event'
        ? inherited[1]
        : execution.id;
    final generation = _scheduleGeneration;
    var count = 0;
    for (final trigger in result.getOrThrow()) {
      if (!_isSchedulingLive(generation)) break;
      if (trigger.schedule.sourceActionId?.trim() != execution.actionId || trigger.actionId == execution.actionId) {
        continue;
      }
      final dispatched = await _dispatchTrigger(
        triggerId: trigger.id,
        idempotencyKey: 'action-event:$root:${trigger.id}',
        traceId: execution.traceId,
      );
      if (dispatched.isError()) {
        _logSchedulerIssue('Failed to dispatch execution event trigger ${trigger.id}', dispatched.exceptionOrNull());
        continue;
      }
      count++;
      final saved = await _repository.updateTriggerRuntime(trigger, trigger.copyWith(lastRunAt: _now()));
      if (saved.isError()) _logSchedulerIssue('Failed to update event trigger ${trigger.id}', saved.exceptionOrNull());
    }
    return Success(count);
  }

  Future<Result<bool>> syncTrigger(AgentActionTrigger trigger) async {
    unscheduleTrigger(trigger.id);

    if (!_started || !trigger.isEnabled || !trigger.isTemporalTrigger) {
      return const Success(false);
    }

    final featureGateResult = _ensureSchedulerFeatureGateAllows();
    if (featureGateResult.isError()) {
      return Failure(featureGateResult.exceptionOrNull()!);
    }

    final operationalResult = _ensureSchedulerOperational();
    if (operationalResult.isError()) {
      return Failure(operationalResult.exceptionOrNull()!);
    }

    return _scheduleTemporalTrigger(trigger);
  }

  void stop() {
    unawaited(_pauseScheduling());
  }

  Future<void> _disableAfterBootstrapFailure() async {
    _bootstrapDisabled = true;
    _lastStartIssueReason = AgentActionTriggerConstants.schedulerBootstrapFailedReason;
    await _pauseScheduling();
  }

  Future<void> _pauseScheduling() async {
    _started = false;
    _scheduleGeneration += 1;
    _cancelAllTimers();
    await _releaseInstanceLock();
  }

  Future<void> _releaseInstanceLock() {
    final inFlight = _lockReleaseInFlight;
    if (inFlight != null) {
      return inFlight;
    }

    final lock = _schedulerInstanceLock;
    if (lock == null) {
      return Future<void>.value();
    }

    final release = lock.release().whenComplete(() {
      _lockReleaseInFlight = null;
    });
    _lockReleaseInFlight = release;
    return release;
  }

  Future<void> _awaitLockRelease() async {
    final inFlight = _lockReleaseInFlight;
    if (inFlight != null) {
      await inFlight;
    }
  }

  bool _isSchedulingLive(int generation) {
    return _started && !_bootstrapDisabled && generation == _scheduleGeneration;
  }

  bool _isTransientSchedulerGateFailure(Object? failure) {
    if (failure is! ActionAuthorizationFailure) {
      return false;
    }

    return failure.code == AgentActionFailureCode.maintenanceMode ||
        failure.code == AgentActionFailureCode.featureDisabled;
  }

  Future<Result<int>> _dispatchLifecycleTriggersOnce({
    required AgentActionTriggerType type,
    required bool Function() alreadyDispatched,
    required void Function() markDispatched,
    required Future<Result<int>>? Function() inFlight,
    required void Function(Future<Result<int>>? future) setInFlight,
    Duration? timeoutPerTrigger,
  }) {
    if (alreadyDispatched()) {
      return Future<Result<int>>.syncValue(const Success(0));
    }

    final existing = inFlight();
    if (existing != null) {
      return existing;
    }

    final future =
        _dispatchLifecycleTriggers(
          type,
          timeoutPerTrigger: timeoutPerTrigger,
        ).then((result) {
          if (result.isSuccess()) {
            markDispatched();
          }
          return result;
        });
    final tracked = future.whenComplete(() => setInFlight(null));
    setInFlight(tracked);
    return tracked;
  }

  static String? _reasonFromFailure(Object failure) {
    if (failure is ActionAuthorizationFailure) {
      final reason = failure.context['reason'];
      if (reason is String && reason.trim().isNotEmpty) {
        return reason.trim();
      }
    }

    return AgentActionTriggerConstants.schedulerBootstrapFailedReason;
  }

  Result<void> _ensureSchedulerOperational() {
    if (!_bootstrapDisabled) {
      return const Success(unit);
    }

    return Failure(
      ActionAuthorizationFailure.withContext(
        message: 'Agent action scheduler is disabled after bootstrap failure.',
        code: AgentActionFailureCode.schedulerBootstrapFailed,
        context: const {
          'reason': AgentActionTriggerConstants.schedulerBootstrapFailedReason,
          'user_message':
              'O agendador de acoes foi desativado apos falha na inicializacao. Reinicie o agente ou revise os gatilhos salvos.',
        },
      ),
    );
  }

  Result<void> _ensureLifecycleFeatureGateAllows() {
    final flags = _featureFlags;
    if (flags == null) {
      return const Success(unit);
    }

    if (!flags.enableAgentActions) {
      return Failure(
        ActionAuthorizationFailure.withContext(
          message: 'Agent action lifecycle triggers are disabled by feature flag.',
          code: AgentActionFailureCode.featureDisabled,
          context: const {
            'reason': AgentActionGateConstants.featureDisabledReason,
            'user_message': 'Os gatilhos de ciclo de vida das acoes estao desativados neste ambiente.',
          },
        ),
      );
    }

    if (flags.enableAgentActionsMaintenanceMode) {
      return Failure(
        ActionAuthorizationFailure.withContext(
          message: 'Agent action lifecycle triggers are blocked by maintenance mode.',
          code: AgentActionFailureCode.maintenanceMode,
          context: const {
            'reason': AgentActionGateConstants.maintenanceModeReason,
            'user_message': 'Os gatilhos de ciclo de vida estao bloqueados pelo modo de manutencao.',
          },
        ),
      );
    }

    return const Success(unit);
  }

  Result<void> _ensureSchedulerFeatureGateAllows() {
    final flags = _featureFlags;
    if (flags == null) {
      return const Success(unit);
    }

    if (!flags.enableAgentActions) {
      return Failure(
        ActionAuthorizationFailure.withContext(
          message: 'Agent action scheduler is disabled by feature flag.',
          code: AgentActionFailureCode.featureDisabled,
          context: const {
            'reason': AgentActionGateConstants.featureDisabledReason,
            'user_message': 'O agendador de acoes esta desativado neste ambiente.',
          },
        ),
      );
    }

    if (flags.enableAgentActionsMaintenanceMode) {
      return Failure(
        ActionAuthorizationFailure.withContext(
          message: 'Agent action scheduler is blocked by maintenance mode.',
          code: AgentActionFailureCode.maintenanceMode,
          context: const {
            'reason': AgentActionGateConstants.maintenanceModeReason,
            'user_message': 'O agendador de acoes esta bloqueado pelo modo de manutencao.',
          },
        ),
      );
    }

    return const Success(unit);
  }

  Future<Result<bool>> _scheduleTemporalTrigger(
    AgentActionTrigger trigger, {
    AgentActionTrigger? expected,
  }) async {
    if (!_started) {
      return const Success(false);
    }

    final generation = _scheduleGeneration;
    final revision = _triggerRevisions[trigger.id] ?? 0;
    final effectiveTrigger = trigger.type == AgentActionTriggerType.interval && trigger.schedule.startAt == null
        ? trigger.copyWith(
            schedule: trigger.schedule.copyWith(
              startAt: trigger.createdAt ?? trigger.lastScheduledAt ?? _now(),
            ),
          )
        : trigger;
    final decisionResult = _calculator.nextRun(
      trigger: effectiveTrigger,
      now: _now(),
    );
    if (decisionResult.isError()) {
      return Failure(decisionResult.exceptionOrNull()!);
    }

    final nextRunAt = decisionResult.getOrThrow().nextRunAt;
    if (nextRunAt == null) {
      final cleared = await _repository.updateTriggerRuntime(
        expected ?? trigger,
        effectiveTrigger.copyWith(clearNextRunAt: true),
      );
      if (cleared.isError()) return Failure(cleared.exceptionOrNull()!);
      return const Success(false);
    }

    final updatedTrigger = effectiveTrigger.copyWith(nextRunAt: nextRunAt);
    final saveResult = await _repository.updateTriggerRuntime(expected ?? trigger, updatedTrigger);
    if (saveResult.isError()) {
      return Failure(saveResult.exceptionOrNull()!);
    }

    if (!saveResult.getOrThrow() || !_isTriggerLive(trigger.id, generation, revision)) return const Success(false);
    _timersByTriggerId[trigger.id]?.cancel();
    _timersByTriggerId[trigger.id] = _timerFactory(
      _delayUntil(nextRunAt),
      () => unawaited(_dispatchAndReschedule(trigger.id, nextRunAt, generation, revision)),
    );
    return const Success(true);
  }

  Future<void> _dispatchAndReschedule(
    String triggerId,
    DateTime scheduledAt,
    int generation,
    int revision,
  ) async {
    if (!_isTriggerLive(triggerId, generation, revision)) return;
    _unscheduleTrigger(triggerId);

    final featureGateResult = _ensureSchedulerFeatureGateAllows();
    if (featureGateResult.isError()) {
      await _pauseScheduling();
      return;
    }

    final operationalResult = _ensureSchedulerOperational();
    if (operationalResult.isError()) {
      return;
    }

    final dispatchResult = await _dispatchTrigger(
      triggerId: triggerId,
      scheduledAt: scheduledAt,
    );
    if (!_isTriggerLive(triggerId, generation, revision)) {
      return;
    }

    if (dispatchResult.isError()) {
      final failure = dispatchResult.exceptionOrNull();
      final reason = failure is ActionFailure ? failure.context['reason'] : null;
      if (reason != AgentActionGateConstants.actionNotActiveReason) {
        _logSchedulerIssue(
          'Failed to dispatch scheduled agent action trigger $triggerId',
          failure,
        );
      }
    }

    final freshTriggerResult = await _repository.getTrigger(triggerId);
    if (!_isTriggerLive(triggerId, generation, revision)) {
      return;
    }
    if (freshTriggerResult.isError()) {
      _logSchedulerIssue(
        'Failed to reload agent action trigger $triggerId after dispatch',
        freshTriggerResult.exceptionOrNull(),
      );
      return;
    }

    final freshTrigger = freshTriggerResult.getOrThrow();
    if (!freshTrigger.isEnabled || !freshTrigger.isTemporalTrigger) {
      return;
    }

    var updatedTrigger = freshTrigger.copyWith(
      lastScheduledAt: scheduledAt,
      clearNextRunAt: true,
    );
    if (dispatchResult.isSuccess()) {
      updatedTrigger = updatedTrigger.copyWith(lastRunAt: _now());
    }

    final rescheduleResult = await _scheduleTemporalTrigger(updatedTrigger, expected: freshTrigger);
    if (rescheduleResult.isError()) {
      _logSchedulerIssue(
        'Failed to reschedule agent action trigger $triggerId',
        rescheduleResult.exceptionOrNull(),
      );
    }
  }

  Future<Result<int>> _dispatchLifecycleTriggers(
    AgentActionTriggerType type, {
    Duration? timeoutPerTrigger,
  }) async {
    final triggersResult = await _repository.listTriggers(
      isEnabled: true,
      types: {type},
    );
    if (triggersResult.isError()) {
      return Failure(triggersResult.exceptionOrNull()!);
    }

    var dispatchedCount = 0;
    for (final trigger in triggersResult.getOrThrow()) {
      final canDispatchResult = await _canDispatchLifecycleTrigger(
        trigger,
        timeoutPerTrigger: timeoutPerTrigger,
      );
      if (canDispatchResult.isError()) {
        _logSchedulerIssue(
          'Skipped lifecycle trigger ${trigger.id}',
          canDispatchResult.exceptionOrNull(),
        );
        continue;
      }
      if (!canDispatchResult.getOrThrow()) {
        continue;
      }

      final dispatchFuture = _dispatchTrigger(triggerId: trigger.id);
      final dispatchResult = timeoutPerTrigger == null
          ? await dispatchFuture
          : await dispatchFuture.timeout(
              timeoutPerTrigger,
              onTimeout: () => Failure(
                ActionTimeoutFailure.withContext(
                  message: 'Action lifecycle trigger dispatch timed out.',
                  code: AgentActionFailureCode.lifecycleTriggerTimeout,
                  context: {
                    'trigger_id': trigger.id,
                    'trigger_type': trigger.type.name,
                    'timeout_ms': timeoutPerTrigger.inMilliseconds,
                    'reason': AgentActionTriggerConstants.lifecycleTriggerTimeoutReason,
                    'user_message': 'O gatilho de fechamento excedeu o tempo limite e foi interrompido.',
                  },
                ),
              ),
            );
      if (dispatchResult.isSuccess()) {
        dispatchedCount += 1;
        final saved = await _repository.updateTriggerRuntime(trigger, trigger.copyWith(lastRunAt: _now()));
        if (saved.isError()) {
          _logSchedulerIssue('Failed to update lifecycle trigger ${trigger.id}', saved.exceptionOrNull());
        }
      } else {
        _logSchedulerIssue(
          'Failed to dispatch lifecycle trigger ${trigger.id}',
          dispatchResult.exceptionOrNull(),
        );
      }
    }

    return Success(dispatchedCount);
  }

  Future<Result<bool>> _canDispatchLifecycleTrigger(
    AgentActionTrigger trigger, {
    required Duration? timeoutPerTrigger,
  }) async {
    if (trigger.type != AgentActionTriggerType.appClose || timeoutPerTrigger == null) {
      return const Success(true);
    }

    final actionId = trigger.actionId.trim();
    if (actionId.isEmpty) {
      return Failure(
        ActionValidationFailure.withContext(
          message: 'Action trigger references a blank action id.',
          code: AgentActionFailureCode.triggerActionIdBlank,
          context: {
            'trigger_id': trigger.id,
            'reason': AgentActionTriggerConstants.blankActionIdReason,
            'user_message': 'O gatilho referencia uma acao invalida. Corrija o cadastro do gatilho.',
          },
        ),
      );
    }

    final definitionResult = await _repository.getDefinition(actionId);
    if (definitionResult.isError()) {
      return Failure(definitionResult.exceptionOrNull()!);
    }

    final definition = definitionResult.getOrThrow();
    if (definition.policies.timeout.maxRuntime > timeoutPerTrigger) {
      return Failure(
        ActionValidationFailure.withContext(
          message: 'Action app-close trigger cannot run because maxRuntime exceeds the shutdown budget.',
          code: AgentActionFailureCode.appCloseRuntimeTooLong,
          context: {
            'trigger_id': trigger.id,
            'action_id': actionId,
            'max_runtime_ms': definition.policies.timeout.maxRuntime.inMilliseconds,
            'shutdown_budget_ms': timeoutPerTrigger.inMilliseconds,
            'reason': AgentActionTriggerConstants.appCloseRuntimeTooLongReason,
            'user_message':
                'A acao nao foi executada no fechamento porque o tempo maximo configurado e maior que o limite permitido para encerrar o app.',
          },
        ),
      );
    }

    final compatibility = const AgentActionTriggerDefinitionValidator().validate(trigger, definition);
    if (compatibility.isError()) return Failure(compatibility.exceptionOrNull()!);

    return const Success(true);
  }

  Duration _delayUntil(DateTime nextRunAt) {
    final delay = nextRunAt.difference(_now());
    if (delay.isNegative) {
      return Duration.zero;
    }

    return delay;
  }

  bool _isTriggerLive(String id, int generation, int revision) =>
      _isSchedulingLive(generation) && (_triggerRevisions[id] ?? 0) == revision;

  void _unscheduleTrigger(String triggerId) {
    _timersByTriggerId.remove(triggerId)?.cancel();
  }

  void _cancelAllTimers() {
    for (final timer in _timersByTriggerId.values) {
      timer.cancel();
    }
    _timersByTriggerId.clear();
  }

  void _logSchedulerIssue(String message, Object? error) {
    developer.log(
      message,
      name: 'agent_action_trigger_scheduler',
      level: 900,
      error: error,
    );
  }

  AgentActionSchedulerIssue _issueFor(
    String triggerId,
    Object failure,
  ) {
    if (failure is ActionFailure) {
      return AgentActionSchedulerIssue(
        triggerId: triggerId,
        message: AgentActionFailureDiagnosticsResolver.userMessage(failure),
        code: failure.code,
      );
    }

    return AgentActionSchedulerIssue(
      triggerId: triggerId,
      message: AgentActionFailureDiagnosticsResolver.userMessage(failure),
    );
  }

  static AgentActionSchedulerTimer _defaultTimerFactory(
    Duration delay,
    void Function() callback,
  ) {
    return _DartAgentActionSchedulerTimer(Timer(delay, callback));
  }
}

class _DartAgentActionSchedulerTimer implements AgentActionSchedulerTimer {
  const _DartAgentActionSchedulerTimer(this._timer);

  final Timer _timer;

  @override
  void cancel() {
    _timer.cancel();
  }
}
