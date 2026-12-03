import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:plug_agente/core/constants/agent_action_elevated_constants.dart';
import 'package:plug_agente/core/storage/global_storage_path_resolver.dart';
import 'package:plug_agente/domain/actions/actions.dart';
import 'package:plug_agente/infrastructure/actions/elevated_action_execution_canceller.dart';
import 'package:test/test.dart';

void main() {
  group('ElevatedActionExecutionCanceller', () {
    late Directory tempDir;
    late ElevatedActionExecutionCanceller canceller;

    setUp(() async {
      tempDir = await Directory.systemTemp.createTemp('elevated_canceller_test_');
      canceller = ElevatedActionExecutionCanceller(
        storageContext: GlobalStorageContext(appDirectoryPath: tempDir.path),
        now: () => DateTime.utc(2026, 5, 18, 12),
        helperStartGrace: Duration.zero,
      );
    });

    tearDown(() async {
      if (tempDir.existsSync()) {
        await tempDir.delete(recursive: true);
      }
    });

    test('should write cancel marker and remove pending request without inventing terminal status', () async {
      final requestPath = AgentActionElevatedConstants.requestFilePath(tempDir.path, 'exec-1');
      await File(requestPath).parent.create(recursive: true);
      await File(requestPath).writeAsString('{}');
      final materializedPath = AgentActionElevatedConstants.materializedFilePath(tempDir.path, 'exec-1');
      await File(materializedPath).parent.create(recursive: true);
      await File(materializedPath).writeAsString('{}');

      final result = await canceller.cancel(executionId: 'exec-1');

      expect(result.isSuccess(), isTrue);
      expect(result.getOrThrow().killed, isFalse);
      expect(result.getOrThrow().status, AgentActionExecutionStatus.cancelled);
      expect(
        File(AgentActionElevatedConstants.cancelFilePath(tempDir.path, 'exec-1')).existsSync(),
        isTrue,
      );
      expect(File(requestPath).existsSync(), isFalse);
      expect(
        File(AgentActionElevatedConstants.materializedFilePath(tempDir.path, 'exec-1')).existsSync(),
        isFalse,
      );
      expect(
        File(AgentActionElevatedConstants.statusFilePath(tempDir.path, 'exec-1')).existsSync(),
        isFalse,
      );
    });

    test('should wait for the helper terminal status instead of writing killed', () async {
      final statusPath = AgentActionElevatedConstants.statusFilePath(tempDir.path, 'exec-running');
      await File(statusPath).parent.create(recursive: true);
      await File(statusPath).writeAsString(
        jsonEncode(<String, Object?>{
          'version': AgentActionElevatedConstants.statusSchemaVersion,
          'executionId': 'exec-running',
          'status': 'running',
          'finishedAt': DateTime.utc(2026, 5, 18, 12).toIso8601String(),
          'processStartedAt': DateTime.utc(2026, 5, 18, 12).toIso8601String(),
          'pid': 44,
          'actionId': 'action',
          'processExecutable': 'cmd.exe',
          'redactionApplied': true,
        }),
      );

      var completed = false;
      final pending = canceller.cancel(executionId: 'exec-running').whenComplete(() => completed = true);
      await _waitUntil(
        () => File(AgentActionElevatedConstants.cancelFilePath(tempDir.path, 'exec-running')).existsSync(),
      );
      await Future<void>.delayed(const Duration(milliseconds: 50));
      expect(completed, isFalse);
      expect((jsonDecode(await File(statusPath).readAsString()) as Map)['status'], 'running');

      await File(statusPath).writeAsString(
        jsonEncode(<String, Object?>{
          'version': AgentActionElevatedConstants.statusSchemaVersion,
          'executionId': 'exec-running',
          'status': 'killed',
          'finishedAt': DateTime.utc(2026, 5, 18, 12, 0, 2).toIso8601String(),
          'pid': 44,
          'failureCode': AgentActionFailureCode.executionKilled,
          'failureMessage': 'Elevated execution was cancelled.',
          'redactionApplied': true,
        }),
      );

      final result = await pending;
      expect(result.isSuccess(), isTrue);
      expect(result.getOrThrow().killed, isTrue);
      expect(result.getOrThrow().status, AgentActionExecutionStatus.killed);
      expect(result.getOrThrow().pid, 44);
    });

    test('should not invent killed after the helper status file is consumed', () async {
      final statusPath = AgentActionElevatedConstants.statusFilePath(tempDir.path, 'exec-consumed');
      await File(statusPath).parent.create(recursive: true);
      await File(statusPath).writeAsString(
        jsonEncode(<String, Object?>{
          'version': AgentActionElevatedConstants.statusSchemaVersion,
          'executionId': 'exec-consumed',
          'status': 'running',
          'finishedAt': DateTime.utc(2026, 5, 18, 12).toIso8601String(),
          'processStartedAt': DateTime.utc(2026, 5, 18, 12).toIso8601String(),
          'pid': 45,
          'actionId': 'action',
          'processExecutable': 'cmd.exe',
          'redactionApplied': true,
        }),
      );

      var completed = false;
      final pending = canceller.cancel(executionId: 'exec-consumed').whenComplete(() => completed = true);
      await _waitUntil(
        () => File(AgentActionElevatedConstants.cancelFilePath(tempDir.path, 'exec-consumed')).existsSync(),
      );
      await Future<void>.delayed(const Duration(milliseconds: 50));
      expect(completed, isFalse);
      await File(statusPath).delete();

      final result = await pending;
      expect(result.isError(), isTrue);
      expect(
        (result.exceptionOrNull()! as ActionFailure).code,
        AgentActionFailureCode.processNotActive,
      );
    });

    test('should keep the cancel nonce when a later cancel cannot read materialized', () async {
      final materializedPath = AgentActionElevatedConstants.materializedFilePath(tempDir.path, 'exec-nonce');
      await File(materializedPath).parent.create(recursive: true);
      await File(materializedPath).writeAsString(jsonEncode({'nonce': 'secret-nonce'}));

      final first = await canceller.cancel(executionId: 'exec-nonce');
      expect(first.isSuccess(), isTrue);
      expect(File(materializedPath).existsSync(), isFalse);
      final cancelPath = AgentActionElevatedConstants.cancelFilePath(tempDir.path, 'exec-nonce');
      expect(
        (jsonDecode(await File(cancelPath).readAsString()) as Map)['nonce'],
        'secret-nonce',
      );

      final second = await canceller.cancel(executionId: 'exec-nonce');
      expect(second.isSuccess(), isTrue);
      expect(
        (jsonDecode(await File(cancelPath).readAsString()) as Map)['nonce'],
        'secret-nonce',
      );
    });

    test('should keep existing terminal status unchanged', () async {
      final statusPath = AgentActionElevatedConstants.statusFilePath(tempDir.path, 'exec-2');
      await File(statusPath).parent.create(recursive: true);
      await File(statusPath).writeAsString(
        jsonEncode(<String, Object?>{
          'version': AgentActionElevatedConstants.statusSchemaVersion,
          'executionId': 'exec-2',
          'status': 'succeeded',
          'finishedAt': DateTime.utc(2026, 5, 18, 12).toIso8601String(),
          'redactionApplied': true,
        }),
      );

      final result = await canceller.cancel(executionId: 'exec-2');

      expect(result.isSuccess(), isTrue);
      expect(result.getOrThrow().killed, isFalse);
      expect(result.getOrThrow().status, AgentActionExecutionStatus.succeeded);
      final status = jsonDecode(await File(statusPath).readAsString()) as Map<String, dynamic>;
      expect(status['status'], 'succeeded');
    });
  });
}

Future<void> _waitUntil(bool Function() condition) async {
  final deadline = DateTime.now().add(const Duration(seconds: 2));
  while (!condition()) {
    if (!DateTime.now().isBefore(deadline)) {
      fail('Timed out waiting for elevated cancel marker');
    }
    await Future<void>.delayed(const Duration(milliseconds: 10));
  }
}
