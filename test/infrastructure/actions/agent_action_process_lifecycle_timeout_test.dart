import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:plug_agente/application/actions/action_execution_queue.dart';
import 'package:plug_agente/domain/actions/actions.dart';
import 'package:plug_agente/infrastructure/actions/action_command_normalizer.dart';
import 'package:plug_agente/infrastructure/actions/agent_action_process_lifecycle.dart';
import 'package:plug_agente/infrastructure/actions/agent_action_process_starter.dart';
import 'package:plug_agente/infrastructure/actions/agent_action_process_tree_controller.dart';
import 'package:result_dart/result_dart.dart';

import 'agent_action_process_runner_test_support.dart';

void main() {
  test('timeout waits for the root exit before reporting timedOut', () async {
    final process = _HoldProcess();
    final tree = _Tree();
    var completed = false;
    final pending = _execute(process, tree, maxRuntime: const Duration(milliseconds: 250)).whenComplete(
      () => completed = true,
    );

    await Future<void>.delayed(const Duration(milliseconds: 700));

    expect(completed, isFalse);
    expect(tree.terminateCalls, greaterThan(0));
    process.finish(-1);
    final result = await pending;
    expect(result.isSuccess(), isTrue);
    expect(result.getOrThrow().status, AgentActionExecutionStatus.timedOut);
    expect(result.getOrThrow().killed, isTrue);
    expect(result.getOrThrow().exitCode, -1);
  });

  test('does not report success while the job still has processes', () async {
    final process = _HoldProcess()..finish(0);
    final tree = _Tree()..active = 1;
    var completed = false;
    final pending = _execute(process, tree).whenComplete(() => completed = true);

    await Future<void>.delayed(const Duration(milliseconds: 150));

    expect(completed, isFalse);
    expect(tree.terminateCalls, 0);
    tree.active = 0;
    final result = await pending;
    expect(result.isSuccess(), isTrue);
    expect(result.getOrThrow().status, AgentActionExecutionStatus.succeeded);
  });

  test('failed job accounting keeps the queue slot and the cancel handle', () async {
    final queue = ActionExecutionQueue();
    final process = _HoldProcess()..finish(0);
    final tree = _Tree()..failCount = true;
    final lifecycle = AgentActionProcessLifecycle(
      stdinSetup: kTestActionProcessStdinSetup,
      processTreeController: tree,
      processStarter: _starter(process),
      onUnconfirmedCleanup: queue.retainUnconfirmedExecution,
      onConfirmedCleanup: queue.releaseConfirmedExecution,
    );
    final result = await queue.enqueue(
      AgentActionQueueRequest<AgentActionProcessResult>(
        actionId: 'action',
        executionId: 'execution-1',
        policies: const AgentActionDefinitionPolicies(),
        task: () => _execute(process, tree, lifecycle: lifecycle),
      ),
    );

    expect(result.isError(), isTrue);
    expect((result.exceptionOrNull()! as ActionFailure).code, AgentActionFailureCode.killFailed);
    expect(queue.isActionRunning('action'), isTrue);
    expect(queue.runningCount, 1);

    final blocked = await queue.enqueue(
      AgentActionQueueRequest<AgentActionProcessResult>(
        actionId: 'action',
        executionId: 'execution-2',
        policies: const AgentActionDefinitionPolicies(),
        task: () async => Failure(ActionRuntimeFailure('should not start')),
      ),
    );
    expect(blocked.isError(), isTrue);
    expect((blocked.exceptionOrNull()! as ActionFailure).code, 'ACTION_IO_CLEANUP_UNKNOWN');

    final unconfirmedCancel = await lifecycle.cancel(executionId: 'execution-1');
    expect(unconfirmedCancel.isError(), isTrue);
    expect((unconfirmedCancel.exceptionOrNull()! as ActionFailure).code, AgentActionFailureCode.killFailed);
    expect(queue.isActionRunning('action'), isTrue);

    tree.failCount = false;
    final confirmedCancel = await lifecycle.cancel(executionId: 'execution-1');
    expect(confirmedCancel.isSuccess(), isTrue);
    expect(confirmedCancel.getOrThrow().status, AgentActionExecutionStatus.killed);
    expect(queue.isActionRunning('action'), isFalse);
    expect(queue.runningCount, 0);
    expect((await lifecycle.cancel(executionId: 'execution-1')).isError(), isTrue);
  });

  test('cancel reports killed only after the root exits and the job is empty', () async {
    final process = _HoldProcess();
    final tree = _Tree()..active = 2;
    final lifecycle = AgentActionProcessLifecycle(
      stdinSetup: kTestActionProcessStdinSetup,
      processTreeController: tree,
      processStarter: _starter(process),
    );
    final pending = _execute(process, tree, lifecycle: lifecycle);
    await Future<void>.delayed(const Duration(milliseconds: 50));

    var cancelDone = false;
    final cancel = lifecycle.cancel(executionId: 'execution-1').whenComplete(() => cancelDone = true);
    await Future<void>.delayed(const Duration(milliseconds: 150));
    expect(cancelDone, isFalse);

    process.finish(0);
    await Future<void>.delayed(const Duration(milliseconds: 150));
    expect(cancelDone, isFalse);
    expect(tree.terminateCalls, greaterThan(0));

    tree.active = 0;
    final cancelResult = await cancel;
    expect(cancelResult.isSuccess(), isTrue);
    expect(cancelResult.getOrThrow().status, AgentActionExecutionStatus.killed);
    final runResult = await pending;
    expect(runResult.isSuccess(), isTrue);
    expect(runResult.getOrThrow().status, AgentActionExecutionStatus.killed);
  });

  test('cancel after a clean root exit is not killed when the job is already empty', () async {
    final process = _HoldProcess();
    final tree = _Tree();
    final lifecycle = AgentActionProcessLifecycle(
      stdinSetup: kTestActionProcessStdinSetup,
      processTreeController: tree,
      processStarter: _starter(process),
    );
    final pending = _execute(process, tree, lifecycle: lifecycle);
    await Future<void>.delayed(const Duration(milliseconds: 50));

    process.finish(0);
    final cancelResult = await lifecycle.cancel(executionId: 'execution-1');
    expect(cancelResult.isError(), isTrue);
    expect((cancelResult.exceptionOrNull()! as ActionFailure).code, AgentActionFailureCode.processNotActive);
    expect(tree.terminateCalls, 0);

    final runResult = await pending;
    expect(runResult.isSuccess(), isTrue);
    expect(runResult.getOrThrow().status, AgentActionExecutionStatus.succeeded);
    expect(runResult.getOrThrow().killed, isFalse);
  });

  test('start deadline retains ownership when a late process is still alive', () async {
    final queue = ActionExecutionQueue();
    final process = _HoldProcess();
    final start = Completer<Process>();
    final tree = _Tree();
    final lifecycle = AgentActionProcessLifecycle(
      stdinSetup: kTestActionProcessStdinSetup,
      processTreeController: tree,
      processStarter: _pendingStarter(start),
      onUnconfirmedCleanup: queue.retainUnconfirmedExecution,
      onConfirmedCleanup: queue.releaseConfirmedExecution,
    );
    final pending = queue.enqueue(
      AgentActionQueueRequest<AgentActionProcessResult>(
        actionId: 'action',
        executionId: 'execution-1',
        policies: const AgentActionDefinitionPolicies(),
        task: () => _execute(
          process,
          tree,
          lifecycle: lifecycle,
          maxRuntime: const Duration(milliseconds: 50),
        ),
      ),
    );

    await Future<void>.delayed(const Duration(milliseconds: 120));
    start.complete(process);
    final result = await pending;

    expect(result.isError(), isTrue);
    expect((result.exceptionOrNull()! as ActionFailure).code, AgentActionFailureCode.killFailed);
    expect(queue.isActionRunning('action'), isTrue);
    expect(process.killCalls, greaterThan(0));

    process.finish(-1);
    final cancelResult = await lifecycle.cancel(executionId: 'execution-1');
    expect(cancelResult.isSuccess(), isTrue);
    expect(queue.isActionRunning('action'), isFalse);
  });

  test('attach failure retains ownership when the process exit is not observed', () async {
    final queue = ActionExecutionQueue();
    final process = _HoldProcess();
    final tree = _Tree()..failAttach = true;
    final lifecycle = AgentActionProcessLifecycle(
      stdinSetup: kTestActionProcessStdinSetup,
      processTreeController: tree,
      processStarter: _starter(process),
      onUnconfirmedCleanup: queue.retainUnconfirmedExecution,
      onConfirmedCleanup: queue.releaseConfirmedExecution,
    );
    final result = await queue.enqueue(
      AgentActionQueueRequest<AgentActionProcessResult>(
        actionId: 'action',
        executionId: 'execution-1',
        policies: const AgentActionDefinitionPolicies(),
        task: () => _execute(process, tree, lifecycle: lifecycle),
      ),
    );

    expect(result.isError(), isTrue);
    expect((result.exceptionOrNull()! as ActionFailure).code, AgentActionFailureCode.killFailed);
    expect(queue.isActionRunning('action'), isTrue);

    process.finish(-1);
    final cancelResult = await lifecycle.cancel(executionId: 'execution-1');
    expect(cancelResult.isSuccess(), isTrue);
    expect(queue.isActionRunning('action'), isFalse);
  });

  test('cancel after a clean root exit still stops remaining job members', () async {
    final process = _HoldProcess();
    final tree = _Tree()..active = 1;
    final lifecycle = AgentActionProcessLifecycle(
      stdinSetup: kTestActionProcessStdinSetup,
      processTreeController: tree,
      processStarter: _starter(process),
    );
    final pending = _execute(process, tree, lifecycle: lifecycle);
    await Future<void>.delayed(const Duration(milliseconds: 50));

    process.finish(0);
    await Future<void>.delayed(const Duration(milliseconds: 50));
    expect(tree.terminateCalls, 0);

    var cancelDone = false;
    final cancel = lifecycle.cancel(executionId: 'execution-1').whenComplete(() => cancelDone = true);
    await Future<void>.delayed(const Duration(milliseconds: 150));
    expect(cancelDone, isFalse);
    expect(tree.terminateCalls, greaterThan(0));

    tree.active = 0;
    final cancelResult = await cancel;
    expect(cancelResult.isSuccess(), isTrue);
    expect(cancelResult.getOrThrow().status, AgentActionExecutionStatus.killed);
    final runResult = await pending;
    expect(runResult.isSuccess(), isTrue);
    expect(runResult.getOrThrow().status, AgentActionExecutionStatus.killed);
  });
}

