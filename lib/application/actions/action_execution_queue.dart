import 'dart:async';
import 'dart:collection';

import 'package:plug_agente/core/constants/agent_action_queue_constants.dart';
import 'package:plug_agente/domain/actions/actions.dart';
import 'package:plug_agente/domain/repositories/action_execution_queue_metrics_collector.dart';
import 'package:plug_agente/domain/services/i_update_maintenance_gate.dart';
import 'package:result_dart/result_dart.dart';

typedef AgentActionQueuedTask<T extends Object> = Future<Result<T>> Function();

class AgentActionQueueRequest<T extends Object> {
  const AgentActionQueueRequest({
    required this.actionId,
    required this.executionId,
    required this.policies,
    required this.task,
    this.idempotencyKey,
  });

  final String actionId;
  final String executionId;
  final String? idempotencyKey;
  final AgentActionDefinitionPolicies policies;
  final AgentActionQueuedTask<T> task;
}

class ActionExecutionQueue {
  ActionExecutionQueue({ActionExecutionQueueMetricsCollector? metrics, IUpdateMaintenanceGate? maintenanceGate})
    : _metrics = metrics,
      _maintenanceGate = maintenanceGate;

  final IUpdateMaintenanceGate? _maintenanceGate;

  final ActionExecutionQueueMetricsCollector? _metrics;

  final Map<String, int> _runningByActionId = <String, int>{};
  final Map<String, Set<String>> _runningExecutionIdsByActionId = <String, Set<String>>{};
  final Set<String> _unconfirmedCleanup = {};
  final Map<String, Stopwatch> _runningElapsed = {};

  /// Keeps ownership after a native cleanup failure. I/O cleanup stays here
  /// until the caller confirms the native outcome. A confirmed process-tree
  /// exit releases the slot through [releaseConfirmedExecution].
  void retainUnconfirmedExecution(String executionId) {
    if (!_runningExecutionIdsByActionId.values.any((ids) => ids.contains(executionId))) {
      throw StateError('Only running executions can retain a queue slot.');
    }
    _unconfirmedCleanup.add(executionId);
  }

  /// Releases a slot held by [retainUnconfirmedExecution] after native death
  /// was observed. Unknown executions are left untouched.
  void releaseConfirmedExecution(String executionId) {
    if (!_unconfirmedCleanup.remove(executionId)) return;
    String? actionId;
    for (final entry in _runningExecutionIdsByActionId.entries) {
      if (entry.value.contains(executionId)) {
        actionId = entry.key;
        break;
      }
    }
    if (actionId == null) return;
    _endRunning(actionId, executionId);
    _completeIdleWaitersIfNeeded();
    _completeDrainedIfIdle();
    if (!_disposed) _drain(actionId);
  }

  bool _hasUnconfirmedCleanup(String actionId) =>
      _runningExecutionIdsByActionId[actionId]?.any(_unconfirmedCleanup.contains) ?? false;
  final Map<String, Queue<_PendingActionTask<Object>>> _pendingByActionId =
      <String, Queue<_PendingActionTask<Object>>>{};
  final Map<String, Future<Result<Object>>> _idempotentResults = <String, Future<Result<Object>>>{};
  final List<Completer<void>> _idleWaiters = <Completer<void>>[];

  bool _disposed = false;
  String? _maintenanceOperation;

  void pauseAdmissionForMaintenance(String operationId) {
    if (_maintenanceOperation != null && _maintenanceOperation != operationId) {
      throw StateError('Action maintenance already belongs to another operation');
    }
    _maintenanceOperation = operationId;
  }

  void resumeAdmissionAfterMaintenance(String operationId) {
    if (_maintenanceOperation == operationId) _maintenanceOperation = null;
  }

  Completer<void>? _drainedCompleter;

  int get runningCount => _runningByActionId.values.fold(0, (total, count) => total + count);

  bool isActionRunning(String actionId) => (_runningByActionId[actionId] ?? 0) > 0;

  Iterable<String> get runningActionIds => _runningByActionId.keys;

  Set<String> runningExecutionIdsFor(String actionId) {
    return Set<String>.unmodifiable(_runningExecutionIdsByActionId[actionId] ?? const <String>{});
  }

