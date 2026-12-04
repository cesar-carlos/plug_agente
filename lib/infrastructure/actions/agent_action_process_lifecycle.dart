import 'dart:async';
import 'dart:io';

import 'package:plug_agente/core/constants/agent_action_process_constants.dart';
import 'package:plug_agente/core/logger/app_logger.dart';
import 'package:plug_agente/core/utils/powershell_command_line.dart';
import 'package:plug_agente/domain/actions/actions.dart';
import 'package:plug_agente/domain/actions/i_agent_action_process_observer.dart';
import 'package:plug_agente/domain/repositories/agent_action_execution_metrics_collector.dart';
import 'package:plug_agente/infrastructure/actions/action_command_normalizer.dart';
import 'package:plug_agente/infrastructure/actions/action_process_output_capture.dart';
import 'package:plug_agente/infrastructure/actions/action_process_stdin_setup.dart';
import 'package:plug_agente/infrastructure/actions/action_resource_diagnostics.dart';
import 'package:plug_agente/infrastructure/actions/agent_action_process_failure_cause.dart';
import 'package:plug_agente/infrastructure/actions/agent_action_process_invocation_diagnostics.dart';
import 'package:plug_agente/infrastructure/actions/agent_action_process_kill_guard.dart';
import 'package:plug_agente/infrastructure/actions/agent_action_process_killer.dart';
import 'package:plug_agente/infrastructure/actions/agent_action_process_starter.dart';
import 'package:plug_agente/infrastructure/actions/agent_action_process_tree_controller.dart';
import 'package:plug_agente/infrastructure/actions/windows_silent_action_process.dart';
import 'package:result_dart/result_dart.dart';

class AgentActionProcessFailureMessages {
  const AgentActionProcessFailureMessages({
    required this.processStartMessage,
    required this.processRuntimeMessage,
    required this.processStartUserMessage,
    required this.processRuntimeUserMessage,
    this.processExceptionCode,
  });

  final String processStartMessage;
  final String processRuntimeMessage;
  final String processStartUserMessage;
  final String processRuntimeUserMessage;
  final String? processExceptionCode;
}

class AgentActionProcessLifecycle {
  AgentActionProcessLifecycle({
    required ActionProcessStdinSetup stdinSetup,
    AgentActionProcessStarter? processStarter,
    AgentActionRedactor redactor = const AgentActionRedactor(),
    Duration outputCaptureDrainTimeout = const Duration(seconds: 5),
    DateTime Function()? now,
    AgentActionProcessTreeController? processTreeController,
    AgentActionExecutionMetricsCollector? metrics,
    IAgentActionProcessObserver? liveProcesses,
    bool? Function()? renderingEnabled,
    void Function(String executionId)? onUnconfirmedCleanup,
    void Function(String executionId)? onConfirmedCleanup,
  }) : _liveProcesses = liveProcesses,
       _onUnconfirmedCleanup = onUnconfirmedCleanup,
       _onConfirmedCleanup = onConfirmedCleanup,
       _renderingEnabled = renderingEnabled,
       _usesDefaultStarter = processStarter == null,
       _stdinSetup = stdinSetup,
       _processStarter = processStarter ?? Process.start,
       _redactor = redactor,
       _outputCaptureDrainTimeout = outputCaptureDrainTimeout,
       _now = now ?? DateTime.now,
       _processTreeController = processTreeController ?? WindowsJobObjectProcessTreeController(),
       _metrics = metrics;

  final IAgentActionProcessObserver? _liveProcesses;
  final void Function(String executionId)? _onUnconfirmedCleanup;
  final void Function(String executionId)? _onConfirmedCleanup;
  final bool? Function()? _renderingEnabled;
  final bool _usesDefaultStarter;
  final ActionProcessStdinSetup _stdinSetup;
  final AgentActionProcessStarter _processStarter;
  final AgentActionRedactor _redactor;
  final Duration _outputCaptureDrainTimeout;
  final DateTime Function() _now;
  final AgentActionProcessTreeController _processTreeController;
  final AgentActionExecutionMetricsCollector? _metrics;
  final Map<String, _ActiveProcess> _activeProcessesByExecutionId = <String, _ActiveProcess>{};
  final Set<String> _killedExecutionIds = <String>{};

  /// Diagnostic sampling only; not a contractual SLA for resource reporting.
  static const Duration _resourceDiagnosticsInterval = Duration(seconds: 20);

