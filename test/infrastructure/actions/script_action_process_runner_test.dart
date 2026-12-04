import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:plug_agente/domain/actions/actions.dart';
import 'package:plug_agente/infrastructure/actions/action_path_validator.dart';
import 'package:plug_agente/infrastructure/actions/agent_action_process_lifecycle.dart';
import 'package:plug_agente/infrastructure/actions/agent_action_process_starter.dart';
import 'package:plug_agente/infrastructure/actions/agent_action_process_tree_controller.dart';
import 'package:plug_agente/infrastructure/actions/script_action_process_runner.dart';
import 'package:result_dart/result_dart.dart';

import 'agent_action_process_runner_test_support.dart';

void main() {
  group('ScriptActionProcessRunner', () {
    for (final (killOnTimeout, exitCode) in [(true, 0), (false, 0), (false, 7), (false, null)]) {
      test('script past deadline preserves output and result: termination=$killOnTimeout exit=$exitCode', () async {
        final output = StreamController<List<int>>();
        final errors = StreamController<List<int>>();
        final process = _HoldProcess(output: output.stream, errors: errors.stream);
        final runner = ScriptActionProcessRunner(
          environmentResolver: kTestActionEnvironmentResolver,
          operationalProfileResolver: kTestAgentOperationalProfileResolver,
          stdinSetup: kTestActionProcessStdinSetup,
          adapterRegistry: createTestAdapterRegistry(pathValidator: _acceptingPathValidator()),
          lifecycle: AgentActionProcessLifecycle(
            stdinSetup: kTestActionProcessStdinSetup,
            processTreeController: const _ScriptNoopTree(),
            processStarter:
                (
                  executable,
                  arguments, {
                  workingDirectory,
                  environment,
                  includeParentEnvironment = true,
                  runInShell = false,
                  mode = ProcessStartMode.normal,
                }) async => process,
          ),
        );
        var completed = false;
        final pending = runner
            .run(
              executionId: 'execution-tail',
              definition: AgentActionDefinition(
                id: 'action-tail',
                name: 'Script output',
                state: AgentActionState.active,
                config: const ScriptActionConfig(
                  scriptPath: AgentActionPathReference(originalPath: r'C:\Jobs\daily.ps1'),
                ),
                policies: AgentActionDefinitionPolicies(
                  timeout: AgentActionTimeoutPolicy(
                    maxRuntime: const Duration(milliseconds: 250),
                    killMainProcessOnTimeout: killOnTimeout,
                  ),
                ),
              ),
              request: const AgentActionExecutionRequest(
                actionId: 'action-tail',
                source: AgentActionRequestSource.localUi,
              ),
            )
            .whenComplete(() => completed = true);
        await Future<void>.delayed(const Duration(milliseconds: 700));
        final completedBeforeExit = completed;
        final killedBeforeExit = process.killCalled;
        final cancellation = exitCode == null ? runner.cancel(executionId: 'execution-tail') : null;
        if (cancellation != null) {
          final deadline = DateTime.now().add(const Duration(seconds: 2));
          while (!process.killCalled && DateTime.now().isBefore(deadline)) {
            await Future<void>.delayed(const Duration(milliseconds: 10));
          }
        }
        process.finish(exitCode ?? -1);
        final tail = Future<void>.delayed(const Duration(milliseconds: 50), () async {
          output.add(utf8.encode('final output'));
          errors.add(utf8.encode('final diagnostic'));
          await output.close();
          await errors.close();
        });
        final result = (await pending).getOrThrow();
        await tail;
        expect(completedBeforeExit, isFalse);
        expect(killedBeforeExit, killOnTimeout);
        if (cancellation != null) {
          expect((await cancellation).getOrThrow().status, AgentActionExecutionStatus.killed);
        }
        expect(
          result.status,
          killOnTimeout
              ? AgentActionExecutionStatus.timedOut
              : exitCode == null
              ? AgentActionExecutionStatus.killed
              : exitCode == 0
              ? AgentActionExecutionStatus.succeeded
              : AgentActionExecutionStatus.failed,
        );
        expect(result.timedOut, killOnTimeout);
        expect(result.stdout.text, 'final output');
        expect(result.stderr.text, 'final diagnostic');
        expect(result.stdout.isTruncated, isFalse);
        expect(result.stderr.isTruncated, isFalse);
      });
    }

    test('should keep the script interpreter owned until it exits after timeout', () async {
      final process = _HoldProcess();
      final runner = ScriptActionProcessRunner(
        environmentResolver: kTestActionEnvironmentResolver,
        operationalProfileResolver: kTestAgentOperationalProfileResolver,
        stdinSetup: kTestActionProcessStdinSetup,
        adapterRegistry: createTestAdapterRegistry(pathValidator: _acceptingPathValidator()),
        lifecycle: AgentActionProcessLifecycle(
          stdinSetup: kTestActionProcessStdinSetup,
          processTreeController: const _ScriptNoopTree(),
          processStarter:
              (
                executable,
                arguments, {
                workingDirectory,
                environment,
                includeParentEnvironment = true,
                runInShell = false,
                mode = ProcessStartMode.normal,
              }) async => process,
        ),
      );
      var completed = false;
      final pending = runner
          .run(
            executionId: 'execution-1',
            definition: const AgentActionDefinition(
              id: 'action-1',
              name: 'Daily script',
              state: AgentActionState.active,
              config: ScriptActionConfig(
                scriptPath: AgentActionPathReference(originalPath: r'C:\Jobs\daily.ps1'),
              ),
              policies: AgentActionDefinitionPolicies(
                timeout: AgentActionTimeoutPolicy(maxRuntime: Duration(milliseconds: 250)),
              ),
            ),
            request: const AgentActionExecutionRequest(
              actionId: 'action-1',
              source: AgentActionRequestSource.localUi,
            ),
          )
          .whenComplete(() => completed = true);

      await Future<void>.delayed(const Duration(milliseconds: 700));
      expect(completed, isFalse);
      expect(process.killCalled, isTrue);
      process.finish(-1);

      final result = await pending;
      expect(result.isSuccess(), isTrue);
      expect(result.getOrThrow().status, AgentActionExecutionStatus.timedOut);
    });

    test('should run script through default interpreter and return succeeded status', () async {
      final runner = ScriptActionProcessRunner(
        environmentResolver: kTestActionEnvironmentResolver,
        operationalProfileResolver: kTestAgentOperationalProfileResolver,
        stdinSetup: kTestActionProcessStdinSetup,
        adapterRegistry: createTestAdapterRegistry(pathValidator: _acceptingPathValidator()),
        processStarter: _starterFor(_FakeProcess(pid: 1234, exitCode: 0)),
      );

      final result = await runner.run(
        executionId: 'execution-1',
        definition: const AgentActionDefinition(
          id: 'action-1',
          name: 'Daily script',
          state: AgentActionState.active,
          config: ScriptActionConfig(
            scriptPath: AgentActionPathReference(originalPath: r'C:\Jobs\daily.ps1'),
            arguments: <String>['-Verbose'],
          ),
        ),
        request: const AgentActionExecutionRequest(
          actionId: 'action-1',
          source: AgentActionRequestSource.localUi,
        ),
      );

      expect(result.isSuccess(), isTrue);
      final output = result.getOrThrow();
      expect(output.status, AgentActionExecutionStatus.succeeded);
      expect(output.exitCode, 0);
      expect(output.pid, 1234);
    });

    test('should mark failed when exit code is not in acceptedExitCodes', () async {
      final runner = ScriptActionProcessRunner(
        environmentResolver: kTestActionEnvironmentResolver,
        operationalProfileResolver: kTestAgentOperationalProfileResolver,
        stdinSetup: kTestActionProcessStdinSetup,
        adapterRegistry: createTestAdapterRegistry(pathValidator: _acceptingPathValidator()),
        processStarter: _starterFor(
          _FakeProcess(pid: 1234, exitCode: 5, stderrText: 'script failed'),
        ),
      );

      final result = await runner.run(
        executionId: 'execution-1',
        definition: const AgentActionDefinition(
          id: 'action-1',
          name: 'Daily script',
          state: AgentActionState.active,
          config: ScriptActionConfig(
            scriptPath: AgentActionPathReference(originalPath: r'C:\Jobs\daily.ps1'),
          ),
        ),
        request: const AgentActionExecutionRequest(
          actionId: 'action-1',
          source: AgentActionRequestSource.localUi,
        ),
      );

      expect(result.isSuccess(), isTrue);
      final output = result.getOrThrow();
      expect(output.status, AgentActionExecutionStatus.failed);
      expect(output.exitCode, 5);
      expect(output.stderr.text, 'script failed');
    });

    test('should redact captured stdout when redactBeforePersisting is enabled by default', () async {
      final runner = ScriptActionProcessRunner(
        environmentResolver: kTestActionEnvironmentResolver,
        operationalProfileResolver: kTestAgentOperationalProfileResolver,
        stdinSetup: kTestActionProcessStdinSetup,
        adapterRegistry: createTestAdapterRegistry(pathValidator: _acceptingPathValidator()),
        processStarter: _starterFor(
          _FakeProcess(
            pid: 1234,
            exitCode: 0,
            stdoutText: r'ok ${secret:token} password=123',
          ),
        ),
      );

      final result = await runner.run(
        executionId: 'execution-1',
        definition: const AgentActionDefinition(
          id: 'action-1',
          name: 'Daily script',
          state: AgentActionState.active,
          config: ScriptActionConfig(
            scriptPath: AgentActionPathReference(originalPath: r'C:\Jobs\daily.ps1'),
          ),
        ),
        request: const AgentActionExecutionRequest(
          actionId: 'action-1',
          source: AgentActionRequestSource.localUi,
        ),
      );

      expect(result.isSuccess(), isTrue);
      final output = result.getOrThrow();
      expect(output.redactionApplied, isTrue);
      expect(output.stdout.text, contains('[REDACTED]'));
      expect(output.stdout.text, isNot(contains('123')));
    });

    test('should not call processStarter when config type is wrong', () async {
      var processStarterCalled = false;
      final runner = ScriptActionProcessRunner(
        environmentResolver: kTestActionEnvironmentResolver,
        operationalProfileResolver: kTestAgentOperationalProfileResolver,
        stdinSetup: kTestActionProcessStdinSetup,
        adapterRegistry: createTestAdapterRegistry(pathValidator: _acceptingPathValidator()),
        processStarter:
            (
              executable,
              arguments, {
              workingDirectory,
              environment,
              includeParentEnvironment = true,
              runInShell = false,
              mode = ProcessStartMode.normal,
            }) async {
              processStarterCalled = true;
              return _FakeProcess(pid: 0, exitCode: 0);
            },
      );

      final result = await runner.run(
        executionId: 'execution-1',
        definition: const AgentActionDefinition(
          id: 'action-1',
          name: 'Wrong config',
          state: AgentActionState.active,
          config: CommandLineActionConfig(command: 'echo ok'),
        ),
        request: const AgentActionExecutionRequest(
          actionId: 'action-1',
          source: AgentActionRequestSource.localUi,
        ),
      );

      expect(result.isError(), isTrue);
      expect(result.exceptionOrNull(), isA<ActionValidationFailure>());
      expect(processStarterCalled, isFalse);
    });

    test('should kill process when stdin setup fails after start', () async {
      final process = _FakeProcess(
        pid: 1234,
        exitCode: 0,
        shouldFailStdinClose: true,
      );
      final runner = ScriptActionProcessRunner(
        environmentResolver: kTestActionEnvironmentResolver,
        operationalProfileResolver: kTestAgentOperationalProfileResolver,
        stdinSetup: kTestActionProcessStdinSetup,
        adapterRegistry: createTestAdapterRegistry(pathValidator: _acceptingPathValidator()),
        processStarter: _starterFor(process),
      );

      final result = await runner.run(
        executionId: 'execution-1',
        definition: const AgentActionDefinition(
          id: 'action-1',
          name: 'Run script',
          state: AgentActionState.active,
          config: ScriptActionConfig(
            scriptPath: AgentActionPathReference(originalPath: r'C:\Jobs\daily.ps1'),
          ),
        ),
        request: const AgentActionExecutionRequest(
          actionId: 'action-1',
          source: AgentActionRequestSource.localUi,
        ),
      );

      expect(result.isError(), isTrue);
      expect(result.exceptionOrNull(), isA<ActionRuntimeFailure>());
      expect(process.killCalled, isTrue);
    });

    group('default interpreter selection', () {
      final cases = <_InterpreterCase>[
        const _InterpreterCase(
          label: 'PowerShell for .ps1',
          scriptPath: r'C:\Jobs\daily.ps1',
          expectedExecutable: 'powershell.exe',
          expectedLeadingArgs: <String>['-NoProfile', '-ExecutionPolicy', 'Bypass', '-File'],
          expectedScriptArgIndex: 4,
        ),
        const _InterpreterCase(
          label: 'cmd.exe wrapper for .bat',
          scriptPath: r'C:\Jobs\daily.bat',
          expectedExecutable: 'cmd.exe',
          expectedLeadingArgs: <String>['/C'],
          expectedScriptArgIndex: 1,
        ),
        const _InterpreterCase(
          label: 'python.exe for .py',
          scriptPath: r'C:\Jobs\daily.py',
          expectedExecutable: 'python.exe',
          expectedLeadingArgs: <String>[],
          expectedScriptArgIndex: 0,
        ),
      ];

      for (final scenario in cases) {
        test('should select ${scenario.label}', () async {
          late String capturedExecutable;
          late List<String> capturedArguments;
          final runner = ScriptActionProcessRunner(
            environmentResolver: kTestActionEnvironmentResolver,
            operationalProfileResolver: kTestAgentOperationalProfileResolver,
            stdinSetup: kTestActionProcessStdinSetup,
            adapterRegistry: createTestAdapterRegistry(pathValidator: _acceptingPathValidator()),
            processStarter:
                (
                  executable,
                  arguments, {
                  workingDirectory,
                  environment,
                  includeParentEnvironment = true,
                  runInShell = false,
                  mode = ProcessStartMode.normal,
                }) async {
                  capturedExecutable = executable;
                  capturedArguments = arguments;
                  return _FakeProcess(pid: 1234, exitCode: 0);
                },
          );

          final result = await runner.run(
            executionId: 'execution-1',
            definition: AgentActionDefinition(
              id: 'action-1',
              name: 'Script',
              state: AgentActionState.active,
              config: ScriptActionConfig(
                scriptPath: AgentActionPathReference(originalPath: scenario.scriptPath),
              ),
            ),
            request: const AgentActionExecutionRequest(
              actionId: 'action-1',
              source: AgentActionRequestSource.localUi,
            ),
          );

          expect(result.isSuccess(), isTrue);
          expect(capturedExecutable, scenario.expectedExecutable);
          for (var index = 0; index < scenario.expectedLeadingArgs.length; index++) {
            expect(capturedArguments[index], scenario.expectedLeadingArgs[index]);
          }
          expect(capturedArguments[scenario.expectedScriptArgIndex], scenario.scriptPath);
        });
      }
    });
  });
}