Future<Result<AgentActionProcessResult>> _execute(
  _HoldProcess process,
  _Tree tree, {
  Duration maxRuntime = const Duration(minutes: 30),
  AgentActionProcessLifecycle? lifecycle,
}) {
  final owner =
      lifecycle ??
      AgentActionProcessLifecycle(
        stdinSetup: kTestActionProcessStdinSetup,
        processTreeController: tree,
        processStarter: _starter(process),
      );
  return owner.execute(
    executionId: 'execution-1',
    definition: AgentActionDefinition(
      id: 'action',
      name: 'Transmissor',
      config: const CommandLineActionConfig(command: 'unused'),
      policies: AgentActionDefinitionPolicies(timeout: AgentActionTimeoutPolicy(maxRuntime: maxRuntime)),
    ),
    request: const AgentActionExecutionRequest(actionId: 'action', source: AgentActionRequestSource.localUi),
    invocation: const AgentActionCommandInvocation(
      executable: 'unused',
      arguments: [],
      runInShell: false,
      mode: ProcessStartMode.normal,
      redactedPreview: 'unused',
      normalizedCommandLength: 1,
    ),
    workingDirectory: null,
    contextHash: null,
    processEnvironment: const {},
    includeParentEnvironment: false,
    startMode: ProcessStartMode.normal,
    failureMessages: const AgentActionProcessFailureMessages(
      processStartMessage: 'start failed',
      processRuntimeMessage: 'runtime failed',
      processStartUserMessage: 'start failed',
      processRuntimeUserMessage: 'runtime failed',
    ),
  );
}

