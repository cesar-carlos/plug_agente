import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:plug_agente/application/actions/action_execution_queue.dart';
import 'package:plug_agente/domain/actions/actions.dart';
import 'package:plug_agente/domain/actions/i_agent_action_process_observer.dart';
import 'package:plug_agente/domain/repositories/agent_action_execution_metrics_collector.dart';
import 'package:plug_agente/infrastructure/actions/action_command_normalizer.dart';
import 'package:plug_agente/infrastructure/actions/agent_action_process_lifecycle.dart';
import 'package:plug_agente/infrastructure/actions/agent_action_process_starter.dart';
import 'package:plug_agente/infrastructure/actions/agent_action_process_tree_controller.dart';
import 'package:result_dart/result_dart.dart';

import 'agent_action_process_runner_test_support.dart';

void main() {
  for (final kind in ['developer', 'script', 'executable', 'powerShell']) {
    test('exit observation failure retains cancellation ownership for $kind', () async {
      final process = _HoldProcess()..failNextExitRead = true;
      final tree = _Tree();
      final queue = ActionExecutionQueue();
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
          task: () => _execute(
            process,
            tree,
            lifecycle: lifecycle,
            developer: kind == 'developer',
            script: kind == 'script',
            executable: kind == 'executable',
            powerShell: kind == 'powerShell',
            killOnTimeout: false,
          ),
        ),
      );
      final retained = queue.isActionRunning('action');
      final releasedBeforeExit = tree.releaseCalls;
      process.finish(-1);
      final cancellation = await lifecycle.cancel(executionId: 'execution-1');
      expect(result.isError(), isTrue);
      expect(retained, isTrue);
      expect(releasedBeforeExit, 0);
      expect((result.exceptionOrNull()! as ActionFailure).code, AgentActionFailureCode.killFailed);
      expect(cancellation.isSuccess(), isTrue);
      expect(queue.isActionRunning('action'), isFalse);
    });
  }
  for (final kind in ['developer', 'script', 'executable', 'powerShell']) {
    test('timeout retries refused termination while the root remains alive for $kind', () async {
      final process = _HoldProcess()..killResult = false;
      final tree = _Tree();
      tree.onTerminate = () async {
        tree.failTerminate = tree.terminateCalls == 1;
        if (!tree.failTerminate) process.finish(-1);
      };
      final metrics = _Metrics();
      final lifecycle = AgentActionProcessLifecycle(
        stdinSetup: kTestActionProcessStdinSetup,
        processTreeController: tree,
        processStarter: _starter(process),
        metrics: metrics,
      );
      final pending = _execute(
        process,
        tree,
        lifecycle: lifecycle,
        developer: kind == 'developer',
        script: kind == 'script',
        executable: kind == 'executable',
        powerShell: kind == 'powerShell',
        maxRuntime: const Duration(milliseconds: 500),
      );
      await _waitUntil(() => tree.terminateCalls > 0);
      await Future<void>.delayed(const Duration(milliseconds: 550));
      final callsBeforeExit = tree.terminateCalls;
      process.finish(-1);
      final result = (await pending).getOrThrow();
      expect(callsBeforeExit, greaterThanOrEqualTo(2));
      expect(result.status, AgentActionExecutionStatus.timedOut);
      expect(result.killed, isTrue);
      verify(metrics.recordProcessTimeout).called(1);
    });
  }
  for (final rootAlreadyExited in [false, true]) {
    for (final kind in ['developer', 'script', 'executable', 'powerShell']) {
      test('timeout retries a refused child termination for $kind (rootExited=$rootAlreadyExited)', () async {
        final process = _HoldProcess()..killResult = false;
        if (rootAlreadyExited) process.finish(0);
        final tree = _Tree()..active = 1;
        tree.onTerminate = () async {
          tree.failTerminate = tree.terminateCalls == 1;
          if (!tree.failTerminate) tree.active = 0;
        };
        var now = DateTime(2026);
        final lifecycle = AgentActionProcessLifecycle(
          stdinSetup: kTestActionProcessStdinSetup,
          processTreeController: tree,
          processStarter: _starter(process),
          now: () => now,
        );
        final pending = _execute(
          process,
          tree,
          lifecycle: lifecycle,
          developer: kind == 'developer',
          script: kind == 'script',
          executable: kind == 'executable',
          powerShell: kind == 'powerShell',
          maxRuntime: const Duration(seconds: 1),
        );
        if (rootAlreadyExited) {
          await _waitUntil(() => tree.countCalls > 0);
        } else {
          await _waitUntil(() => tree.terminateCalls > 0);
          process.finish(0);
        }
        now = now.add(const Duration(seconds: 2));
        await Future<void>.delayed(const Duration(milliseconds: 650));
        final remainingChildren = tree.active;
        tree.active = 0;
        final result = (await pending).getOrThrow();
        expect(remainingChildren, 0);
        expect(tree.terminateCalls, greaterThanOrEqualTo(2));
        expect(result.status, AgentActionExecutionStatus.timedOut);
        expect(result.killed, isTrue);
      });
    }
  }
  test('a later cancel can request termination again while the root is still alive', () async {
    final process = _HoldProcess();
    final tree = _Tree();
    final observer = _StartedObserver();
    final lifecycle = AgentActionProcessLifecycle(
      stdinSetup: kTestActionProcessStdinSetup,
      processTreeController: tree,
      processStarter: _starter(process),
      liveProcesses: observer,
    );
    final pending = _execute(process, tree, lifecycle: lifecycle, executable: true, killOnTimeout: false);
    await observer.arrived.future;
    final first = lifecycle.cancel(executionId: 'execution-1');
    await _waitUntil(() => tree.terminateCalls == 1);
    await Future<void>.delayed(const Duration(milliseconds: 20));
    final second = lifecycle.cancel(executionId: 'execution-1');
    await Future<void>.delayed(const Duration(milliseconds: 30));
    final callsBeforeExit = tree.terminateCalls;
    process.finish(0);
    expect((await first).isSuccess(), isTrue);
    expect((await second).isSuccess(), isTrue);
    expect((await pending).getOrThrow().killed, isTrue);
    expect(callsBeforeExit, 2);
  });
  for (final retry in [false, true]) {
    test('failed cancellation does not mark a natural exit killed and permits retry=$retry', () async {
      final process = _HoldProcess()..killResult = false;
      final tree = _Tree()..failTerminate = true;
      final observer = _StartedObserver();
      final lifecycle = AgentActionProcessLifecycle(
        stdinSetup: kTestActionProcessStdinSetup,
        processTreeController: tree,
        processStarter: _starter(process),
        liveProcesses: observer,
      );
      final pending = _execute(process, tree, lifecycle: lifecycle, executable: true, killOnTimeout: false);
      await observer.arrived.future;
      final failure = await lifecycle.cancel(executionId: 'execution-1');
      expect(failure.exceptionOrNull(), isA<ActionNotFoundFailure>());
      Future<Result<AgentActionCancellationResult>>? secondCancel;
      if (retry) {
        tree.failTerminate = false;
        secondCancel = lifecycle.cancel(executionId: 'execution-1');
        await _waitUntil(() => tree.terminateCalls == 2);
        await Future<void>.delayed(const Duration(milliseconds: 10));
      }
      process.finish(0);
      if (secondCancel != null) expect((await secondCancel).isSuccess(), isTrue);
      final result = (await pending).getOrThrow();
      expect(result.status, retry ? AgentActionExecutionStatus.killed : AgentActionExecutionStatus.succeeded);
      expect(result.killed, retry);
      expect(result.timedOut, isFalse);
    });
  }
  for (final kind in ['developer', 'script', 'executable', 'powerShell']) {
    for (final delayedConfirmation in [false, true]) {
      test('manual cancel keeps result consistent for $kind (delayed=$delayedConfirmation)', () async {
        final process = _HoldProcess();
        final confirmation = Completer<void>();
        final tree = _Tree();
        if (delayedConfirmation) {
          tree.onTerminate = () async {
            process.finish(0);
            await confirmation.future;
          };
        }
        final observer = _StartedObserver();
        final lifecycle = AgentActionProcessLifecycle(
          stdinSetup: kTestActionProcessStdinSetup,
          processTreeController: tree,
          processStarter: _starter(process),
          liveProcesses: observer,
        );
        var completed = false;
        final pending = _execute(
          process,
          tree,
          lifecycle: lifecycle,
          developer: kind == 'developer',
          script: kind == 'script',
          executable: kind == 'executable',
          powerShell: kind == 'powerShell',
          killOnTimeout: false,
          maxRuntime: const Duration(milliseconds: 500),
        ).whenComplete(() => completed = true);
        await observer.arrived.future;
        await Future<void>.delayed(const Duration(milliseconds: 700));
        final cancel = lifecycle.cancel(executionId: 'execution-1');
        await _waitUntil(() => tree.terminateCalls > 0);
        await Future<void>.delayed(const Duration(milliseconds: 30));
        final completedBeforeConfirmation = completed;
        confirmation.complete();
        process.finish(0);
        expect((await cancel).getOrThrow().status, AgentActionExecutionStatus.killed);
        final result = (await pending).getOrThrow();
        expect(completedBeforeConfirmation, isFalse);
        expect(result.status, AgentActionExecutionStatus.killed);
        expect(result.killed, isTrue);
        expect(result.timedOut, isFalse);
      });
    }
  }
  for (final executable in [false, true]) {
    for (final exitCode in [0, 7]) {
      test('unlimited executable=$executable uses real exit=$exitCode after deadline', () async {
        final process = _HoldProcess();
        final tree = _Tree();
        final observer = _StartedObserver();
        var completed = false;
        final pending = _execute(
          process,
          tree,
          executable: executable,
          powerShell: !executable,
          killOnTimeout: false,
          maxRuntime: const Duration(milliseconds: 250),
          observer: observer,
        ).whenComplete(() => completed = true);
        await observer.arrived.future;
        await Future<void>.delayed(const Duration(milliseconds: 600));
        final completedBeforeExit = completed;
        process.finish(exitCode);
        final result = (await pending).getOrThrow();
        expect(completedBeforeExit, isFalse);
        expect(tree.terminateCalls, 0);
        expect(result.timedOut, isFalse);
        expect(result.status, exitCode == 0 ? AgentActionExecutionStatus.succeeded : AgentActionExecutionStatus.failed);
      });
    }
  }
  for (final kind in ['developer', 'script', 'executable', 'powerShell']) {
    for (final killOnTimeout in [true, false]) {
      test('child lifetime respects timeout termination=$killOnTimeout after root exit ($kind)', () async {
        final process = _HoldProcess()..finish(0);
        final tree = _Tree()..active = 1;
        final observer = _StartedObserver();
        var now = DateTime(2026);
        final lifecycle = AgentActionProcessLifecycle(
          stdinSetup: kTestActionProcessStdinSetup,
          processTreeController: tree,
          processStarter: _starter(process),
          liveProcesses: observer,
          now: () => now,
        );
        var completed = false;
        final pending = _execute(
          process,
          tree,
          lifecycle: lifecycle,
          developer: kind == 'developer',
          script: kind == 'script',
          executable: kind == 'executable',
          powerShell: kind == 'powerShell',
          killOnTimeout: killOnTimeout,
          maxRuntime: const Duration(seconds: 1),
        ).whenComplete(() => completed = true);
        try {
          await observer.arrived.future;
          await _waitUntil(() => tree.countCalls > 0);
          expect(tree.terminateCalls, 0);
          now = now.add(const Duration(seconds: 2));
          await Future<void>.delayed(const Duration(milliseconds: 450));
          expect(completed, isFalse);
          expect(tree.terminateCalls > 0, killOnTimeout);
        } finally {
          tree.active = 0;
          await pending;
        }
        final result = (await pending).getOrThrow();
        expect(
          result.status,
          killOnTimeout ? AgentActionExecutionStatus.timedOut : AgentActionExecutionStatus.succeeded,
        );
        expect(result.timedOut, killOnTimeout);
      });
    }
  }

  test('unlimited Developer captures trailing output after its former runtime deadline', () async {
    final output = StreamController<List<int>>();
    final errors = StreamController<List<int>>();
    final process = _HoldProcess(output: output.stream, errors: errors.stream);
    final tree = _Tree();
    final observer = _StartedObserver();
    var now = DateTime(2026);
    final lifecycle = AgentActionProcessLifecycle(
      stdinSetup: kTestActionProcessStdinSetup,
      processTreeController: tree,
      processStarter: _starter(process),
      liveProcesses: observer,
      now: () => now,
    );
    final pending = _execute(process, tree, lifecycle: lifecycle, developer: true, killOnTimeout: false);
    await observer.arrived.future;
    await Future<void>.delayed(const Duration(milliseconds: 20));
    now = now.add(const Duration(hours: 1));
    process.finish(0);
    final tail = Future<void>.delayed(const Duration(milliseconds: 50), () async {
      output.add([111, 107]);
      errors.add([101, 114, 114]);
      await output.close();
      await errors.close();
    });
    final result = (await pending).getOrThrow();
    await tail;
    expect(result.status, AgentActionExecutionStatus.succeeded);
    expect(result.stdout.text, 'ok');
    expect(result.stderr.text, 'err');
    expect(result.stdout.isTruncated, isFalse);
    expect(result.stderr.isTruncated, isFalse);
  });

  test('manual cancellation keeps its status when child cleanup crosses the deadline', () async {
    final process = _HoldProcess()..finish(0);
    final tree = _Tree()..active = 1;
    var now = DateTime(2026);
    final lifecycle = AgentActionProcessLifecycle(
      stdinSetup: kTestActionProcessStdinSetup,
      processTreeController: tree,
      processStarter: _starter(process),
      now: () => now,
    );
    final pending = _execute(process, tree, lifecycle: lifecycle, maxRuntime: const Duration(seconds: 1));
    await _waitUntil(() => tree.countCalls > 0);
    final cancel = lifecycle.cancel(executionId: 'execution-1');
    await _waitUntil(() => tree.terminateCalls > 0);
    now = now.add(const Duration(seconds: 2));
    await Future<void>.delayed(const Duration(milliseconds: 450));
    tree.active = 0;
    expect((await cancel).getOrThrow().status, AgentActionExecutionStatus.killed);
    final result = (await pending).getOrThrow();
    expect(result.status, AgentActionExecutionStatus.killed);
    expect(result.timedOut, isFalse);
  });

  test('timeout waits for the root exit before reporting timedOut', () async {
    final process = _HoldProcess();
    final tree = _Tree();
    final observer = _StartedObserver();
    var completed = false;
    final pending = _execute(
      process,
      tree,
      maxRuntime: const Duration(milliseconds: 250),
      observer: observer,
    ).whenComplete(() => completed = true);

    await observer.arrived.future;
    await _waitUntil(() => tree.terminateCalls > 0);
    expect(completed, isFalse);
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
    final observer = _StartedObserver();
    var completed = false;
    final pending = _execute(process, tree, observer: observer).whenComplete(() => completed = true);

    await observer.arrived.future;
    await _waitUntil(() => tree.countCalls > 0);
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
    final observer = _StartedObserver();
    final lifecycle = AgentActionProcessLifecycle(
      stdinSetup: kTestActionProcessStdinSetup,
      processTreeController: tree,
      processStarter: _starter(process),
      liveProcesses: observer,
    );
    final pending = _execute(process, tree, lifecycle: lifecycle);
    await observer.arrived.future;

    var cancelDone = false;
    final cancel = lifecycle.cancel(executionId: 'execution-1').whenComplete(() => cancelDone = true);
    await _waitUntil(() => tree.terminateCalls > 0);
    expect(cancelDone, isFalse);

    process.finish(0);
    await Future<void>.delayed(const Duration(milliseconds: 50));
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
    final observer = _StartedObserver();
    final lifecycle = AgentActionProcessLifecycle(
      stdinSetup: kTestActionProcessStdinSetup,
      processTreeController: tree,
      processStarter: _starter(process),
      liveProcesses: observer,
    );
    final pending = _execute(process, tree, lifecycle: lifecycle);
    await observer.arrived.future;

    process.finish(0);
    final runResult = await pending;
    expect(runResult.isSuccess(), isTrue);
    expect(runResult.getOrThrow().status, AgentActionExecutionStatus.succeeded);
    expect(runResult.getOrThrow().killed, isFalse);

    final cancelResult = await lifecycle.cancel(executionId: 'execution-1');
    expect(cancelResult.isError(), isTrue);
    expect((cancelResult.exceptionOrNull()! as ActionFailure).code, AgentActionFailureCode.processNotActive);
    expect(tree.terminateCalls, 0);
  });

  test('start deadline retains ownership when a late process is still alive', () async {
    final queue = ActionExecutionQueue();
    final process = _HoldProcess();
    final start = Completer<Process>();
    final starterInvoked = Completer<void>();
    final tree = _Tree();
    final lifecycle = AgentActionProcessLifecycle(
      stdinSetup: kTestActionProcessStdinSetup,
      processTreeController: tree,
      processStarter: _pendingStarter(start, invoked: starterInvoked),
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
          maxRuntime: const Duration(milliseconds: 80),
        ),
      ),
    );

    await starterInvoked.future;
    await Future<void>.delayed(const Duration(milliseconds: 150));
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
    final observer = _StartedObserver();
    final lifecycle = AgentActionProcessLifecycle(
      stdinSetup: kTestActionProcessStdinSetup,
      processTreeController: tree,
      processStarter: _starter(process),
      liveProcesses: observer,
    );
    final pending = _execute(process, tree, lifecycle: lifecycle);
    await observer.arrived.future;

    process.finish(0);
    await _waitUntil(() => tree.countCalls > 0);
    expect(tree.terminateCalls, 0);

    var cancelDone = false;
    final cancel = lifecycle.cancel(executionId: 'execution-1').whenComplete(() => cancelDone = true);
    await _waitUntil(() => tree.terminateCalls > 0);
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
  bool developer = false,
  bool script = false,
  bool executable = false,
  bool powerShell = false,
  bool killOnTimeout = true,
  AgentActionProcessLifecycle? lifecycle,
  IAgentActionProcessObserver? observer,
}) {
  final owner =
      lifecycle ??
      AgentActionProcessLifecycle(
        stdinSetup: kTestActionProcessStdinSetup,
        processTreeController: tree,
        processStarter: _starter(process),
        liveProcesses: observer,
      );
  return owner.execute(
    executionId: 'execution-1',
    definition: AgentActionDefinition(
      id: 'action',
      name: 'Transmissor',
      config: developer
          ? DeveloperActionConfig.data7Executor(
              executorPath: const AgentActionPathReference(originalPath: 'unused'),
              projectPath: const AgentActionPathReference(originalPath: 'unused.7Proj'),
              data7ConfigPath: const AgentActionPathReference(originalPath: 'Data7.Config'),
              connectionId: 'fixture',
              connectionLabel: 'fixture',
            )
          : script
          ? const ScriptActionConfig(scriptPath: AgentActionPathReference(originalPath: 'unused.ps1'))
          : executable
          ? const ExecutableActionConfig(executablePath: AgentActionPathReference(originalPath: 'unused.exe'))
          : powerShell
          ? const CommandLineActionConfig(
              command: 'powershell.exe -NoProfile -ExecutionPolicy Bypass -Command "echo ok"',
            )
          : const CommandLineActionConfig(command: 'unused'),
      policies: AgentActionDefinitionPolicies(
        timeout: AgentActionTimeoutPolicy(maxRuntime: maxRuntime, killMainProcessOnTimeout: killOnTimeout),
      ),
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

AgentActionProcessStarter _pendingStarter(
  Completer<Process> start, {
  Completer<void>? invoked,
}) {
  return (
    String executable,
    List<String> arguments, {
    String? workingDirectory,
    Map<String, String>? environment,
    bool includeParentEnvironment = true,
    bool runInShell = false,
    ProcessStartMode mode = ProcessStartMode.normal,
  }) {
    if (invoked != null && !invoked.isCompleted) {
      invoked.complete();
    }
    return start.future;
  };
}

Future<void> _waitUntil(bool Function() condition) async {
  final deadline = DateTime.now().add(const Duration(seconds: 2));
  while (!condition()) {
    if (!DateTime.now().isBefore(deadline)) {
      fail('Timed out waiting for process lifecycle condition');
    }
    await Future<void>.delayed(const Duration(milliseconds: 10));
  }
}

class _StartedObserver implements IAgentActionProcessObserver {
  final Completer<void> arrived = Completer<void>();

  @override
  Future<Result<void>> started(AgentActionLiveProcess process) async {
    if (!arrived.isCompleted) {
      arrived.complete();
    }
    return const Success(unit);
  }

  @override
  void finished(String executionId) {}
}

class _HoldProcess implements Process {
  _HoldProcess({this.output = const Stream.empty(), this.errors = const Stream.empty()});
  final Stream<List<int>> output;
  final Stream<List<int>> errors;
  final Completer<int> _exit = Completer<int>();
  int killCalls = 0;
  bool killResult = true;
  bool failNextExitRead = false;

  void finish(int code) {
    if (!_exit.isCompleted) _exit.complete(code);
  }

  @override
  int get pid => 41;
  @override
  Future<int> get exitCode {
    if (failNextExitRead) {
      failNextExitRead = false;
      return Future<int>.error(const ProcessException('fixture', [], 'exit observation unavailable'));
    }
    return _exit.future;
  }

  @override
  Stream<List<int>> get stdout => output;
  @override
  Stream<List<int>> get stderr => errors;
  @override
  IOSink get stdin => _Sink();
  @override
  bool kill([ProcessSignal signal = ProcessSignal.sigterm]) {
    killCalls++;
    return killResult;
  }
}

class _Sink implements IOSink {
  @override
  Future<void> close() async {}
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _Metrics extends Mock implements AgentActionExecutionMetricsCollector {}

class _Tree implements AgentActionProcessTreeController {
  int releaseCalls = 0;
  Future<void> Function()? onTerminate;
  int active = 0;
  int countCalls = 0;
  int terminateCalls = 0;
  bool failCount = false;
  bool failAttach = false;
  bool failTerminate = false;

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
    countCalls++;
    if (failCount) return Failure(ActionRuntimeFailure('job accounting unavailable'));
    return Success(active);
  }

  @override
  Future<Result<void>> terminate(AgentActionProcessTreeLease lease) async {
    terminateCalls++;
    await onTerminate?.call();
    if (failTerminate) return Failure(ActionRuntimeFailure('termination refused'));
    return const Success(unit);
  }

  @override
  Future<Result<void>> release(AgentActionProcessTreeLease lease) async {
    releaseCalls++;
    return const Success(unit);
  }
}

class _Lease implements AgentActionProcessTreeLease {
  const _Lease();
  @override
  bool get supportsTreeTermination => true;
}