  int get queuedCount => _pendingByActionId.values.fold(0, (total, queue) => total + queue.length);

  bool get isDisposed => _disposed;

  Result<AgentActionCancellationResult> cancelQueued({
    required String executionId,
  }) {
    if (_disposed) {
      return Failure(
        ActionQueueFailure.withContext(
          message: 'Action execution queue is disposed.',
          code: AgentActionFailureCode.queueDisposed,
          context: {
            'execution_id': executionId.trim(),
            'reason': AgentActionQueueConstants.queueDisposedReason,
            'user_message': 'The action queue was shut down and no longer accepts cancellations.',
          },
        ),
      );
    }

    final trimmedExecutionId = executionId.trim();
    for (final entry in _pendingByActionId.entries.toList(growable: false)) {
      final pending = entry.value.where((task) => task.request.executionId == trimmedExecutionId).firstOrNull;
      if (pending == null) {
        continue;
      }

      entry.value.remove(pending);
      if (entry.value.isEmpty) {
        _pendingByActionId.remove(entry.key);
      }
      pending.cancel();
      return Success(
        AgentActionCancellationResult(
          executionId: trimmedExecutionId,
          status: AgentActionExecutionStatus.cancelled,
          killed: false,
          message: 'Execution cancelled before starting.',
        ),
      );
    }

    return Failure(
      ActionNotFoundFailure.withContext(
        message: 'Queued action execution was not found.',
        code: AgentActionFailureCode.queueItemNotFound,
        context: {
          'execution_id': trimmedExecutionId,
          'reason': AgentActionQueueConstants.queuedExecutionNotFoundReason,
          'user_message': 'Execution not found in the action queue.',
        },
      ),
    );
  }

  /// Validates queue admission without enqueueing or running a task.
  ///
  /// Used by `agent.action.validateRun` to surface the same concurrency and
  /// depth limits as a real [enqueue] call.
  Result<void> validateRemoteAdmission({
    required String actionId,
    required AgentActionDefinitionPolicies policies,
  }) {
    final disposed = _disposedFailure(actionId: actionId);
    if (disposed != null) {
      return Failure(disposed);
    }

    final queuePolicy = policies.queue;
    if (queuePolicy.concurrencyBehavior == AgentActionConcurrencyBehavior.allowParallel ||
        _canRunNow(actionId, queuePolicy)) {
      return const Success(unit);
    }

    return switch (queuePolicy.concurrencyBehavior) {
      AgentActionConcurrencyBehavior.reject => () {
        _metrics?.recordConcurrencyReject();
        return Failure(
          ActionQueueFailure.withContext(
            message: 'Action execution would be rejected because the concurrency limit was reached.',
            code: AgentActionFailureCode.queueConcurrencyRejected,
            context: {
              'action_id': actionId,
              'reason': AgentActionQueueConstants.concurrencyLimitReachedReason,
              'user_message': 'The action is already running and the current policy rejects simultaneous executions.',
            },
          ),
        );
      }(),
      AgentActionConcurrencyBehavior.ignore => () {
        _metrics?.recordConcurrencyIgnore();
        return Failure(
          ActionQueueFailure.withContext(
            message: 'Action execution would be ignored because another execution is already running.',
            code: AgentActionFailureCode.queueIgnored,
            context: {
              'action_id': actionId,
              'reason': AgentActionQueueConstants.concurrencyIgnoreReason,
              'user_message':
                  'The action is already running and this request would be ignored by the configured policy.',
            },
          ),
        );
      }(),
      AgentActionConcurrencyBehavior.enqueue => _validateEnqueueHeadroom(actionId, queuePolicy.maxQueued),
      AgentActionConcurrencyBehavior.allowParallel => const Success(unit),
    };
  }

  Result<void> _validateEnqueueHeadroom(String actionId, int maxQueued) {
    final queue = _pendingByActionId[actionId];
    final depth = queue?.length ?? 0;
    if (depth >= maxQueued) {
      _metrics?.recordQueueDepthFull();
      return Failure(
        ActionQueueFailure.withContext(
          message: 'Action execution queue is full.',
          code: AgentActionFailureCode.queueFull,
          context: {
            'action_id': actionId,
            'max_queued': maxQueued,
            'reason': AgentActionQueueConstants.queueFullReason,
            'user_message': 'The action queue is full. Wait for a running execution to finish and try again.',
          },
        ),
      );
    }

    return const Success(unit);
  }