class _InterpreterCase {
  const _InterpreterCase({
    required this.label,
    required this.scriptPath,
    required this.expectedExecutable,
    required this.expectedLeadingArgs,
    required this.expectedScriptArgIndex,
  });

  final String label;
  final String scriptPath;
  final String expectedExecutable;
  final List<String> expectedLeadingArgs;
  final int expectedScriptArgIndex;
}

ActionPathValidator _acceptingPathValidator() {
  return ActionPathValidator(
    fileExists: (_) async => true,
    directoryExists: (_) async => true,
    canonicalizeFile: (path) async => path,
    canonicalizeDirectory: (path) async => path,
    fileLength: (_) async => 2,
    readText: (_) async => '{}',
    launchAccessValidator:
        ({
          required actionId,
          required field,
          required path,
          required phase,
        }) => null,
  );
}

AgentActionProcessStarter _starterFor(_FakeProcess process) {
  return (
    String executable,
    List<String> arguments, {
    String? workingDirectory,
    Map<String, String>? environment,
    bool includeParentEnvironment = true,
    bool runInShell = false,
    ProcessStartMode mode = ProcessStartMode.normal,
  }) async {
    return process;
  };
}

class _FakeProcess implements Process {
  _FakeProcess({
    required this.pid,
    required int exitCode,
    String stdoutText = '',
    String stderrText = '',
    bool shouldFailStdinClose = false,
  }) : stdout = _streamText(stdoutText),
       stderr = _streamText(stderrText),
       _stdin = _FakeIOSink(shouldFailClose: shouldFailStdinClose),
       _exitCodeCompleter = Completer<int>() {
    _exitCodeCompleter.complete(exitCode);
  }