  Future<Result<AgentActionProcessResult>> execute({
    required String executionId,
    required AgentActionDefinition definition,
    required AgentActionExecutionRequest request,
    required AgentActionCommandInvocation invocation,
    required String? workingDirectory,
    required String? contextHash,
    required Map<String, String> processEnvironment,
    required bool includeParentEnvironment,
    required ProcessStartMode startMode,
    required AgentActionProcessFailureMessages failureMessages,
  }) async {
    final effectiveInvocation = invocation;
    AgentActionProcessTreeLease? processTreeLease;
    Result<void> cleanupResult = const Success(unit);
    var retainOwnership = false;
    ActionProcessOutputCaptureSession? stdoutCapture;
    ActionProcessOutputCaptureSession? stderrCapture;
    Timer? resourceDiagnosticsTimer;
    Future<Result<AgentActionProcessResult>> run() async {
      const unconfirmedExit =
          'Nao foi possivel confirmar o encerramento da acao. O controle permanece ate o processo terminar.';
      const treeStillActive = 'A arvore de processos da acao ainda esta ativa. O controle permanece ate ela terminar.';
      Result<AgentActionProcessResult> stillRunning(int pid, String userMessage, {Exception? cause}) {
        retainOwnership = true;
        _retainUnconfirmed(executionId);
        return Failure(
          ActionRuntimeFailure.withContext(
            message: 'The action process tree is still running.',
            cause: cause == null
                ? null
                : AgentActionProcessFailureCause.fromException(phase: 'process_runtime', error: cause),
            code: AgentActionFailureCode.killFailed,
            context: {
              'action_id': definition.id,
              'execution_id': executionId,
              'pid': pid,
              'reason': AgentActionProcessConstants.processRuntimeErrorReason,
              'user_message': userMessage,
            },
          ),
        );
      }

      try {
        final startedAt = _now();
        final deadline = definition.policies.timeout.deadlineFrom(startedAt);
        late final Process process;
        try {
          process = await _startBeforeDeadline(
            capture: definition.policies.capture,
            requiresStdin: definition.policies.context.injectionMode == AgentActionContextInjectionMode.stdin,
            deadline: deadline,
            executable: effectiveInvocation.executable,
            arguments: effectiveInvocation.arguments,
            workingDirectory: workingDirectory,
            environment: processEnvironment.isEmpty ? null : processEnvironment,
            includeParentEnvironment: includeParentEnvironment,
            runInShell: effectiveInvocation.runInShell,
            mode: startMode,
          );
        } on TimeoutException catch (error) {
          _metrics?.recordProcessTimeout();
          return Failure(
            _timeoutFailure(
              definition: definition,
              phase: 'start_process',
              cause: error,
              failureMessages: failureMessages,
            ),
          );
        } on _LateProcessStartException catch (error) {
          _activeProcessesByExecutionId[executionId] = _ActiveProcess(
            error.process,
            const _UnattachedProcessLease(),
          );
          return stillRunning(error.process.pid, unconfirmedExit);
        } on Exception catch (error) {
          _metrics?.recordProcessSpawnFailure();
          return Failure(
            ActionRuntimeFailure.withContext(
              message: failureMessages.processStartMessage,
              cause: AgentActionProcessFailureCause.fromException(
                phase: 'start_process',
                error: error,
              ),
              code: failureMessages.processExceptionCode,
              context: {
                'action_id': definition.id,
                ...AgentActionProcessInvocationDiagnostics.forInvocation(
                  invocation: effectiveInvocation,
                  capturePolicy: definition.policies.capture,
                ),
                'phase': 'start_process',
                'reason': AgentActionProcessConstants.processStartFailedReason,
                'user_message': failureMessages.processStartUserMessage,
              },
            ),
          );
        }

        final treeResult = await _processTreeController.attach(process);
        if (treeResult.isError()) {
          _metrics?.recordProcessTreeAttachFailure();
          process.kill();
          _activeProcessesByExecutionId[executionId] = _ActiveProcess(
            process,
            const _UnattachedProcessLease(),
          );
          if (await _peekCompletedExit(process) == null) {
            return stillRunning(process.pid, unconfirmedExit);
          }
          return Failure(treeResult.exceptionOrNull()!);
        }
        processTreeLease = treeResult.getOrThrow();
        _metrics?.recordProcessStarted(_now().difference(startedAt));
        final activeProcess = _ActiveProcess(process, processTreeLease!);
        _activeProcessesByExecutionId[executionId] = activeProcess;
        final stdoutFuture = stdoutCapture = ActionProcessOutputCaptureSession(
          process.stdout,
          isEnabled: definition.policies.capture.captureStdout,
          maxBytes: definition.policies.capture.maxCapturedOutputBytes,
          encoding: definition.policies.encoding.stdout,
          redactor: _redactor,
          redactBeforePersisting: definition.policies.capture.redactBeforePersisting,
        );
        final stderrFuture = stderrCapture = ActionProcessOutputCaptureSession(
          process.stderr,
          isEnabled: definition.policies.capture.captureStderr,
          maxBytes: definition.policies.capture.maxCapturedOutputBytes,
          encoding: definition.policies.encoding.stderr,
          redactor: _redactor,
          redactBeforePersisting: definition.policies.capture.redactBeforePersisting,
        );

        final controller = _processTreeController;
        Result<Duration> readCpu() => controller is WindowsJobObjectProcessTreeController
            ? controller.readCpu(processTreeLease!)
            : Failure(ActionRuntimeFailure('Medição de CPU indisponível neste executor.'));
        resourceDiagnosticsTimer = _startResourceDiagnostics(
          actionId: definition.id,
          executionId: executionId,
          pid: process.pid,
          startedAt: startedAt,
          readCpu: readCpu,
        );
        activeProcess
          ..resourceDiagnostics = resourceDiagnosticsTimer
          ..stdoutCapture = stdoutCapture
          ..stderrCapture = stderrCapture;
        final monitor = _liveProcesses;
        if (monitor != null) {
          final recorded = await monitor.started(
            AgentActionLiveProcess(
              executionId: executionId,
              actionId: definition.id,
              pid: process.pid,
              executable: effectiveInvocation.executable,
              startedAt: startedAt,
              cpuLimitPercent: controller is WindowsJobObjectProcessTreeController ? controller.cpuLimitPercent : 0,
              readCpu: readCpu,
            ),
          );
          if (recorded.isError()) return Failure(recorded.exceptionOrNull()!);
        }
        final diagnostics = AgentActionProcessInvocationDiagnostics.forInvocation(
          invocation: effectiveInvocation,
          capturePolicy: definition.policies.capture,
        );
        if (process is WindowsSilentActionProcess) process.resume();
        final stdinSetupResult = await _stdinSetup.configure(
          process: process,
          definition: definition,
          request: request,
          actionId: definition.id,
          diagnostics: diagnostics,
          ioTimeout: _remainingUntil(deadline),
        );
        if (stdinSetupResult.isError()) {
          await _abortStartedProcess(
            process: process,
            processTreeLease: processTreeLease!,
            stdoutFuture: stdoutFuture,
            stderrFuture: stderrFuture,
          );
          if (await _readExitCode(process) == null) {
            return stillRunning(process.pid, unconfirmedExit);
          }
          final stdinTreeDrained = await _awaitJobDrained(
            lease: processTreeLease!,
            definition: definition,
            executionId: executionId,
            pid: process.pid,
            terminateWhileWaiting: true,
          );
          if (!stdinTreeDrained) {
            return stillRunning(process.pid, treeStillActive);
          }
          return Failure(stdinSetupResult.exceptionOrNull()!);
        }

        var timedOut = false;
        var killed = false;
        var exitObserved = false;
        final config = definition.config;
        final supportsUnlimitedRuntime =
            definition.type == AgentActionType.developer ||
            definition.type == AgentActionType.script ||
            definition.type == AgentActionType.executable ||
            (config is CommandLineActionConfig && PowerShellCommandLine.tryParseInlineCommand(config.command) != null);
        final enforceRuntimeTimeout = !supportsUnlimitedRuntime || definition.policies.timeout.killMainProcessOnTimeout;
        Future<bool> requestTimeoutTermination() async {
          await activeProcess.cancellationRequest;
          if (_killedExecutionIds.contains(executionId)) return true;
          if (!timedOut) _metrics?.recordProcessTimeout();
          timedOut = true;
          _logOwnership(
            definition: definition,
            executionId: executionId,
            pid: process.pid,
            stage: 'timeout_requested',
            extra: {'timeout_requested': true, 'killed': false},
          );
          if (definition.policies.timeout.killMainProcessOnTimeout) {
            killed = await _terminateProcessTree(process, processTreeLease!);
            if (!killed) {
              killed = process.kill();
            }
            if (killed) {
              _killedExecutionIds.add(executionId);
            } else {
              _logOwnership(
                definition: definition,
                executionId: executionId,
                pid: process.pid,
                stage: 'termination_failed',
                extra: {'failure_code': AgentActionFailureCode.killFailed, 'killed': false},
              );
            }
          }
          return definition.policies.timeout.killMainProcessOnTimeout;
        }

        final executionTimeout = _remainingUntil(deadline);
        int? exitCode;
        try {
          exitCode = enforceRuntimeTimeout ? await process.exitCode.timeout(executionTimeout) : await process.exitCode;
          exitObserved = true;
        } on TimeoutException {
          await requestTimeoutTermination();
          // Timeout is not native completion. Keep this execution until the
          // root process exits, including when termination was refused.
          final observedExit = await _readExitCode(
            process,
            retryTermination: definition.policies.timeout.killMainProcessOnTimeout
                ? () async {
                    if (!killed) await requestTimeoutTermination();
                  }
                : null,
          );
          if (observedExit == null) {
            return stillRunning(process.pid, unconfirmedExit);
          }
          exitCode = observedExit;
          exitObserved = true;
          _logOwnership(
            definition: definition,
            executionId: executionId,
            pid: process.pid,
            stage: 'waiting_for_exit',
            extra: {'waiting_for_exit': true, 'killed': killed, 'exit_code': exitCode},
          );
        }
        if (!exitObserved) {
          return stillRunning(process.pid, unconfirmedExit);
        }
        await activeProcess.cancellationRequest;
        final treeDrained = await _awaitJobDrained(
          lease: processTreeLease!,
          definition: definition,
          executionId: executionId,
          pid: process.pid,
          deadline: enforceRuntimeTimeout && !timedOut ? deadline : null,
          onDeadline: requestTimeoutTermination,
          terminateWhileWaiting: timedOut && definition.policies.timeout.killMainProcessOnTimeout,
        );
        if (!treeDrained) {
          return stillRunning(process.pid, treeStillActive);
        }
        await activeProcess.cancellationRequest;
        killed = killed || _killedExecutionIds.contains(executionId);

        final finishedAt = _now();
        final stdout = await _awaitCapturedOutput(stdoutFuture, timeout: _outputCaptureDrainTimeout);
        final stderr = await _awaitCapturedOutput(stderrFuture, timeout: _outputCaptureDrainTimeout);

        AppLogger.operational(
          'Agent action execution finished',
          context: {
            'action_id': definition.id,
            'execution_id': executionId,
            'pid': process.pid,
            'duration_ms': finishedAt.difference(startedAt).inMilliseconds,
            'exit_code': exitCode,
            'timed_out': timedOut,
            'killed': killed,
            'stdout_truncated': stdout.isTruncated,
            'stderr_truncated': stderr.isTruncated,
            'agent_process_current_rss_bytes': ProcessInfo.currentRss,
            'agent_process_max_rss_bytes': ProcessInfo.maxRss,
          },
        );

        return Success(
          AgentActionProcessResult(
            status: _statusFor(
              definition: definition,
              executionId: executionId,
              exitCode: exitCode,
              timedOut: timedOut,
              killed: killed,
            ),
            pid: process.pid,
            exitCode: exitCode,
            processStartedAt: startedAt,
            finishedAt: finishedAt,
            processExecutable: effectiveInvocation.executable,
            processArgumentCount: effectiveInvocation.arguments.length,
            processCommandPreview: AgentActionProcessInvocationDiagnostics.logSafeCommandPreview(
              invocation: effectiveInvocation,
              capturePolicy: definition.policies.capture,
            ),
            stdout: stdout,
            stderr: stderr,
            contextHash: contextHash,
            timedOut: timedOut,
            killed: killed,
            redactionApplied: definition.policies.capture.redactBeforePersisting,
          ),
        );
      } on Exception catch (error) {
        final active = _activeProcessesByExecutionId[executionId];
        if (active != null &&
            (await _peekCompletedExit(active.process) == null || !_jobHasNoRemainingProcesses(active.treeLease))) {
          _logOwnership(
            definition: definition,
            executionId: executionId,
            pid: active.process.pid,
            stage: 'runtime_exit_unconfirmed',
            extra: {
              'failure_code': AgentActionFailureCode.killFailed,
              'error_type': error.runtimeType.toString(),
              'waiting_for_exit': true,
            },
          );
          return stillRunning(active.process.pid, unconfirmedExit, cause: error);
        }
        return Failure(
          ActionRuntimeFailure.withContext(
            message: failureMessages.processRuntimeMessage,
            cause: AgentActionProcessFailureCause.fromException(
              phase: 'process_runtime',
              error: error,
            ),
            context: {
              'action_id': definition.id,
              ...AgentActionProcessInvocationDiagnostics.forInvocation(
                invocation: effectiveInvocation,
                capturePolicy: definition.policies.capture,
              ),
              'phase': 'process_runtime',
              'reason': AgentActionProcessConstants.processRuntimeErrorReason,
              'user_message': failureMessages.processRuntimeUserMessage,
            },
          ),
        );
      } finally {
        final active = _activeProcessesByExecutionId[executionId];
        if (!retainOwnership && processTreeLease != null) {
          final released = await _processTreeController.release(processTreeLease!);
          if (released.isError()) {
            retainOwnership = true;
            _retainUnconfirmed(executionId);
            cleanupResult = released;
          }
        }
        if (retainOwnership) {
          // The queue slot and process registry stay occupied until a later
          // cancel confirms that the native tree is gone.
          active?.retained = true;
        } else {
          resourceDiagnosticsTimer?.cancel();
          _liveProcesses?.finished(executionId);
          _activeProcessesByExecutionId.remove(executionId);
          _killedExecutionIds.remove(executionId);
          try {
            await Future.wait([
              if (stdoutCapture != null) stdoutCapture!.cancel(),
              if (stderrCapture != null) stderrCapture!.cancel(),
            ]);
          } on Exception catch (error) {
            cleanupResult = Failure(
              ActionRuntimeFailure.withContext(
                message: 'Failed to close action output streams.',
                cause: error,
                context: const {
                  'reason': 'process_output_cleanup_failed',
                  'user_message': 'Falha ao finalizar a captura de saida da acao.',
                },
              ),
            );
          }
        }
      }
    }

    final result = await run();
    if (cleanupResult.isError()) return Failure(cleanupResult.exceptionOrNull()!);
    return result;
  }

