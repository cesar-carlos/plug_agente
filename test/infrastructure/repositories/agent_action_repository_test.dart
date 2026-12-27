import 'dart:convert';

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:plug_agente/core/constants/agent_action_captured_output_constants.dart';
import 'package:plug_agente/domain/actions/actions.dart';
import 'package:plug_agente/domain/actions/agent_action_captured_output_chunker.dart';
import 'package:plug_agente/domain/errors/failures.dart' show DatabaseFailure;
import 'package:plug_agente/domain/repositories/i_agent_action_history_page.dart';
import 'package:plug_agente/infrastructure/repositories/agent_action_drift_mapper.dart';
import 'package:plug_agente/infrastructure/repositories/agent_action_repository.dart';
import 'package:plug_agente/infrastructure/repositories/agent_config_drift_database.dart';

class _ObservedDatabase extends AppDatabase {
  _ObservedDatabase() : super(executor: NativeDatabase.memory());

  final rollbackErrors = <Exception>[];

  @override
  Future<T> transaction<T>(Future<T> Function() action, {bool requireNew = false}) async {
    try {
      return await super.transaction(action, requireNew: requireNew);
    } on Exception catch (error) {
      rollbackErrors.add(error);
      rethrow;
    }
  }
}

void main() {
  group('AgentActionRepository', () {
    late AppDatabase database;
    late AgentActionRepository repository;

    setUp(() {
      database = AppDatabase(executor: NativeDatabase.memory());
      repository = AgentActionRepository(database);
    });

    tearDown(() async {
      await database.close();
    });

    test('an unused key has no receipt on a fresh database', () async {
      final result = await repository.listExecutions(actionId: 'saved', idempotencyKey: 'fresh');
      expect(result.isSuccess(), isTrue);
      expect(result.getOrThrow(), isEmpty);
    });

    test('persists an unguarded queue record without inventing an idempotency key', () async {
      // Storage accepts nullable history fields. Hub dispatch validates the key separately.
      final entry = AgentActionExecution(
        id: 'keyless',
        actionId: 'saved',
        actionType: AgentActionType.executable,
        status: AgentActionExecutionStatus.queued,
        requestedAt: DateTime.utc(2026),
        source: AgentActionRequestSource.remoteHub,
      );

      expect((await repository.saveExecution(entry)).getOrThrow().id, entry.id);
      final stored = (await AgentActionRepository(database).getExecution(entry.id)).getOrThrow();
      expect(stored.source, AgentActionRequestSource.remoteHub);
      expect(stored.status, AgentActionExecutionStatus.queued);
      expect(stored.idempotencyKey, isNull);
      expect(stored.consumeGuardedKey, isFalse);
    });

    test('an unused key on an ordinary queued record stays available after cleanup', () async {
      final entry = AgentActionExecution(
        id: 'ordinary',
        actionId: 'saved',
        actionType: AgentActionType.executable,
        status: AgentActionExecutionStatus.queued,
        requestedAt: DateTime.utc(2026),
        source: AgentActionRequestSource.remoteHub,
        idempotencyKey: 'ordinary-key',
      );
      final saved = await repository.saveExecution(entry);
      expect(saved.isSuccess(), isTrue);
      expect(saved.getOrThrow().idempotencyKey, 'ordinary-key');
      final terminal = entry.copyWith(
        status: AgentActionExecutionStatus.succeeded,
        finishedAt: DateTime.utc(2026, 1, 2),
      );
      expect((await repository.saveExecution(terminal)).isSuccess(), isTrue);
      expect((await repository.cleanupExecutions(olderThan: DateTime.utc(2026, 2))).getOrThrow(), 1);
      final lookup = await repository.listExecutions(actionId: entry.actionId, idempotencyKey: entry.idempotencyKey);
      expect(lookup.isSuccess(), isTrue);
      expect(lookup.getOrThrow(), isEmpty);
    });

    test('invalid guarded admissions leave no execution or consumed key behind', () async {
      final observed = _ObservedDatabase();
      addTearDown(observed.close);
      final admissions = AgentActionRepository(observed);
      AgentActionExecution admission(
        String id, {
        String? key = 'valid',
        AgentActionRequestSource source = AgentActionRequestSource.remoteHub,
        AgentActionExecutionStatus status = AgentActionExecutionStatus.queued,
      }) => AgentActionExecution(
        id: id,
        actionId: 'saved',
        actionType: AgentActionType.executable,
        status: status,
        requestedAt: DateTime.utc(2026),
        source: source,
        idempotencyKey: key,
        consumeGuardedKey: true,
      );
      final invalidAdmissions = [
        admission('missing', key: null),
        admission('empty', key: '  '),
        admission('local', source: AgentActionRequestSource.localUi),
        admission('late', status: AgentActionExecutionStatus.running),
      ];
      final failures = <Exception?>[];
      final causes = <Object?>[];
      for (final invalid in invalidAdmissions) {
        final result = await admissions.saveExecution(invalid);
        final failure = result.exceptionOrNull();
        expect(failure, isA<DatabaseFailure>());
        failures.add(failure);
        final original = result.exceptionOrNull()! as DatabaseFailure;
        final cause = original.cause;
        expect(cause, isA<FormatException>());
        causes.add(cause);
      }
      final before = (await admissions.listExecutions()).getOrThrow();
      expect(before, isEmpty);
      final accepted = await admissions.saveExecution(admission('accepted'));
      final saved = accepted.isSuccess();
      expect(saved, isTrue);
      final acceptedId = accepted.getOrThrow().id;
      expect(acceptedId, 'accepted');
      final history = (await admissions.listExecutions(actionId: 'saved')).getOrThrow();
      expect(history.map((row) => row.id), [acceptedId]);
      expect(saved, history.isNotEmpty);
      expect(history.length - before.length, 1);
      final rejected = failures.whereType<DatabaseFailure>();
      expect(rejected.map((error) => error.context['execution_id']), invalidAdmissions.map((row) => row.id));
      expect(observed.rollbackErrors, hasLength(invalidAdmissions.length));
      expect(observed.rollbackErrors, hasLength(causes.length));
      for (final (index, cause) in causes.indexed) {
        expect(cause, same(observed.rollbackErrors[index]));
      }
    });

    test('consumes the guarded key with queue admission and keeps it after history cleanup', () async {
      AgentActionExecution queued(
        String id, {
        bool guarded = true,
        String? key = 'opaque-key',
        AgentActionRequestSource source = AgentActionRequestSource.remoteHub,
      }) => AgentActionExecution(
        id: id,
        actionId: 'a1',
        actionType: AgentActionType.executable,
        status: AgentActionExecutionStatus.queued,
        requestedAt: DateTime.utc(2026),
        source: source,
        idempotencyKey: key,
        consumeGuardedKey: guarded,
      );
      final concurrent = await Future.wait([
        repository.saveExecution(queued('first')),
        repository.saveExecution(queued('second')),
      ]);
      expect(concurrent.where((v) => v.isSuccess()), hasLength(1));
      final execution = concurrent.firstWhere((v) => v.isSuccess()).getOrThrow();
      final receipt = await repository.listExecutions(actionId: 'a1', idempotencyKey: 'opaque-key', limit: 1);
      expect(receipt.isSuccess(), isTrue);
      expect(receipt.getOrThrow().single.id, execution.id);
      final terminal = execution.copyWith(
        status: AgentActionExecutionStatus.succeeded,
        finishedAt: DateTime.utc(2026, 1, 2),
      );
      expect((await repository.saveExecution(terminal)).isSuccess(), isTrue);
      expect((await repository.cleanupExecutions(olderThan: DateTime.utc(2026, 2))).getOrThrow(), 1);
      final reopened = AgentActionRepository(database);
      // Only an exact lookup can distinguish a purged receipt from a filtered page.
      final pages = await Future.wait([
        reopened.listExecutions(actionId: 'a1'),
        reopened.listExecutions(idempotencyKey: 'opaque-key'),
        reopened.listExecutions(actionId: 'a1', idempotencyKey: 'unused-key'),
        reopened.listExecutions(
          actionId: 'a1',
          idempotencyKey: 'opaque-key',
          statuses: {AgentActionExecutionStatus.queued},
        ),
        reopened.listExecutions(actionId: 'a1', idempotencyKey: 'opaque-key', requestedAfter: DateTime.utc(2026)),
        reopened.listExecutions(
          actionId: 'a1',
          idempotencyKey: 'opaque-key',
          after: AgentActionHistoryCursor(DateTime.utc(2026), 'last'),
        ),
      ]);
      final outcomes = <bool>[];
      final filteredIds = <String>[];
      for (final page in pages) {
        final listed = page.isSuccess();
        expect(listed, isTrue);
        final rows = page.getOrThrow();
        expect(rows, isEmpty);
        outcomes.add(listed);
        filteredIds.addAll(rows.map((row) => row.id));
      }
      final check = await reopened.listExecutions(actionId: 'a1', idempotencyKey: 'opaque-key', limit: 1);
      expect(check.exceptionOrNull(), isA<ActionValidationFailure>());
      final missing = check.exceptionOrNull()! as ActionValidationFailure;
      final reason = missing.context['reason'];
      final retryable = missing.context['retryable'];
      expect(reason, 'ACTION_RECEIPT_UNAVAILABLE');
      expect(retryable, isFalse);
      expect((await reopened.saveExecution(queued('third'))).isError(), isTrue);
      final downgrade = await reopened.saveExecution(queued('downgrade', guarded: false));
      final downgradeError = downgrade.exceptionOrNull();
      expect(downgradeError, isA<DatabaseFailure>());
      final unfiltered = await reopened.listExecutions();
      final remaining = unfiltered.getOrThrow();
      expect(remaining, isEmpty);
      // A consumed key must not block independent records without a key.
      final independent = await reopened.saveExecution(queued('keyless', guarded: false, key: null));
      expect(independent.isSuccess(), isTrue);
      final admittedKey = independent.getOrThrow().idempotencyKey;
      expect(admittedKey, isNull);
      final retry = await reopened.saveExecution(queued('retry', guarded: false));
      expect(retry.exceptionOrNull(), isA<DatabaseFailure>());
      final historyIds = (await reopened.listExecutions()).getOrThrow().map((row) => row.id);
      expect(historyIds, ['keyless']);
      // Read the consumed key before creating a local receipt with that same key.
      final original = await repository.listExecutions(actionId: 'a1', idempotencyKey: 'opaque-key');
      expect(original.exceptionOrNull(), isA<ActionValidationFailure>());
      final refusal = original.exceptionOrNull()! as ActionValidationFailure;
      final local = queued('local', guarded: false, source: AgentActionRequestSource.localUi);
      final localSave = await reopened.saveExecution(local);
      expect(localSave.isSuccess(), isTrue);
      expect(localSave.getOrThrow().source, AgentActionRequestSource.localUi);
      final stored = (await reopened.getExecution('keyless')).getOrThrow();
      expect(stored.idempotencyKey, admittedKey);
      expect(historyIds, contains(stored.id));
      expect(reason, refusal.context['reason']);
      expect(retryable, refusal.isRecoverable);
      expect(outcomes, everyElement(unfiltered.isSuccess()));
      expect(filteredIds, remaining.map((row) => row.id));
      final refused = await repository.getExecution('downgrade');
      expect(downgradeError != null, refused.isError());
      final failure = downgradeError! as DatabaseFailure;
      expect(failure.cause, isA<FormatException>());
      expect(failure.cause.toString(), contains('cannot be downgraded'));
    });

    test('should save and load action definition with config and policies', () async {
      final definition = AgentActionDefinition(
        id: 'action-1',
        name: 'Transmit Data7 project',
        description: 'Runs Data7 executor',
        state: AgentActionState.active,
        config: DeveloperActionConfig.data7Executor(
          executorPath: const AgentActionPathReference(
            originalPath: r'C:\Data7\bin\Executor.exe',
            canonicalPath: r'C:\Data7\bin\Executor.exe',
            existsAtValidation: true,
          ),
          projectPath: const AgentActionPathReference(
            originalPath: r'C:\Data7\Transmissao\Transmissor.7Proj',
          ),
          data7ConfigPath: const AgentActionPathReference(
            originalPath: r'C:\Data7\bin\Data7.Config',
          ),
          connectionId: '34512A51-672C-4ECE-9991-F43E175E7A8B',
          connectionLabel: 'Data7',
          connectionSnapshotHash: 'hash-redacted',
        ),
        policies: AgentActionDefinitionPolicies(
          remote: AgentActionRemotePolicy(
            isEnabled: true,
            approvedBy: 'local-user',
            approvedAt: DateTime.utc(2026, 5, 15),
            approvalReason: 'Approved test',
          ),
          queue: const AgentActionQueuePolicy(
            maxConcurrent: 2,
            maxQueued: 10,
            queueTimeout: Duration(minutes: 2),
            concurrencyBehavior: AgentActionConcurrencyBehavior.reject,
          ),
          timeout: const AgentActionTimeoutPolicy(
            maxRuntime: Duration(minutes: 10),
          ),
          context: const AgentActionContextPolicy(
            allowedContextExtensions: {'.json'},
            maxContextBytes: 1024,
          ),
          exitCode: const AgentActionExitCodePolicy(
            acceptedExitCodes: {0, 2},
          ),
          path: const AgentActionPathPolicy(
            allowedWorkingDirectories: {r'C:\Data7'},
            allowedContextDirectories: {r'C:\Data7\Contextos'},
          ),
        ),
        definitionVersion: 3,
        definitionSnapshotHash: 'definition-hash',
        createdAt: DateTime.utc(2026, 5, 15),
        updatedAt: DateTime.utc(2026, 5, 15, 1),
      );

      final saveResult = await repository.saveDefinition(definition);
      final loadResult = await repository.getDefinition('action-1');

      expect(saveResult.isSuccess(), isTrue);
      final loaded = loadResult.getOrThrow();
      expect(loaded.id, definition.id);
      expect(loaded.type, AgentActionType.developer);
      expect(loaded.state, AgentActionState.active);
      expect(loaded.policies.remote.canRunSavedAction, isTrue);
      expect(loaded.policies.queue.maxConcurrent, 2);
      expect(loaded.policies.context.allowedContextExtensions, {'.json'});
      expect(loaded.policies.exitCode.acceptedExitCodes, {0, 2});
      expect(loaded.policies.path.allowedWorkingDirectories, {r'C:\Data7'});
      expect(loaded.policies.path.allowedContextDirectories, {
        r'C:\Data7\Contextos',
      });

      final config = loaded.config as DeveloperActionConfig;
      expect(config.connectionId, '34512A51-672C-4ECE-9991-F43E175E7A8B');
      expect(config.connectionLabel, 'Data7');
      expect(config.connectionSnapshotHash, 'hash-redacted');
    });

    test('should roundtrip execution telemetry fields', () async {
      final queueStartedAt = DateTime.utc(2026, 5, 16, 10, 0, 1);
      final execution = AgentActionExecution(
        id: 'telemetry-1',
        actionId: 'action-1',
        actionType: AgentActionType.commandLine,
        status: AgentActionExecutionStatus.failed,
        requestedAt: DateTime.utc(2026, 5, 16, 10),
        source: AgentActionRequestSource.remoteHub,
        idempotencyKey: 'idem-99',
        requestedBy: 'hub-user',
        traceId: 'trace-xyz',
        triggerId: 't-1',
        triggerType: AgentActionTriggerType.remote,
        scheduledAt: DateTime.utc(2026, 5, 16, 9, 59),
        triggeredAt: DateTime.utc(2026, 5, 16, 10, 0, 2),
        queueStartedAt: queueStartedAt,
        processStartedAt: DateTime.utc(2026, 5, 16, 10, 0, 3),
        finishedAt: DateTime.utc(2026, 5, 16, 10, 1),
        exitCode: 1,
        definitionSnapshotHash: 'sha256:def',
        contextHash: 'sha256:ctx',
        redactionApplied: true,
        failureCode: AgentActionFailureCode.exitCodeRejected,
        failurePhase: 'process_exit',
        failureMessage: 'Bad exit.',
      );

      final saveResult = await repository.saveExecution(execution);
      expect(saveResult.isSuccess(), isTrue);

      final listResult = await repository.listExecutions(actionId: 'action-1');
      final loaded = listResult.getOrThrow().singleWhere((e) => e.id == 'telemetry-1');

      expect(loaded.idempotencyKey, 'idem-99');
      expect(loaded.requestedBy, 'hub-user');
      expect(loaded.traceId, 'trace-xyz');
      expect(loaded.triggerId, 't-1');
      expect(loaded.triggerType, AgentActionTriggerType.remote);
      expect(loaded.scheduledAt?.toUtc(), DateTime.utc(2026, 5, 16, 9, 59));
      expect(loaded.triggeredAt?.toUtc(), DateTime.utc(2026, 5, 16, 10, 0, 2));
      expect(loaded.queueStartedAt?.toUtc(), queueStartedAt);
      expect(loaded.definitionSnapshotHash, 'sha256:def');
      expect(loaded.contextHash, 'sha256:ctx');
      expect(loaded.redactionApplied, isTrue);
      expect(loaded.source, AgentActionRequestSource.remoteHub);
      expect(loaded.failureMessage, 'Bad exit.');
    });

    test('should return action not found failure for missing definition', () async {
      final result = await repository.getDefinition('missing');

      expect(result.isError(), isTrue);
      expect(result.exceptionOrNull(), isA<ActionNotFoundFailure>());
    });

    test('runtime updates preserve edits and never recreate deleted triggers', () async {
      await repository.saveDefinition(_buildMinimalDefinition('action-1'));
      final original = (await repository.saveTrigger(
        const AgentActionTrigger(
          id: 'runtime-trigger',
          actionId: 'action-1',
          type: AgentActionTriggerType.daily,
          schedule: AgentActionTriggerSchedule(timeOfDayMinutes: 60),
        ),
      )).getOrThrow();
      final runAt = DateTime.utc(2026, 10, 14, 12);
      final updated = original.copyWith(lastRunAt: runAt);
      expect((await repository.updateTriggerRuntime(original, updated)).getOrThrow(), isTrue);
      final fresh = (await repository.getTrigger(original.id)).getOrThrow();
      expect(fresh.lastRunAt!.isAtSameMomentAs(runAt), isTrue);
      expect((await repository.updateTriggerRuntime(original, updated)).getOrThrow(), isFalse);
      await repository.saveTrigger(fresh.copyWith(isEnabled: false, name: 'Edited'));
      expect((await repository.updateTriggerRuntime(fresh, fresh.copyWith(lastRunAt: runAt))).getOrThrow(), isFalse);
      final edited = (await repository.getTrigger(original.id)).getOrThrow();
      expect(edited.isEnabled, isFalse);
      expect(edited.name, 'Edited');
      await repository.deleteTrigger(original.id);
      expect((await repository.updateTriggerRuntime(edited, updated)).getOrThrow(), isFalse);
      expect((await repository.getTrigger(original.id)).exceptionOrNull(), isA<ActionNotFoundFailure>());
    });

    test('should save, list and delete action triggers', () async {
      // Trigger.actionId now has an FK to agent_action_definition_table; the
      // parent row must exist before the trigger can be inserted.
      await repository.saveDefinition(_buildMinimalDefinition('action-1'));

      const trigger = AgentActionTrigger(
        id: 'trigger-1',
        actionId: 'action-1',
        type: AgentActionTriggerType.weekly,
        name: 'Weekly run',
        schedule: AgentActionTriggerSchedule(
          timeOfDayMinutes: 8 * 60,
          weekdays: {1, 3, 5},
          timezoneId: 'America/Cuiaba',
        ),
      );

      final saveResult = await repository.saveTrigger(trigger);
      final getResult = await repository.getTrigger('trigger-1');
      final listResult = await repository.listTriggers(
        actionId: 'action-1',
        isEnabled: true,
        types: {AgentActionTriggerType.weekly},
      );
      final deleteResult = await repository.deleteTrigger('trigger-1');
      final afterDelete = await repository.listTriggers(actionId: 'action-1');

      expect(saveResult.isSuccess(), isTrue);
      final loaded = getResult.getOrThrow();
      expect(loaded.id, 'trigger-1');
      expect(loaded.type, AgentActionTriggerType.weekly);
      expect(loaded.schedule.weekdays, {1, 3, 5});
      expect(loaded.schedule.timezoneId, 'America/Cuiaba');
      expect(listResult.getOrThrow().map((item) => item.id), ['trigger-1']);
      expect(deleteResult.isSuccess(), isTrue);
      expect(afterDelete.getOrThrow(), isEmpty);
    });

    test('cleanupExecutions rolls back when execution delete fails inside transaction', () async {
      final largeStdout = 'z' * 20 * 1024;
      final execution = AgentActionExecution(
        id: 'cleanup-rollback',
        actionId: 'action-1',
        actionType: AgentActionType.commandLine,
        status: AgentActionExecutionStatus.succeeded,
        requestedAt: DateTime.utc(2026, 5, 10),
        source: AgentActionRequestSource.scheduler,
        finishedAt: DateTime.utc(2026, 5, 10, 1),
        stdoutText: largeStdout,
      );

      await repository.saveExecution(execution);

      final chunksBefore = await database.select(database.agentActionCapturedOutputChunkTable).get();
      expect(chunksBefore, isNotEmpty);

      await database.customStatement('''
        CREATE TRIGGER test_abort_cleanup_exec_delete
        BEFORE DELETE ON agent_action_execution_table
        WHEN OLD.id = 'cleanup-rollback'
        BEGIN
          SELECT RAISE(ABORT, 'test simulated failure');
        END;
      ''');

      final cleanupResult = await repository.cleanupExecutions(
        olderThan: DateTime.utc(2026, 5, 12),
      );

      expect(cleanupResult.isError(), isTrue);
      final loaded = await repository.getExecution('cleanup-rollback');
      expect(loaded.isSuccess(), isTrue);
      expect(loaded.getOrThrow().id, 'cleanup-rollback');
      final chunksAfter = await database.select(database.agentActionCapturedOutputChunkTable).get();
      expect(chunksAfter, isNotEmpty);
    });

    test('should apply default listExecutions limit when limit is omitted', () async {
      for (var index = 0; index < 505; index++) {
        await repository.saveExecution(
          AgentActionExecution(
            id: 'exec-limit-$index',
            actionId: 'action-1',
            actionType: AgentActionType.commandLine,
            status: AgentActionExecutionStatus.succeeded,
            requestedAt: DateTime.utc(2026, 5, 15, 0, 0, index),
            source: AgentActionRequestSource.localUi,
            finishedAt: DateTime.utc(2026, 5, 15, 1),
          ),
        );
      }

      final defaultResult = await repository.listExecutions(actionId: 'action-1');
      final unlimitedResult = await repository.listExecutions(
        actionId: 'action-1',
        limit: 0,
      );

      expect(defaultResult.getOrThrow(), hasLength(500));
      expect(unlimitedResult.getOrThrow(), hasLength(505));
    });

    test('should save, list and cleanup executions without removing non-terminal rows', () async {
      final oldFinished = AgentActionExecution(
        id: 'old-finished',
        actionId: 'action-1',
        actionType: AgentActionType.commandLine,
        status: AgentActionExecutionStatus.succeeded,
        requestedAt: DateTime.utc(2026, 5, 10),
        source: AgentActionRequestSource.scheduler,
        triggerId: 'trigger-1',
        triggerType: AgentActionTriggerType.daily,
        scheduledAt: DateTime.utc(2026, 5, 10),
        triggeredAt: DateTime.utc(2026, 5, 10, 0, 1),
        finishedAt: DateTime.utc(2026, 5, 10, 1),
        exitCode: 0,
        processExecutable: 'cmd.exe',
        processArgumentCount: 2,
        processCommandPreview: 'cmd.exe /C [REDACTED_COMMAND]',
        stdoutText: 'ok',
        stderrText: '',
        redactionApplied: true,
      );
      final oldRunning = AgentActionExecution(
        id: 'old-running',
        actionId: 'action-1',
        actionType: AgentActionType.commandLine,
        status: AgentActionExecutionStatus.running,
        requestedAt: DateTime.utc(2026, 5, 10),
        source: AgentActionRequestSource.scheduler,
        processStartedAt: DateTime.utc(2026, 5, 10),
        pid: 1234,
      );
      final oldQueued = AgentActionExecution(
        id: 'old-queued',
        actionId: 'action-1',
        actionType: AgentActionType.commandLine,
        status: AgentActionExecutionStatus.queued,
        requestedAt: DateTime.utc(2026, 5, 10),
        source: AgentActionRequestSource.scheduler,
        finishedAt: DateTime.utc(2026, 5, 10, 1),
      );
      final recentFinished = AgentActionExecution(
        id: 'recent-finished',
        actionId: 'action-1',
        actionType: AgentActionType.commandLine,
        status: AgentActionExecutionStatus.failed,
        requestedAt: DateTime.utc(2026, 5, 14),
        source: AgentActionRequestSource.localUi,
        finishedAt: DateTime.utc(2026, 5, 14, 1),
        failureCode: AgentActionFailureCode.runtimeError,
        failurePhase: 'process_runtime',
        failureMessage: 'Process failed.',
      );

      await repository.saveExecution(oldFinished);
      await repository.saveExecution(oldRunning);
      await repository.saveExecution(oldQueued);
      await repository.saveExecution(recentFinished);

      final beforeCleanup = await repository.listExecutions(actionId: 'action-1');
      final loadedOldFinished = beforeCleanup.getOrThrow().firstWhere(
        (execution) => execution.id == 'old-finished',
      );
      expect(loadedOldFinished.stdoutText, 'ok');
      expect(loadedOldFinished.triggerId, 'trigger-1');
      expect(loadedOldFinished.triggerType, AgentActionTriggerType.daily);
      expect(loadedOldFinished.scheduledAt?.toUtc(), DateTime.utc(2026, 5, 10));
      expect(loadedOldFinished.processExecutable, 'cmd.exe');
      expect(loadedOldFinished.processArgumentCount, 2);
      expect(loadedOldFinished.processCommandPreview, 'cmd.exe /C [REDACTED_COMMAND]');
      expect(loadedOldFinished.stdoutTruncated, isFalse);
      final loadedRecentFinished = beforeCleanup.getOrThrow().firstWhere(
        (execution) => execution.id == 'recent-finished',
      );
      expect(loadedRecentFinished.failurePhase, 'process_runtime');
      expect(beforeCleanup.getOrThrow().map((execution) => execution.id), [
        'recent-finished',
        'old-finished',
        'old-queued',
        'old-running',
      ]);

      final cleanupResult = await repository.cleanupExecutions(
        olderThan: DateTime.utc(2026, 5, 12),
      );

      expect(cleanupResult.getOrThrow(), 1);
      final afterCleanup = await repository.listExecutions(actionId: 'action-1');
      expect(afterCleanup.getOrThrow().map((execution) => execution.id), [
        'recent-finished',
        'old-queued',
        'old-running',
      ]);
    });

    test('should spill large stdout to chunks and hydrate on getExecution', () async {
      final largeStdout = 'x' * 20 * 1024;
      expect(AgentActionCapturedOutputChunker.shouldSpillToChunks(largeStdout), isTrue);

      final execution = AgentActionExecution(
        id: 'exec-chunks',
        actionId: 'action-1',
        actionType: AgentActionType.commandLine,
        status: AgentActionExecutionStatus.succeeded,
        requestedAt: DateTime.utc(2026, 5, 15),
        source: AgentActionRequestSource.localUi,
        finishedAt: DateTime.utc(2026, 5, 15, 1),
        stdoutText: largeStdout,
        stdoutTruncated: true,
      );

      await repository.saveExecution(execution);

      final listed = await repository.listExecutions(actionId: 'action-1');
      final listedRow = listed.getOrThrow().firstWhere((row) => row.id == 'exec-chunks');
      expect(listedRow.stdoutText, isNull);
      expect(listedRow.stdoutStoredInChunks, isTrue);
      expect(listedRow.stdoutTruncated, isTrue);

      final loaded = await repository.getExecution('exec-chunks');
      expect(loaded.getOrThrow().stdoutText, largeStdout);
      expect(loaded.getOrThrow().stdoutStoredInChunks, isTrue);
    });

    test('should slice spilled stdout without loading full stream on getExecution', () async {
      final largeStdout = 'y' * 20 * 1024;
      final execution = AgentActionExecution(
        id: 'exec-slice',
        actionId: 'action-1',
        actionType: AgentActionType.commandLine,
        status: AgentActionExecutionStatus.succeeded,
        requestedAt: DateTime.utc(2026, 5, 15),
        source: AgentActionRequestSource.localUi,
        finishedAt: DateTime.utc(2026, 5, 15, 1),
        stdoutText: largeStdout,
      );

      await repository.saveExecution(execution);

      final withoutHydrate = await repository.getExecution(
        'exec-slice',
        hydrateCapturedOutput: false,
      );
      expect(withoutHydrate.getOrThrow().stdoutText, isNull);
      expect(withoutHydrate.getOrThrow().stdoutStoredInChunks, isTrue);

      final slice = await repository.sliceCapturedOutput(
        executionId: 'exec-slice',
        stream: 'stdout',
        offsetUtf8: 0,
        maxBytes: 64,
      );
      final window = slice.getOrThrow();
      expect(window.text.length, 64);
      expect(window.totalBytes, largeStdout.length);
      expect(window.responseTruncated, isTrue);
      expect(window.nextOffset, 64);
    });

    test('preserves internal U+FEFF and byte offsets through SQLite storage and paged reads', () async {
      final size = AgentActionCapturedOutputConstants.chunkPayloadUtf8Bytes;
      final text = '${'x' * size}\uFEFF😀\u0000ç';
      final execution = AgentActionExecution(
        id: 'exec-boundary',
        actionId: 'action-1',
        actionType: AgentActionType.commandLine,
        status: AgentActionExecutionStatus.succeeded,
        requestedAt: DateTime.utc(2026),
        source: AgentActionRequestSource.localUi,
        finishedAt: DateTime.utc(2026, 1, 2),
        stdoutText: text,
      );
      (await repository.saveExecution(execution)).getOrThrow();
      final loaded = (await repository.getExecution(execution.id)).getOrThrow();
      expect(loaded.stdoutText!.substring(size), '\uFEFF😀\u0000ç');
      Future<CapturedOutputUtf8Window> page(int offset, int limit) async => (await repository.sliceCapturedOutput(
        executionId: execution.id,
        stream: 'stdout',
        offsetUtf8: offset,
        maxBytes: limit,
      )).getOrThrow();
      final first = await page(size - 1, 7);
      expect(first.text, 'x\uFEFF');
      expect(first.nextOffset, size + 3);
      expect(first.totalBytes, utf8.encode(text).length);
      final second = await page(first.nextOffset, 7);
      expect(second.text, '😀\u0000ç');
      expect(second.nextOffset, first.totalBytes);
      expect(second.responseTruncated, isFalse);
      expect(await page(size + 5, 7), second);
    });

    test('should align slice offsets that land inside a UTF-8 character', () async {
      final largeStdout = '${'é'}${'z' * 20 * 1024}';
      final execution = AgentActionExecution(
        id: 'exec-utf8-slice',
        actionId: 'action-1',
        actionType: AgentActionType.commandLine,
        status: AgentActionExecutionStatus.succeeded,
        requestedAt: DateTime.utc(2026, 5, 15),
        source: AgentActionRequestSource.localUi,
        finishedAt: DateTime.utc(2026, 5, 15, 1),
        stdoutText: largeStdout,
      );

      await repository.saveExecution(execution);

      final slice = await repository.sliceCapturedOutput(
        executionId: 'exec-utf8-slice',
        stream: 'stdout',
        offsetUtf8: 1,
        maxBytes: 32,
      );
      final window = slice.getOrThrow();
      expect(window.effectiveStart, 0);
      expect(window.text.startsWith('é'), isTrue);
      expect(window.responseTruncated, isTrue);
    });

    test('should preserve createdAt when updating an action definition', () async {
      final createdAt = DateTime.utc(2026, 1, 2, 3);
      await repository.saveDefinition(
        AgentActionDefinition(
          id: 'action-created-at',
          name: 'Original',
          config: const CommandLineActionConfig(command: 'dir'),
          createdAt: createdAt,
          updatedAt: createdAt,
        ),
      );

      await repository.saveDefinition(
        const AgentActionDefinition(
          id: 'action-created-at',
          name: 'Renamed',
          config: CommandLineActionConfig(command: 'dir /w'),
        ),
      );

      final loaded = (await repository.getDefinition('action-created-at')).getOrThrow();
      expect(loaded.name, 'Renamed');
      expect(loaded.createdAt!.toUtc(), createdAt.toUtc());
      expect(loaded.updatedAt!.toUtc().isAfter(loaded.createdAt!.toUtc()), isTrue);
    });

    group('saveExecution hydration', () {
      test('should return text from memory without re-reading chunks on first save', () async {
        final largeStdout = 'a' * 20 * 1024;
        expect(AgentActionCapturedOutputChunker.shouldSpillToChunks(largeStdout), isTrue);
        final execution = AgentActionExecution(
          id: 'exec-fast-hydrate',
          actionId: 'action-1',
          actionType: AgentActionType.commandLine,
          status: AgentActionExecutionStatus.succeeded,
          requestedAt: DateTime.utc(2026, 5, 15),
          source: AgentActionRequestSource.localUi,
          finishedAt: DateTime.utc(2026, 5, 15, 1),
          stdoutText: largeStdout,
        );

        final saved = await repository.saveExecution(execution);

        // saveExecution must return the canonical captured output even though
        // the row itself was persisted with stdoutText=null + flag=true.
        expect(saved.isSuccess(), isTrue);
        final returned = saved.getOrThrow();
        expect(returned.stdoutStoredInChunks, isTrue);
        expect(returned.stdoutText, largeStdout);
      });

      test(
        'should fall back to loading from chunks on status-only update (no text in memory)',
        () async {
          final largeStdout = 'b' * 20 * 1024;
          await repository.saveExecution(
            AgentActionExecution(
              id: 'exec-status-only',
              actionId: 'action-1',
              actionType: AgentActionType.commandLine,
              status: AgentActionExecutionStatus.running,
              requestedAt: DateTime.utc(2026, 5, 15),
              source: AgentActionRequestSource.localUi,
              stdoutText: largeStdout,
            ),
          );

          // Status-only follow-up: caller does not supply stdout/stderr text,
          // but the row's flags still report chunks are persisted.
          final statusUpdate = AgentActionExecution(
            id: 'exec-status-only',
            actionId: 'action-1',
            actionType: AgentActionType.commandLine,
            status: AgentActionExecutionStatus.succeeded,
            requestedAt: DateTime.utc(2026, 5, 15),
            source: AgentActionRequestSource.localUi,
            finishedAt: DateTime.utc(2026, 5, 15, 1),
            stdoutStoredInChunks: true,
          );

          final updated = await repository.saveExecution(statusUpdate);

          expect(updated.isSuccess(), isTrue);
          final returned = updated.getOrThrow();
          expect(returned.status, AgentActionExecutionStatus.succeeded);
          expect(returned.stdoutText, largeStdout);
          expect(returned.stdoutStoredInChunks, isTrue);
        },
      );
    });

    test('should clear captured output on old terminal executions without deleting rows', () async {
      final oldFinished = AgentActionExecution(
        id: 'old-finished',
        actionId: 'action-1',
        actionType: AgentActionType.commandLine,
        status: AgentActionExecutionStatus.succeeded,
        requestedAt: DateTime.utc(2026, 5, 10),
        source: AgentActionRequestSource.scheduler,
        finishedAt: DateTime.utc(2026, 5, 10, 1),
        stdoutText: 'ok',
        stderrText: 'warn',
        stdoutTruncated: true,
      );
      final oldRunning = AgentActionExecution(
        id: 'old-running',
        actionId: 'action-1',
        actionType: AgentActionType.commandLine,
        status: AgentActionExecutionStatus.running,
        requestedAt: DateTime.utc(2026, 5, 10),
        source: AgentActionRequestSource.scheduler,
        stdoutText: 'in progress',
      );
      final recentFinished = AgentActionExecution(
        id: 'recent-finished',
        actionId: 'action-1',
        actionType: AgentActionType.commandLine,
        status: AgentActionExecutionStatus.failed,
        requestedAt: DateTime.utc(2026, 5, 14),
        source: AgentActionRequestSource.localUi,
        finishedAt: DateTime.utc(2026, 5, 14, 1),
        stdoutText: 'recent',
      );

      await repository.saveExecution(oldFinished);
      await repository.saveExecution(oldRunning);
      await repository.saveExecution(recentFinished);

      final clearResult = await repository.clearCapturedOutputOlderThan(
        olderThan: DateTime.utc(2026, 5, 12),
      );

      expect(clearResult.getOrThrow(), 1);
      final afterClear = await repository.listExecutions(actionId: 'action-1');
      expect(afterClear.getOrThrow().map((execution) => execution.id), [
        'recent-finished',
        'old-finished',
        'old-running',
      ]);
      final cleared = afterClear.getOrThrow().firstWhere(
        (execution) => execution.id == 'old-finished',
      );
      expect(cleared.stdoutText, isNull);
      expect(cleared.stderrText, isNull);
      expect(cleared.stdoutTruncated, isFalse);
      expect(cleared.stderrTruncated, isFalse);
      expect(cleared.stdoutStoredInChunks, isFalse);
      expect(cleared.stderrStoredInChunks, isFalse);
      expect(
        afterClear.getOrThrow().firstWhere((execution) => execution.id == 'recent-finished').stdoutText,
        'recent',
      );
      expect(
        afterClear.getOrThrow().firstWhere((execution) => execution.id == 'old-running').stdoutText,
        'in progress',
      );
    });

    test('should filter executions by status for bootstrap reconciliation', () async {
      final queued = AgentActionExecution(
        id: 'queued',
        actionId: 'action-1',
        actionType: AgentActionType.commandLine,
        status: AgentActionExecutionStatus.queued,
        requestedAt: DateTime.utc(2026, 5, 15, 9),
        source: AgentActionRequestSource.scheduler,
      );
      final running = AgentActionExecution(
        id: 'running',
        actionId: 'action-1',
        actionType: AgentActionType.commandLine,
        status: AgentActionExecutionStatus.running,
        requestedAt: DateTime.utc(2026, 5, 15, 9, 1),
        source: AgentActionRequestSource.scheduler,
        processStartedAt: DateTime.utc(2026, 5, 15, 9, 1),
        pid: 1234,
      );
      final succeeded = AgentActionExecution(
        id: 'succeeded',
        actionId: 'action-1',
        actionType: AgentActionType.commandLine,
        status: AgentActionExecutionStatus.succeeded,
        requestedAt: DateTime.utc(2026, 5, 15, 9, 2),
        source: AgentActionRequestSource.scheduler,
        finishedAt: DateTime.utc(2026, 5, 15, 9, 3),
      );

      await repository.saveExecution(queued);
      await repository.saveExecution(running);
      await repository.saveExecution(succeeded);

      final result = await repository.listExecutions(
        statuses: {
          AgentActionExecutionStatus.queued,
          AgentActionExecutionStatus.running,
        },
      );

      expect(result.getOrThrow().map((execution) => execution.id), [
        'running',
        'queued',
      ]);
    });

    test('should filter executions by idempotency key', () async {
      final first = AgentActionExecution(
        id: 'first',
        actionId: 'action-1',
        actionType: AgentActionType.commandLine,
        status: AgentActionExecutionStatus.succeeded,
        requestedAt: DateTime.utc(2026, 5, 15, 9),
        source: AgentActionRequestSource.localUi,
        idempotencyKey: 'same-key',
        finishedAt: DateTime.utc(2026, 5, 15, 9, 1),
      );
      final second = AgentActionExecution(
        id: 'second',
        actionId: 'action-2',
        actionType: AgentActionType.commandLine,
        status: AgentActionExecutionStatus.succeeded,
        requestedAt: DateTime.utc(2026, 5, 15, 9, 2),
        source: AgentActionRequestSource.localUi,
        idempotencyKey: 'same-key',
        finishedAt: DateTime.utc(2026, 5, 15, 9, 3),
      );
      final unrelated = AgentActionExecution(
        id: 'unrelated',
        actionId: 'action-1',
        actionType: AgentActionType.commandLine,
        status: AgentActionExecutionStatus.succeeded,
        requestedAt: DateTime.utc(2026, 5, 15, 9, 4),
        source: AgentActionRequestSource.localUi,
        idempotencyKey: 'other-key',
        finishedAt: DateTime.utc(2026, 5, 15, 9, 5),
      );

      await repository.saveExecution(first);
      await repository.saveExecution(second);
      await repository.saveExecution(unrelated);

      final result = await repository.listExecutions(
        actionId: 'action-1',
        idempotencyKey: 'same-key',
        limit: 1,
      );

      expect(result.getOrThrow().map((execution) => execution.id), ['first']);
    });

    test('should filter executions by requested date window', () async {
      final oldExecution = AgentActionExecution(
        id: 'old',
        actionId: 'action-1',
        actionType: AgentActionType.commandLine,
        status: AgentActionExecutionStatus.succeeded,
        requestedAt: DateTime.utc(2026, 5, 10, 9),
        source: AgentActionRequestSource.localUi,
        finishedAt: DateTime.utc(2026, 5, 10, 9, 1),
      );
      final recentExecution = AgentActionExecution(
        id: 'recent',
        actionId: 'action-1',
        actionType: AgentActionType.commandLine,
        status: AgentActionExecutionStatus.succeeded,
        requestedAt: DateTime.utc(2026, 5, 15, 9),
        source: AgentActionRequestSource.localUi,
        finishedAt: DateTime.utc(2026, 5, 15, 9, 1),
      );

      await repository.saveExecution(oldExecution);
      await repository.saveExecution(recentExecution);

      final result = await repository.listExecutions(
        actionId: 'action-1',
        requestedAfter: DateTime.utc(2026, 5, 12),
      );

      expect(result.getOrThrow().map((execution) => execution.id), ['recent']);
    });

    test('should delete triggers when deleting action definition', () async {
      await repository.saveDefinition(
        const AgentActionDefinition(
          id: 'action-del',
          name: 'To delete',
          state: AgentActionState.active,
          config: CommandLineActionConfig(command: 'dir'),
        ),
      );
      await repository.saveTrigger(
        const AgentActionTrigger(
          id: 'trigger-del',
          actionId: 'action-del',
          type: AgentActionTriggerType.daily,
          schedule: AgentActionTriggerSchedule(timeOfDayMinutes: 8 * 60),
        ),
      );

      final deleteResult = await repository.deleteDefinition('action-del');
      final triggersAfter = await repository.listTriggers(actionId: 'action-del');
      final definitionAfter = await repository.getDefinition('action-del');

      expect(deleteResult.isSuccess(), isTrue);
      expect(triggersAfter.getOrThrow(), isEmpty);
      expect(definitionAfter.isError(), isTrue);
    });

    test('should return not found when deleting missing action definition', () async {
      final deleteResult = await repository.deleteDefinition('missing-action');

      expect(deleteResult.isError(), isTrue);
      expect(deleteResult.exceptionOrNull(), isA<ActionNotFoundFailure>());
    });

    test('should round-trip lifecycle onAppExit policy', () async {
      const definition = AgentActionDefinition(
        id: 'action-lifecycle',
        name: 'Lifecycle',
        state: AgentActionState.active,
        config: CommandLineActionConfig(command: 'dir'),
        policies: AgentActionDefinitionPolicies(
          lifecycle: AgentActionLifecyclePolicy(
            onAppExit: AgentActionOnAppExitBehavior.leaveRunning,
            waitBeforeKillOnAppExit: Duration(seconds: 10),
          ),
        ),
      );

      await repository.saveDefinition(definition);
      final loaded = await repository.getDefinition('action-lifecycle');

      expect(loaded.getOrThrow().policies.lifecycle.onAppExit, AgentActionOnAppExitBehavior.leaveRunning);
      expect(loaded.getOrThrow().policies.lifecycle.waitBeforeKillOnAppExit, const Duration(seconds: 10));
    });

    test('should round-trip remote policy approval fields', () async {
      final approvedAt = DateTime.utc(2026, 5, 19, 12);
      final definition = AgentActionDefinition(
        id: 'action-remote',
        name: 'Remote',
        state: AgentActionState.active,
        config: const CommandLineActionConfig(command: 'dir'),
        policies: AgentActionDefinitionPolicies(
          remote: AgentActionRemotePolicy(
            isEnabled: true,
            allowAdHoc: true,
            approvedBy: 'local-ui',
            approvedAt: approvedAt,
          ),
        ),
      );

      await repository.saveDefinition(definition);
      final loaded = await repository.getDefinition('action-remote');

      final remote = loaded.getOrThrow().policies.remote;
      expect(remote.isEnabled, isTrue);
      expect(remote.allowAdHoc, isTrue);
      expect(remote.approvedBy, 'local-ui');
      expect(remote.approvedAt, approvedAt);
      expect(remote.canRunSavedAction, isTrue);
    });

    test('should round-trip environment allowedProfiles policy', () async {
      const definition = AgentActionDefinition(
        id: 'action-environment',
        name: 'Environment',
        state: AgentActionState.active,
        config: CommandLineActionConfig(command: 'dir'),
        policies: AgentActionDefinitionPolicies(
          environment: AgentActionEnvironmentPolicy(
            allowedProfiles: {'prod', 'homolog'},
          ),
          exitCode: AgentActionExitCodePolicy(acceptedExitCodes: {0, 1}),
        ),
      );

      await repository.saveDefinition(definition);
      final loaded = await repository.getDefinition('action-environment');

      expect(loaded.getOrThrow().policies.environment.allowedProfiles, {'prod', 'homolog'});
      expect(loaded.getOrThrow().policies.exitCode.acceptedExitCodes, {0, 1});
    });

    test('should load successExitCodes alias when acceptedExitCodes is absent in JSON', () async {
      const mapper = AgentActionDriftMapper();
      final definition = mapper.definitionFromData(
        AgentActionDefinitionData(
          id: 'action-exit-alias',
          name: 'Exit alias',
          type: AgentActionType.commandLine.name,
          state: AgentActionState.active.name,
          configJson: '{"command":"dir"}',
          policiesJson: '{"exitCode":{"successExitCodes":[0,2]}}',
          definitionVersion: 1,
          definitionSnapshotHash: 'hash',
          createdAt: DateTime.utc(2026),
          updatedAt: DateTime.utc(2026),
        ),
      );

      expect(definition.policies.exitCode.acceptedExitCodes, {0, 2});
    });

    test('should round-trip encoding policy in policies JSON', () {
      const mapper = AgentActionDriftMapper();
      const original = AgentActionDefinition(
        id: 'action-encoding',
        name: 'Encoding policy',
        state: AgentActionState.active,
        config: CommandLineActionConfig(command: 'dir'),
        policies: AgentActionDefinitionPolicies(
          encoding: AgentActionEncodingPolicy(
            stdout: AgentActionOutputEncodingMode.utf8,
            stderr: AgentActionOutputEncodingMode.utf8,
          ),
        ),
      );

      final roundTripped = mapper.definitionFromData(
        mapper.definitionToData(original, now: DateTime.utc(2026, 5, 18)),
      );

      expect(roundTripped.policies.encoding.stdout, AgentActionOutputEncodingMode.utf8);
      expect(roundTripped.policies.encoding.stderr, AgentActionOutputEncodingMode.utf8);
    });
  });
}

/// Creates a minimal command-line action definition. Useful for tests that
/// need a parent row to satisfy FK constraints from triggers or chunk-store
/// rows but do not assert on definition content.
AgentActionDefinition _buildMinimalDefinition(
  String id, {
  DateTime? now,
}) {
  final timestamp = now ?? DateTime.utc(2026);
  return AgentActionDefinition(
    id: id,
    name: 'Test action $id',
    description: 'Auto-generated test action',
    state: AgentActionState.active,
    config: const CommandLineActionConfig(command: 'echo test'),
    definitionSnapshotHash: 'test-hash-$id'.padRight(20, '0'),
    createdAt: timestamp,
    updatedAt: timestamp,
  );
}