  final Completer<int> _exitCodeCompleter;
  final _FakeIOSink _stdin;
  bool killCalled = false;

  @override
  final int pid;

  @override
  final Stream<List<int>> stdout;

  @override
  final Stream<List<int>> stderr;

  @override
  Future<int> get exitCode => _exitCodeCompleter.future;

  @override
  IOSink get stdin => _stdin;

  @override
  bool kill([ProcessSignal signal = ProcessSignal.sigterm]) {
    killCalled = true;
    if (!_exitCodeCompleter.isCompleted) {
      _exitCodeCompleter.complete(-1);
    }
    return true;
  }

  static Stream<List<int>> _streamText(String value) {
    return Stream<List<int>>.fromIterable(<List<int>>[
      if (value.isNotEmpty) utf8.encode(value),
    ]);
  }
}

class _FakeIOSink implements IOSink {
  _FakeIOSink({this.shouldFailClose = false});

  final bool shouldFailClose;
  bool closeCalled = false;

  @override
  Future<void> close() async {
    closeCalled = true;
    if (shouldFailClose) {
      throw const FileSystemException('stdin close failed');
    }
  }

  @override
  Future<void> get done => Future<void>.value();

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _ScriptNoopTree implements AgentActionProcessTreeController {
  const _ScriptNoopTree();

  @override
  bool get requiresAttachment => false;

  @override
  Future<Result<AgentActionProcessTreeLease>> attach(Process process) async => const Success(_ScriptNoopLease());

  @override
  Result<int> activeProcessCount(AgentActionProcessTreeLease lease) => const Success(0);

  @override
  Future<Result<void>> terminate(AgentActionProcessTreeLease lease) async => const Success(unit);

  @override
  Future<Result<void>> release(AgentActionProcessTreeLease lease) async => const Success(unit);
}

class _ScriptNoopLease implements AgentActionProcessTreeLease {
  const _ScriptNoopLease();

  @override
  bool get supportsTreeTermination => false;
}

class _HoldProcess implements Process {
  _HoldProcess({this.output = const Stream.empty(), this.errors = const Stream.empty()});

  final Stream<List<int>> output;
  final Stream<List<int>> errors;
  final Completer<int> _exit = Completer<int>();
  bool killCalled = false;

  void finish(int code) {
    if (!_exit.isCompleted) _exit.complete(code);
  }

  @override
  int get pid => 77;

  @override
  Future<int> get exitCode => _exit.future;

  @override
  Stream<List<int>> get stdout => output;

  @override
  Stream<List<int>> get stderr => errors;

  @override
  IOSink get stdin => _FakeIOSink();

  @override
  bool kill([ProcessSignal signal = ProcessSignal.sigterm]) {
    killCalled = true;
    return true;
  }
}