  Future<Result<AgentActionCancellationResult>> cancel({
    required String executionId,
    int? expectedPid,
    String? expectedProcessExecutable,
    DateTime? expectedProcessStartedAt,
  }) async {
    final activeProcess = _activeProcessesByExecutionId[executionId];
    if (activeProcess == null) {
      return Failure(
        ActionNotFoundFailure.withContext(
          message: 'Action execution process is not active.',
          code: AgentActionFailureCode.processNotActive,
          context: {
            'execution_id': executionId,
            'reason': AgentActionProcessConstants.processNotActiveReason,
            'user_message': 'Nao existe processo ativo para esta execucao.',
          },
        ),
      );
    }

    final validationFailure = AgentActionProcessKillGuard.validateBeforeKill(
      executionId: executionId,
      process: activeProcess.process,
      expectedPid: expectedPid,
      expectedProcessExecutable: expectedProcessExecutable,
      expectedProcessStartedAt: expectedProcessStartedAt,
    );
    if (validationFailure != null) {
      return Failure(validationFailure);
    }

    // Last-chunk cancel: the root already exited and the job is empty. Do not
    // claim a kill. Remaining job members, and ownership retained after
    // unconfirmed cleanup, still require explicit termination or confirmation.
    final peekedExit = await _peekCompletedExit(activeProcess.process);
    if (!activeProcess.retained && peekedExit != null && _jobHasNoRemainingProcesses(activeProcess.treeLease)) {
      return Failure(_alreadyExitedFailure(executionId: executionId, pid: activeProcess.process.pid));
    }

    final request = activeProcess.cancellationRequest ??= _requestProcessCancellation(
      executionId,
      activeProcess,
    );
    final cancellation = await request;
    if (identical(activeProcess.cancellationRequest, request)) {
      activeProcess.cancellationRequest = null;
    }
    if (cancellation.isError()) {
      return Failure(cancellation.exceptionOrNull()!);
    }

    if (await _readExitCode(activeProcess.process) == null ||
        !await _awaitJobDrained(
          lease: activeProcess.treeLease,
          executionId: executionId,
          pid: activeProcess.process.pid,
          terminateWhileWaiting: true,
        )) {
      return Failure(
        ActionRuntimeFailure.withContext(
          message: 'The action process tree is still running.',
          code: AgentActionFailureCode.killFailed,
          context: {
            'execution_id': executionId,
            'pid': activeProcess.process.pid,
            'reason': AgentActionProcessConstants.processRuntimeErrorReason,
            'user_message': 'A arvore de processos da acao ainda esta ativa. O controle permanece ate ela terminar.',
          },
        ),
      );
    }

    if (activeProcess.retained) {
      final released = await _releaseRetainedProcess(executionId, activeProcess);
      if (released.isError()) return Failure(released.exceptionOrNull()!);
    }
    return Success(
      AgentActionCancellationResult(
        executionId: executionId,
        status: AgentActionExecutionStatus.killed,
        killed: true,
        pid: activeProcess.process.pid,
        message: activeProcess.treeLease.supportsTreeTermination
            ? 'Arvore de processos finalizada.'
            : 'Processo principal finalizado.',
      ),
    );
  }