AgentActionProcessStarter _starter(_HoldProcess process) {
  return (
    String executable,
    List<String> arguments, {
    String? workingDirectory,
    Map<String, String>? environment,
    bool includeParentEnvironment = true,
    bool runInShell = false,
    ProcessStartMode mode = ProcessStartMode.normal,
  }) async => process;
}

AgentActionProcessStarter _pendingStarter(Completer<Process> start) {
  return (
    String executable,
    List<String> arguments, {
    String? workingDirectory,
    Map<String, String>? environment,
    bool includeParentEnvironment = true,
    bool runInShell = false,
    ProcessStartMode mode = ProcessStartMode.normal,
  }) => start.future;
}

class _HoldProcess implements Process {
  final Completer<int> _exit = Completer<int>();
  int killCalls = 0;

  void finish(int code) {
    if (!_exit.isCompleted) _exit.complete(code);
  }

  @override
  int get pid => 41;
  @override
  Future<int> get exitCode => _exit.future;
  @override
  Stream<List<int>> get stdout => const Stream.empty();
  @override
  Stream<List<int>> get stderr => const Stream.empty();
  @override
  IOSink get stdin => _Sink();
  @override
  bool kill([ProcessSignal signal = ProcessSignal.sigterm]) {
    killCalls++;
    return true;
  }
}

class _Sink implements IOSink {
  @override
  Future<void> close() async {}
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _Tree implements AgentActionProcessTreeController {
  int active = 0;
  int terminateCalls = 0;
  bool failCount = false;
  bool failAttach = false;

  @override
  bool get requiresAttachment => false;

  @override
  Future<Result<AgentActionProcessTreeLease>> attach(Process process) async {
    if (failAttach) {
      return Failure(
        ActionRuntimeFailure.withContext(
          message: 'Unable to attach the action process to a job.',
          code: AgentActionFailureCode.processTreeAttachFailed,
        ),
      );
    }
    return const Success(_Lease());
  }

  @override
  Result<int> activeProcessCount(AgentActionProcessTreeLease lease) {
    if (failCount) return Failure(ActionRuntimeFailure('job accounting unavailable'));
    return Success(active);
  }

  @override
  Future<Result<void>> terminate(AgentActionProcessTreeLease lease) async {
    terminateCalls++;
    return const Success(unit);
  }

  @override
  Future<Result<void>> release(AgentActionProcessTreeLease lease) async => const Success(unit);
}

class _Lease implements AgentActionProcessTreeLease {
  const _Lease();
  @override
  bool get supportsTreeTermination => true;
}