  Future<Result<T>> enqueue<T extends Object>(
    AgentActionQueueRequest<T> request,
  ) {
    final disposed = _disposedFailure(actionId: request.actionId);
    if (disposed != null) {
      return Future<Result<T>>.syncValue(Failure(disposed));
    }

    final idempotencyKey = _idempotencyKeyFor(
      actionId: request.actionId,
      idempotencyKey: request.idempotencyKey,
    );
    if (idempotencyKey != null) {
      final existing = _idempotentResults[idempotencyKey];
      if (existing != null) {
        _metrics?.recordIdempotentReplay();
        return existing.then((result) => result.fold((value) => Success(value as T), Failure.new));
      }
    }

    final scheduled = _schedule(request);
    if (idempotencyKey != null) {
      final stored = scheduled.then<Result<Object>>(
        (result) => result.fold<Result<Object>>(Success.new, Failure.new),
      );
      _idempotentResults[idempotencyKey] = stored;
      // Evict after completion so the map does not grow without bound over the
      // lifetime of a long-running desktop agent.
      unawaited(stored.whenComplete(() => _idempotentResults.remove(idempotencyKey)));
    }

    return scheduled;
  }

  Future<Result<T>> _schedule<T extends Object>(
    AgentActionQueueRequest<T> request,
  ) {
    final policy = request.policies.queue;
    if (policy.concurrencyBehavior == AgentActionConcurrencyBehavior.allowParallel ||
        _canRunNow(request.actionId, policy)) {
      return _runNow(request);
    }

    switch (policy.concurrencyBehavior) {
      case AgentActionConcurrencyBehavior.reject:
        _metrics?.recordConcurrencyReject();
        return Future<Result<T>>.syncValue(
          Failure(
            ActionQueueFailure.withContext(
              message: 'Action execution was rejected because the concurrency limit was reached.',
              code: AgentActionFailureCode.queueConcurrencyRejected,
              context: {
                'action_id': request.actionId,
                'reason': AgentActionQueueConstants.concurrencyLimitReachedReason,
                'user_message': 'The action is already running and the current policy rejects simultaneous executions.',
              },
            ),
          ),
        );
      case AgentActionConcurrencyBehavior.ignore:
        _metrics?.recordConcurrencyIgnore();
        return Future<Result<T>>.syncValue(
          Failure(
            ActionQueueFailure.withContext(
              message: 'Action execution was ignored because another execution is already running.',
              code: AgentActionFailureCode.queueIgnored,
              context: {
                'action_id': request.actionId,
                'reason': AgentActionQueueConstants.concurrencyIgnoreReason,
                'user_message': 'The action is already running and this request was ignored by the configured policy.',
              },
            ),
          ),
        );
      case AgentActionConcurrencyBehavior.enqueue:
        return _enqueuePending(request);
      case AgentActionConcurrencyBehavior.allowParallel:
        return _runNow(request);
    }
  }

  Future<Result<T>> _enqueuePending<T extends Object>(
    AgentActionQueueRequest<T> request,
  ) {
    if (_disposed) {
      return Future<Result<T>>.syncValue(Failure(_disposedFailure(actionId: request.actionId)!));
    }

    final queue = _pendingByActionId.putIfAbsent(request.actionId, Queue<_PendingActionTask<Object>>.new);
    if (queue.length >= request.policies.queue.maxQueued) {
      _metrics?.recordQueueDepthFull();
      return Future<Result<T>>.syncValue(
        Failure(
          ActionQueueFailure.withContext(
            message: 'Action execution queue is full.',
            code: AgentActionFailureCode.queueFull,
            context: {
              'action_id': request.actionId,
              'max_queued': request.policies.queue.maxQueued,
              'reason': AgentActionQueueConstants.queueFullReason,
              'user_message': 'The action queue is full. Wait for a running execution to finish and try again.',
            },
          ),
        ),
      );
    }

    final pending = _PendingActionTask<T>(
      request: request,
      metrics: _metrics,
      onTimeout: () => _removeTimedOutPending(request.actionId),
      blockers: () => [
        for (final id in runningExecutionIdsFor(request.actionId))
          {'execution_id': id, 'elapsed_ms': _runningElapsed[id]?.elapsedMilliseconds ?? 0},
      ],
    );
    queue.add(pending as _PendingActionTask<Object>);
    _metrics?.recordPendingEnqueued();
    _drain(request.actionId);
    return pending.future;
  }