  Future<Result<void>> _requestProcessCancellation(String executionId, _ActiveProcess activeProcess) async {
    final terminated = await _terminateProcessTree(activeProcess.process, activeProcess.treeLease);
    if (!terminated) {
      final killFailure = AgentActionProcessKiller.killMainProcess(
        executionId: executionId,
        process: activeProcess.process,
      );
      if (killFailure != null &&
          (killFailure.code != AgentActionFailureCode.processNotActive ||
              (!activeProcess.retained && _jobHasNoRemainingProcesses(activeProcess.treeLease)))) {
        return Failure(killFailure);
      }
    }
    _killedExecutionIds.add(executionId);
    return const Success(unit);
  }

  Future<void> _abortStartedProcess({
    required Process process,
    required AgentActionProcessTreeLease processTreeLease,
    required ActionProcessOutputCaptureSession stdoutFuture,
    required ActionProcessOutputCaptureSession stderrFuture,
  }) async {
    await _terminateProcessTree(process, processTreeLease);
    await _drainOutputCaptures(stdoutFuture, stderrFuture);
  }

  Future<void> _drainOutputCaptures(
    ActionProcessOutputCaptureSession stdoutFuture,
    ActionProcessOutputCaptureSession stderrFuture,
  ) async {
    await Future.wait([
      _awaitCapturedOutput(stdoutFuture, timeout: _outputCaptureDrainTimeout),
      _awaitCapturedOutput(stderrFuture, timeout: _outputCaptureDrainTimeout),
    ]);
  }

