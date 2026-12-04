import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:plug_agente_elevated_runner/src/elevated_contract.dart';
import 'package:plug_agente_elevated_runner/src/elevated_launch_spec.dart';
import 'package:plug_agente_elevated_runner/src/elevated_process_runner.dart';
import 'package:plug_agente_elevated_runner/src/elevated_sqlite_store.dart';
import 'package:plug_agente_elevated_runner/src/elevated_status_writer.dart';
import 'package:test/test.dart';
import 'package:win32/win32.dart';
import 'package:windows_action_runtime/windows_action_runtime.dart';

void main() {
  late Directory directory;
  setUp(
    () async => directory = await Directory.systemTemp.createTemp(
      'elevated_process_test_',
    ),
  );
  tearDown(() async => directory.delete(recursive: true));

  ElevatedExecutionContext context({
    bool stdout = true,
    bool stderr = true,
    int runtime = 10000,
    bool killOnTimeout = true,
    int maxBytes = 64,
  }) => ElevatedExecutionContext(
    executionId: 'execution',
    actionId: 'action',
    actionType: 'commandLine',
    definitionState: 'active',
    config: const {},
    policies: {
      'elevated': {'runElevated': true},
      'capture': {
        'captureStdout': stdout,
        'captureStderr': stderr,
        'maxCapturedOutputBytes': maxBytes,
      },
      'timeout': {
        'maxRuntimeMs': runtime,
        'killMainProcessOnTimeout': killOnTimeout,
      },
    },
  );
  ElevatedLaunchSpec command(String text, {int cpu = 0}) => ElevatedLaunchSpec(
    executable: 'cmd.exe',
    arguments: ['/d', '/c', text],
    commandPreview: '[REDACTED]',
    cpuLimitPercent: cpu,
  );

  test('disabled capture does not retain stdout or stderr', () async {
    final result = await ElevatedProcessRunner(appDirectoryPath: directory.path)
        .run(
          context: context(stdout: false, stderr: false),
          launch: command('echo secret & echo error 1>&2'),
          materializedNonce: 'nonce',
        );
    expect(result.status, 'succeeded', reason: result.failureMessage);
    expect(result.stdoutText, isNull);
    expect(result.stderrText, isNull);
    expect(result.stdoutTruncated, isFalse);
  }, skip: !Platform.isWindows);

  test(
    'captures only the enabled stream and bounds native retention',
    () async {
      final result =
          await ElevatedProcessRunner(appDirectoryPath: directory.path).run(
            context: context(stderr: false, maxBytes: 5),
            launch: command('echo abcdefghijklmnop & echo secret 1>&2'),
            materializedNonce: 'nonce',
          );
      expect(result.status, 'succeeded', reason: result.failureMessage);
      expect(result.stdoutText, 'abcde');
      expect(result.stdoutTruncated, isTrue);
      expect(result.stderrText, isNull);
    },
    skip: !Platform.isWindows,
  );

  test(
    'publishes identity and job CPU before terminal result with CPU cap',
    () async {
      final writer = _RecordingWriter(directory.path);
      final result =
          await ElevatedProcessRunner(
            appDirectoryPath: directory.path,
            statusWriter: writer,
          ).run(
            context: context(),
            launch: command(
              'ping -n 3 127.0.0.1 >nul & echo complete',
              cpu: 50,
            ),
            materializedNonce: 'nonce',
          );
      expect(result.status, 'succeeded', reason: result.failureMessage);
      expect(writer.samples.length, greaterThanOrEqualTo(2));
      final first = writer.samples.first;
      final last = writer.samples.last;
      expect(first.status, 'running');
      expect(first.pid, greaterThan(0));
      expect(first.processExecutable, 'cmd.exe');
      expect(first.cpuLimitPercent, 50);
      expect(first.cpuMicroseconds, isNotNull);
      expect(
        last.cpuMicroseconds,
        greaterThanOrEqualTo(first.cpuMicroseconds!),
      );
      expect(result.pid, first.pid);
      expect(result.processStartedAt, first.processStartedAt);
    },
    skip: !Platform.isWindows,
  );

  test('timeout terminates the tree and completes output readers', () async {
    final watch = Stopwatch()..start();
    final result = await ElevatedProcessRunner(appDirectoryPath: directory.path)
        .run(
          context: context(runtime: 300),
          launch: command('ping -n 30 127.0.0.1'),
          materializedNonce: 'nonce',
        );
    expect(result.status, 'timedOut', reason: result.failureMessage);
    expect(watch.elapsed, lessThan(const Duration(seconds: 8)));
  }, skip: !Platform.isWindows);

  test('start /b child stays in the job until success', () async {
    final watch = Stopwatch()..start();
    final result = await ElevatedProcessRunner(appDirectoryPath: directory.path)
        .run(
          context: context(runtime: 15000),
          launch: command('echo prefix&start /b ping -n 3 127.0.0.1&exit /b 0'),
          materializedNonce: 'nonce',
        );
    expect(result.status, 'succeeded', reason: result.failureMessage);
    expect(
      watch.elapsed,
      greaterThan(const Duration(milliseconds: 800)),
      reason:
          'success must wait for the start /b child instead of the cmd exit',
    );
  }, skip: !Platform.isWindows);

  test('timeout does not report timedOut before the process exits', () async {
    final process = _HoldProcess();
    final runner = ElevatedProcessRunner(
      appDirectoryPath: directory.path,
      processStarter:
          (
            executable,
            arguments, {
            workingDirectory,
            runInShell = false,
          }) async => process,
    );
    var completed = false;
    final pending = runner
        .run(
          context: context(runtime: 1),
          launch: command('ignored'),
          materializedNonce: 'nonce',
        )
        .whenComplete(() => completed = true);

    await Future<void>.delayed(const Duration(milliseconds: 800));
    expect(completed, isFalse);
    expect(process.killCalled, isTrue);
    process.finish(1);

    final result = await pending;
    expect(result.status, 'timedOut', reason: result.failureMessage);
  });

  test('a disabled kill-on-timeout policy waits for the real exit', () async {
    final process = _HoldProcess();
    final runner = ElevatedProcessRunner(
      appDirectoryPath: directory.path,
      processStarter:
          (
            executable,
            arguments, {
            workingDirectory,
            runInShell = false,
          }) async => process,
    );
    final policies = context(runtime: 1);
    final pending = runner.run(
      context: ElevatedExecutionContext(
        executionId: policies.executionId,
        actionId: policies.actionId,
        actionType: policies.actionType,
        definitionState: policies.definitionState,
        config: policies.config,
        policies: {
          ...policies.policies,
          'timeout': {'maxRuntimeMs': 1, 'killMainProcessOnTimeout': false},
        },
      ),
      launch: command('ignored'),
      materializedNonce: 'nonce',
    );
    await Future<void>.delayed(const Duration(milliseconds: 400));
    expect(process.killCalled, isFalse);
    process.finish(0);
    final result = await pending;
    expect(result.status, 'succeeded', reason: result.failureMessage);
    expect(result.exitCode, 0);
  });

  for (final scenario in ['timeout', 'cancel', 'unlimited']) {
    test('handles $scenario while only elevated descendants remain', () async {
      final job = _HeldJob();
      var completed = false;
      final pending =
          ElevatedProcessRunner(appDirectoryPath: directory.path, jobApi: job)
              .run(
                context: context(
                  runtime: 2000,
                  killOnTimeout: scenario == 'timeout',
                ),
                launch: command('exit /b 0'),
                materializedNonce: 'nonce',
              )
              .whenComplete(() => completed = true);
      try {
        await job.waiting.future.timeout(const Duration(seconds: 5));
        if (scenario == 'cancel') {
          final marker = File(
            ElevatedContract.cancelFilePath(directory.path, 'execution'),
          );
          await marker.parent.create(recursive: true);
          await marker.writeAsString(jsonEncode({'nonce': 'nonce'}));
        }
        await Future<void>.delayed(const Duration(milliseconds: 2300));
        expect(completed, isFalse);
        expect(job.terminateCalls > 0, scenario != 'unlimited');
      } finally {
        job.holdMembers = false;
        await pending;
      }
      final result = await pending;
      expect(result.status, switch (scenario) {
        'timeout' => 'timedOut',
        'cancel' => 'killed',
        _ => 'succeeded',
      });
    }, skip: !Platform.isWindows);
  }

  test('matching cancellation nonce stops the job', () async {
    final path = File(
      ElevatedContract.cancelFilePath(directory.path, 'execution'),
    );
    await path.parent.create(recursive: true);
    await path.writeAsString(jsonEncode({'nonce': 'nonce'}));
    final result = await ElevatedProcessRunner(appDirectoryPath: directory.path)
        .run(
          context: context(),
          launch: command('ping -n 30 127.0.0.1'),
          materializedNonce: 'nonce',
        );
    expect(result.status, 'killed', reason: result.failureMessage);
    expect(path.existsSync(), isFalse);
  }, skip: !Platform.isWindows);

  test(
    'CPU refusal fails before suspended command can create a file',
    () async {
      final marker = File('${directory.path}/must-not-exist.txt');
      final result =
          await ElevatedProcessRunner(
            appDirectoryPath: directory.path,
            jobApi: _RefusedCpu(),
          ).run(
            context: context(),
            launch: command('echo started > "${marker.path}"', cpu: 50),
            materializedNonce: 'nonce',
          );
      expect(result.status, 'failed');
      expect(result.failureMessage, contains('CPU limit'));
      expect(marker.existsSync(), isFalse);
    },
    skip: !Platform.isWindows,
  );

  test('rejects invalid CPU limit before launching a process', () async {
    var launched = false;
    final runner = ElevatedProcessRunner(
      appDirectoryPath: directory.path,
      processStarter:
          (exe, args, {workingDirectory, runInShell = false}) async {
            launched = true;
            throw StateError('must not launch');
          },
    );
    final result = await runner.run(
      context: context(),
      launch: command('echo no', cpu: 101),
      materializedNonce: 'nonce',
    );
    expect(result.status, 'failed');
    expect(result.failureMessage, contains('CPU limit'));
    expect(launched, isFalse);
    for (final value in [-1, 101, 12.5, '50']) {
      expect(
        () => ElevatedLaunchSpec.fromJson({
          'executable': 'cmd.exe',
          'arguments': [],
          'cpuLimitPercent': value,
        }),
        throwsFormatException,
      );
    }
  });
}