  void _removeTimedOutPending(String actionId) {
    final queue = _pendingByActionId[actionId];
    if (queue == null) {
      return;
    }
    queue.removeWhere((pending) => pending.isCompleted);
    if (queue.isEmpty) {
      _pendingByActionId.remove(actionId);
    }
  }

  Future<Result<T>> _runNow<T extends Object>(
    AgentActionQueueRequest<T> request,
  ) async {
    if (_disposed) {
      return Failure(_disposedFailure(actionId: request.actionId)!);
    }

    _metrics?.recordRunStarted();
    _beginRunning(request.actionId, request.executionId);
    try {
      return await request.task();
    } on Object catch (error) {
      return Failure(_unexpectedTaskFailure(request, error));
    } finally {
      _endRunning(request.actionId, request.executionId);
      _completeIdleWaitersIfNeeded();
      _completeDrainedIfIdle();
      if (!_disposed) {
        _drain(request.actionId);
      }
    }
  }

  void _drain(String actionId) {
    if (_disposed) {
      return;
    }

    final queue = _pendingByActionId[actionId];
    if (queue == null || queue.isEmpty) {
      return;
    }

    while (queue.isNotEmpty && _canRunNow(actionId, queue.first.request.policies.queue)) {
      final pending = queue.removeFirst();
      if (pending.isCompleted) {
        continue;
      }

      // Increment running count BEFORE starting the task so _canRunNow reflects
      // reality for subsequent loop iterations. Without this, multiple slots can
      // be granted incorrectly when maxConcurrent > 1, because _PendingActionTask
      // does not update _runningByActionId on its own.
      _beginRunning(actionId, pending.request.executionId);

      // Decrement and drain again when the dequeued task finishes (success,
      // failure, timeout, or cancellation all resolve pending.future).
      unawaited(
        pending.future.whenComplete(() {
          _endRunning(actionId, pending.request.executionId);
          _completeIdleWaitersIfNeeded();
          _completeDrainedIfIdle();
          if (!_disposed) {
            _drain(actionId);
          }
        }),
      );

      pending.start();
    }

    if (queue.isEmpty) {
      _pendingByActionId.remove(actionId);
    }
  }

  void _beginRunning(String actionId, String executionId) {
    _runningElapsed[executionId] = Stopwatch()..start();
    _runningByActionId[actionId] = (_runningByActionId[actionId] ?? 0) + 1;
    (_runningExecutionIdsByActionId[actionId] ??= <String>{}).add(executionId);
  }

  void _endRunning(String actionId, String executionId) {
    if (_unconfirmedCleanup.contains(executionId)) return;
    _runningElapsed.remove(executionId)?.stop();
    final executionIds = _runningExecutionIdsByActionId[actionId];
    executionIds?.remove(executionId);
    if (executionIds != null && executionIds.isEmpty) {
      _runningExecutionIdsByActionId.remove(actionId);
    }

    final current = (_runningByActionId[actionId] ?? 1) - 1;
    if (current <= 0) {
      _runningByActionId.remove(actionId);
    } else {
      _runningByActionId[actionId] = current;
    }
  }

  bool _canRunNow(
    String actionId,
    AgentActionQueuePolicy policy,
  ) {
    return !_hasUnconfirmedCleanup(actionId) && (_runningByActionId[actionId] ?? 0) < policy.maxConcurrent;
  }

  String? _idempotencyKeyFor({
    required String actionId,
    required String? idempotencyKey,
  }) {
    final trimmed = idempotencyKey?.trim();
    if (trimmed == null || trimmed.isEmpty) {
      return null;
    }

    return '$actionId:$trimmed';
  }