  Future<AgentActionCapturedOutput> _awaitCapturedOutput(
    ActionProcessOutputCaptureSession capture, {
    required Duration timeout,
  }) => capture.result.timeout(timeout, onTimeout: capture.cancel);

  /// Logs own-process RSS and the action job's cumulative CPU while it runs,
  /// so sustained resource growth is visible without live process inspection.
  Timer _startResourceDiagnostics({
    required String actionId,
    required String executionId,
    required int pid,
    required DateTime startedAt,
    required Result<Duration> Function() readCpu,
  }) {
    final resources = ActionResourceDiagnostics(renderingEnabled: _renderingEnabled);
    void sample() {
      final baseContext = {
        'action_id': actionId,
        'execution_id': executionId,
        'pid': pid,
        'elapsed_ms': _now().difference(startedAt).inMilliseconds,
      };
      readCpu().fold(
        (cpu) => AppLogger.operational(
          'Agent action resource sample',
          context: {
            ...baseContext,
            ...resources.sample(jobCpu: cpu, actionPid: pid),
          },
        ),
        (failure) => AppLogger.operational(
          'Agent action resource sample',
          context: {
            ...baseContext,
            ...resources.sample(actionPid: pid),
            'action_job_cpu_error': failure is ActionFailure ? failure.message : '$failure',
          },
        ),
      );
    }

    sample();
    return Timer.periodic(_resourceDiagnosticsInterval, (_) => sample());
  }