class _HoldProcess implements Process {
  final Completer<int> _exit = Completer<int>();
  bool killCalled = false;

  void finish(int code) {
    if (!_exit.isCompleted) _exit.complete(code);
  }

  @override
  int get pid => 9;

  @override
  Future<int> get exitCode => _exit.future;

  @override
  Stream<List<int>> get stdout => const Stream.empty();

  @override
  Stream<List<int>> get stderr => const Stream.empty();

  @override
  IOSink get stdin => _ClosedInput();

  @override
  bool kill([ProcessSignal signal = ProcessSignal.sigterm]) {
    killCalled = true;
    return true;
  }
}

class _ClosedInput implements IOSink {
  @override
  Future<void> close() async {}

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _RefusedCpu extends WindowsActionJobApi {
  @override
  Win32Result<bool> configureCpu(HANDLE job, int percent) =>
      const Win32Result(value: false, error: WIN32_ERROR(50));
}

class _HeldJob extends WindowsActionJobApi {
  final waiting = Completer<void>();
  bool holdMembers = true;
  int terminateCalls = 0;

  @override
  Win32Result<int> activeProcesses(HANDLE job) {
    if (!waiting.isCompleted) waiting.complete();
    return holdMembers
        ? const Win32Result(value: 1, error: WIN32_ERROR(0))
        : super.activeProcesses(job);
  }

  @override
  Win32Result<bool> terminate(HANDLE job, int exitCode) {
    terminateCalls++;
    return super.terminate(job, exitCode);
  }
}

class _RecordingWriter extends ElevatedStatusWriter {
  _RecordingWriter(String path) : super(appDirectoryPath: path);
  final List<ElevatedStatusPayload> samples = [];
  @override
  Future<void> write(ElevatedStatusPayload payload) async {
    samples.add(payload);
    await super.write(payload);
  }
}