  ActionQueueFailure? _disposedFailure({required String actionId}) {
    if (_hasUnconfirmedCleanup(actionId)) {
      return ActionQueueFailure.withContext(
        message: 'A previous execution still has unconfirmed native cleanup.',
        code: 'ACTION_IO_CLEANUP_UNKNOWN',
        context: const {'retryable': false},
      );
    }
    if (_maintenanceOperation != null && !(_maintenanceGate?.allowsInternalWork ?? false)) {
      return ActionQueueFailure.withContext(
        message: 'O agente está em preparação para manutenção.',
        code: AgentActionFailureCode.maintenanceMode,
        context: const {'reason': 'maintenance', 'retryable': true},
      );
    }
    if (!_disposed) {
      return null;
    }

    return ActionQueueFailure.withContext(
      message: 'Action execution queue is disposed.',
      code: AgentActionFailureCode.queueDisposed,
      context: {
        'action_id': actionId,
        'reason': AgentActionQueueConstants.queueDisposedReason,
        'user_message': 'The action queue was shut down and no longer accepts new executions.',
      },
    );
  }

  /// Disposes the queue and rejects new enqueues.
  ///
  /// Pending queued items are failed immediately with [AgentActionFailureCode.queueDisposed].
  /// In-flight executions continue until their tasks finish.
  void dispose() {
    if (_disposed) {
      _completeDrainedIfIdle();
      return;
    }

    _disposed = true;
    final pendingQueues = _pendingByActionId.values.toList(growable: false);
    _pendingByActionId.clear();
    for (final queue in pendingQueues) {
      while (queue.isNotEmpty) {
        queue.removeFirst().failDisposed();
      }
    }
    _completeIdleWaitersIfNeeded();
    _completeDrainedIfIdle();
  }

  /// Prevents new enqueues and waits for in-flight executions to finish.
  ///
  /// Pending items are failed immediately (same semantics as [dispose]).
  Future<Result<void>> disposeGracefully({
    Duration timeout = const Duration(seconds: 30),
  }) async {
    final completer = _drainedCompleter ??= Completer<void>();
    dispose();
    if (completer.isCompleted) {
      return const Success(unit);
    }

    try {
      await completer.future.timeout(timeout);
      return const Success(unit);
    } on TimeoutException catch (error) {
      return Failure(
        ActionQueueFailure.withContext(
          message: 'Action execution queue did not drain within ${timeout.inSeconds}s',
          code: AgentActionFailureCode.queueDisposed,
          cause: error,
          context: {
            'reason': AgentActionQueueConstants.queueDisposedReason,
            'timeout': true,
            'timeout_stage': 'shutdown',
            'timeout_seconds': timeout.inSeconds,
            'running_count': runningCount,
            'queued_count': queuedCount,
            'user_message': 'The action queue shut down before all running executions finished.',
          },
        ),
      );
    }
  }

  /// Waits until in-flight executions reach zero without disposing the queue.
  Future<Result<void>> waitForActiveWorkers({
    Duration timeout = const Duration(seconds: 30),
  }) async {
    if (runningCount == 0) {
      return const Success(unit);
    }

    final completer = Completer<void>();
    _idleWaiters.add(completer);
    try {
      await completer.future.timeout(timeout);
      return const Success(unit);
    } on TimeoutException catch (error) {
      return Failure(
        ActionQueueFailure.withContext(
          message: 'Action execution queue did not become idle within ${timeout.inSeconds}s',
          code: AgentActionFailureCode.queueTimeout,
          cause: error,
          context: {
            'reason': AgentActionQueueConstants.queueTimeoutReason,
            'timeout': true,
            'timeout_stage': 'idle_wait',
            'timeout_seconds': timeout.inSeconds,
            'running_count': runningCount,
            'queued_count': queuedCount,
            'user_message': 'Running action executions did not finish in time.',
          },
        ),
      );
    } finally {
      _idleWaiters.remove(completer);
    }
  }

  void _completeIdleWaitersIfNeeded() {
    if (runningCount > 0) {
      return;
    }

    final waiters = List<Completer<void>>.from(_idleWaiters);
    for (final waiter in waiters) {
      if (!waiter.isCompleted) {
        waiter.complete();
      }
    }
  }