  Future<Process> _startBeforeDeadline({
    required AgentActionCapturePolicy capture,
    required bool requiresStdin,
    required DateTime deadline,
    required String executable,
    required List<String> arguments,
    required String? workingDirectory,
    required Map<String, String>? environment,
    required bool includeParentEnvironment,
    required bool runInShell,
    required ProcessStartMode mode,
  }) async {
    final remaining = _remainingUntil(deadline);
    if (remaining <= Duration.zero) {
      throw TimeoutException('Process start deadline elapsed.');
    }

    // Explicit shell launches retain Process.start semantics.
    // Native readers forward only the bounded prefix, even for enabled capture.
    // Stdin injection stays on this path so output draining does not return to
    // the calling isolate.
    final captureBytes = capture.maxCapturedOutputBytes > 0 ? capture.maxCapturedOutputBytes : 1;
    final start = _usesDefaultStarter && Platform.isWindows && !runInShell
        ? WindowsSilentActionProcess.start(
            executable,
            arguments,
            startSuspended: true,
            workingDirectory: workingDirectory,
            environment: environment,
            includeParentEnvironment: includeParentEnvironment,
            captureStdoutBytes: capture.captureStdout ? captureBytes : 0,
            captureStderrBytes: capture.captureStderr ? captureBytes : 0,
            requiresStdin: requiresStdin,
          )
        : _processStarter(
            executable,
            arguments,
            workingDirectory: workingDirectory,
            environment: environment,
            includeParentEnvironment: includeParentEnvironment,
            runInShell: runInShell,
            mode: mode,
          );
    try {
      return await start.timeout(remaining);
    } on TimeoutException {
      final lateProcess = await _claimTimedOutStart(start);
      if (lateProcess != null) {
        throw _LateProcessStartException(lateProcess);
      }
      throw TimeoutException('Process start deadline elapsed.');
    }
  }

  /// Claims a process that appears after the start deadline so the queue can
  /// keep the stop control. A start future that never completes stays
  /// fire-and-forget; that window cannot be owned.
  Future<Process?> _claimTimedOutStart(Future<Process> start) async {
    try {
      final process = await start.timeout(AgentActionProcessConstants.lateProcessStartConfirmation);
      process.kill();
      if (await _peekCompletedExit(process) != null) {
        return null;
      }
      return process;
    } on TimeoutException {
      _stopStartWhenAvailable(start);
      return null;
    } on Object catch (error) {
      AppLogger.operational(
        'Agent action late process could not be claimed',
        context: {'error': error.runtimeType.toString()},
      );
      return null;
    }
  }

  void _stopStartWhenAvailable(Future<Process> start) {
    unawaited(
      start
          .then<void>((process) async {
            process.kill();
            try {
              await process.exitCode;
            } on Object catch (error) {
              AppLogger.operational(
                'Agent action late process was not confirmed dead',
                context: {'error': error.runtimeType.toString()},
              );
            }
          })
          .catchError((Object error) {
            AppLogger.operational(
              'Agent action late process could not be stopped',
              context: {'error': error.runtimeType.toString()},
            );
          }),
    );
  }

  /// Waits until the job reports no members. A count failure keeps ownership
  /// instead of treating the root exit as completion of the tree.
  ///
  /// [terminateWhileWaiting] retries termination after an explicit kill
  /// request. A clean root exit leaves surviving members running so the UI
  /// keeps the stop control until they exit or an enforced deadline is reached.
  Future<bool> _awaitJobDrained({
    required AgentActionProcessTreeLease lease,
    required String executionId,
    required int pid,
    AgentActionDefinition? definition,
    DateTime? deadline,
    Future<bool> Function()? onDeadline,
    bool terminateWhileWaiting = false,
  }) async {
    var nextLogAt = _now();
    var deadlineHandled = false;
    var shouldTerminate = terminateWhileWaiting;
    while (true) {
      final count = _processTreeController.activeProcessCount(lease);
      if (count.isError()) {
        _logOwnership(
          definition: definition,
          executionId: executionId,
          pid: pid,
          stage: 'job_count_unavailable',
          extra: {'failure_code': AgentActionFailureCode.killFailed, 'waiting_for_exit': true},
        );
        return false;
      }
      final active = count.getOrThrow();
      if (active <= 0) return true;
      if (!_now().isBefore(nextLogAt)) {
        _logOwnership(
          definition: definition,
          executionId: executionId,
          pid: pid,
          stage: 'waiting_for_exit',
          extra: {'job_active_processes': active, 'waiting_for_exit': true},
        );
        nextLogAt = _now().add(const Duration(seconds: 5));
      }
      if (!deadlineHandled && deadline != null && onDeadline != null && !_now().isBefore(deadline)) {
        deadlineHandled = true;
        shouldTerminate = await onDeadline();
      } else if (shouldTerminate) {
        final termination = await _processTreeController.terminate(lease);
        if (termination.isError()) {
          _logOwnership(
            definition: definition,
            executionId: executionId,
            pid: pid,
            stage: 'termination_failed',
            extra: {'failure_code': AgentActionFailureCode.killFailed, 'waiting_for_exit': true},
          );
        } else {
          _killedExecutionIds.add(executionId);
        }
      }
      await Future<void>.delayed(const Duration(milliseconds: 200));
    }
  }

  Future<int?> _readExitCode(Process process, {Future<void> Function()? retryTermination}) async {
    try {
      if (retryTermination == null) return await process.exitCode;
      while (true) {
        try {
          return await process.exitCode.timeout(const Duration(milliseconds: 200));
        } on TimeoutException {
          await retryTermination();
        }
      }
    } on Object {
      return null;
    }
  }

  Future<int?> _peekCompletedExit(Process process) async {
    try {
      return await process.exitCode
          .then<int?>((code) => code)
          .timeout(
            Duration.zero,
            onTimeout: () => null,
          );
    } on Object {
      return null;
    }
  }

  bool _jobHasNoRemainingProcesses(AgentActionProcessTreeLease lease) {
    if (!lease.supportsTreeTermination) return true;
    final count = _processTreeController.activeProcessCount(lease);
    return count.isSuccess() && count.getOrThrow() <= 0;
  }

  ActionFailure _alreadyExitedFailure({required String executionId, required int pid}) {
    return ActionNotFoundFailure.withContext(
      message: 'Action execution process is no longer running.',
      code: AgentActionFailureCode.processNotActive,
      context: {
        'execution_id': executionId,
        'pid': pid,
        'reason': AgentActionProcessConstants.processNotActiveReason,
        'user_message': 'O processo principal desta execucao ja havia terminado.',
      },
    );
  }