  void _completeDrainedIfIdle() {
    final pending = _drainedCompleter;
    if (pending == null || pending.isCompleted) {
      return;
    }
    if (runningCount == 0 && queuedCount == 0) {
      pending.complete();
    }
  }
}

ActionRuntimeFailure _unexpectedTaskFailure<T extends Object>(
  AgentActionQueueRequest<T> request,
  Object error,
) {
  return ActionRuntimeFailure.withContext(
    message: 'Action execution task failed unexpectedly.',
    cause: error,
    context: {
      'action_id': request.actionId,
      'execution_id': request.executionId,
      'reason': 'unexpected_task_error',
      'user_message': 'A execucao da acao falhou de forma inesperada.',
    },
  );
}

class _PendingActionTask<T extends Object> {
  _PendingActionTask({
    required this.request,
    required this.metrics,
    required void Function() onTimeout,
    required this.blockers,
  }) : _enqueuedAt = DateTime.now(),
       _onTimeout = onTimeout {
    _timeoutTimer = Timer(request.policies.queue.queueTimeout, _completeTimeout);
  }

  final AgentActionQueueRequest<T> request;
  final ActionExecutionQueueMetricsCollector? metrics;
  final DateTime _enqueuedAt;
  final List<Map<String, Object>> Function() blockers;
  final void Function() _onTimeout;
  final Completer<Result<T>> _completer = Completer<Result<T>>();
  late final Timer _timeoutTimer;

  Future<Result<T>> get future => _completer.future;

  bool get isCompleted => _completer.isCompleted;

  void start() {
    if (_completer.isCompleted) {
      return;
    }
    _timeoutTimer.cancel();
    metrics?.recordPendingDequeueWaitTime(DateTime.now().difference(_enqueuedAt));
    unawaited(_run());
  }

  Future<void> _run() async {
    metrics?.recordRunStarted();
    try {
      final result = await request.task();
      if (!_completer.isCompleted) {
        _completer.complete(result);
      }
    } on Object catch (error) {
      if (!_completer.isCompleted) {
        _completer.complete(Failure(_unexpectedTaskFailure(request, error)));
      }
    }
  }

  void _completeTimeout() {
    if (_completer.isCompleted) {
      return;
    }
    metrics?.recordPendingWaitTimeout();
    _completer.complete(
      Failure(
        ActionQueueFailure.withContext(
          message: 'Action execution timed out while waiting in queue.',
          code: AgentActionFailureCode.queueTimeout,
          context: {
            'action_id': request.actionId,
            'queue_timeout_ms': request.policies.queue.queueTimeout.inMilliseconds,
            'phase': 'queue',
            'blocking_executions': blockers(),
            'reason': AgentActionQueueConstants.queueTimeoutReason,
            'user_message': 'The action waited too long in the queue and was not started.',
          },
        ),
      ),
    );
    _onTimeout();
  }

  void cancel() {
    if (_completer.isCompleted) {
      return;
    }
    _timeoutTimer.cancel();
    metrics?.recordPendingCancelled();
    _completer.complete(
      Failure(
        ActionQueueFailure.withContext(
          message: 'Action execution was cancelled while waiting in queue.',
          code: AgentActionFailureCode.queueCancelled,
          context: {
            'action_id': request.actionId,
            'execution_id': request.executionId,
            'reason': AgentActionQueueConstants.queueCancelledReason,
            'user_message': 'Execution cancelled before starting.',
          },
        ),
      ),
    );
  }

  void failDisposed() {
    if (_completer.isCompleted) {
      return;
    }
    _timeoutTimer.cancel();
    metrics?.recordPendingCancelled();
    _completer.complete(
      Failure(
        ActionQueueFailure.withContext(
          message: 'Action execution queue disposed before execution could start.',
          code: AgentActionFailureCode.queueDisposed,
          context: {
            'action_id': request.actionId,
            'execution_id': request.executionId,
            'reason': AgentActionQueueConstants.queueDisposedReason,
            'user_message': 'The action queue was shut down before this execution could start.',
          },
        ),
      ),
    );
  }
}