  Future<Result<void>> _releaseRetainedProcess(String executionId, _ActiveProcess active) async {
    final released = await _processTreeController.release(active.treeLease);
    if (released.isError()) return released;
    active.resourceDiagnostics?.cancel();
    _liveProcesses?.finished(executionId);
    _activeProcessesByExecutionId.remove(executionId);
    _killedExecutionIds.remove(executionId);
    try {
      await Future.wait([
        if (active.stdoutCapture != null) active.stdoutCapture!.cancel(),
        if (active.stderrCapture != null) active.stderrCapture!.cancel(),
      ]);
    } on Object catch (error) {
      AppLogger.operational(
        'Agent action retained output capture could not be closed',
        context: {'execution_id': executionId, 'error': error.runtimeType.toString()},
      );
    }
    final confirm = _onConfirmedCleanup;
    if (confirm != null) {
      try {
        confirm(executionId);
      } on Object catch (error) {
        AppLogger.operational(
          'Agent action could not release confirmed queue ownership',
          context: {'execution_id': executionId, 'error': error.runtimeType.toString()},
        );
      }
    }
    return const Success(unit);
  }

  void _retainUnconfirmed(String executionId) {
    final retain = _onUnconfirmedCleanup;
    if (retain == null) return;
    try {
      retain(executionId);
    } on Object catch (error) {
      AppLogger.operational(
        'Agent action could not retain queue ownership',
        context: {'execution_id': executionId, 'error': error.runtimeType.toString()},
      );
    }
  }

  void _logOwnership({
    required String executionId,
    required int pid,
    required String stage,
    AgentActionDefinition? definition,
    Map<String, Object?> extra = const {},
  }) {
    AppLogger.operational(
      'Agent action process ownership',
      context: {
        if (definition != null) 'action_id': definition.id,
        'execution_id': executionId,
        'pid': pid,
        'stage': stage,
        ...extra,
      },
    );
  }

  Future<bool> _terminateProcessTree(Process process, AgentActionProcessTreeLease lease) async {
    if (lease.supportsTreeTermination) {
      final result = await _processTreeController.terminate(lease);
      if (result.isSuccess()) {
        _metrics?.recordProcessTreeTermination();
        return true;
      }
      return false;
    }
    return process.kill();
  }

  Duration _remainingUntil(DateTime deadline) {
    final remaining = deadline.difference(_now());
    return remaining.isNegative ? Duration.zero : remaining;
  }

  ActionTimeoutFailure _timeoutFailure({
    required AgentActionDefinition definition,
    required String phase,
    required TimeoutException cause,
    required AgentActionProcessFailureMessages failureMessages,
  }) {
    return ActionTimeoutFailure.withContext(
      message: failureMessages.processRuntimeMessage,
      cause: AgentActionProcessFailureCause.fromException(phase: phase, error: cause),
      code: AgentActionFailureCode.executionTimedOut,
      context: {
        'action_id': definition.id,
        'phase': phase,
        'reason': AgentActionProcessConstants.processRuntimeErrorReason,
        'user_message': failureMessages.processRuntimeUserMessage,
      },
    );
  }

  AgentActionExecutionStatus _statusFor({
    required AgentActionDefinition definition,
    required String executionId,
    required int? exitCode,
    required bool timedOut,
    required bool killed,
  }) {
    if (timedOut && definition.policies.timeout.killMainProcessOnTimeout) {
      return AgentActionExecutionStatus.timedOut;
    }
    if (killed || _killedExecutionIds.contains(executionId)) {
      return AgentActionExecutionStatus.killed;
    }
    if (timedOut) {
      return AgentActionExecutionStatus.failed;
    }
    if (exitCode == null) {
      return AgentActionExecutionStatus.unknown;
    }
    if (definition.policies.exitCode.isAccepted(exitCode)) {
      return AgentActionExecutionStatus.succeeded;
    }

    return AgentActionExecutionStatus.failed;
  }
}

final class _ActiveProcess {
  _ActiveProcess(this.process, this.treeLease);
  final Process process;
  final AgentActionProcessTreeLease treeLease;
  Timer? resourceDiagnostics;
  ActionProcessOutputCaptureSession? stdoutCapture;
  ActionProcessOutputCaptureSession? stderrCapture;
  bool retained = false;
  Future<Result<void>>? cancellationRequest;
}

final class _UnattachedProcessLease implements AgentActionProcessTreeLease {
  const _UnattachedProcessLease();

  @override
  bool get supportsTreeTermination => false;
}

final class _LateProcessStartException implements Exception {
  const _LateProcessStartException(this.process);

  final Process process;
}
