import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:drift/drift.dart';
import 'package:plug_agente/core/constants/agent_action_rpc_constants.dart';
import 'package:plug_agente/core/constants/agent_action_runtime_state_constants.dart';
import 'package:plug_agente/domain/actions/actions.dart';
import 'package:plug_agente/domain/actions/agent_action_captured_output_chunker.dart';
import 'package:plug_agente/domain/errors/failures.dart' as domain;
import 'package:plug_agente/domain/repositories/i_agent_action_history_page.dart';
import 'package:plug_agente/domain/repositories/i_agent_action_repository.dart';
import 'package:plug_agente/domain/services/i_update_maintenance_gate.dart';
import 'package:plug_agente/infrastructure/repositories/agent_action_captured_output_chunk_store.dart';
import 'package:plug_agente/infrastructure/repositories/agent_action_drift_mapper.dart';
import 'package:plug_agente/infrastructure/repositories/agent_config_drift_database.dart';
import 'package:result_dart/result_dart.dart';

class AgentActionRepository implements IAgentActionRepository, IAgentActionHistoryPage {
  AgentActionRepository(
    this._database, {
    IUpdateMaintenanceGate? maintenanceGate,
    AgentActionDriftMapper mapper = const AgentActionDriftMapper(),
  }) : _maintenanceGate = maintenanceGate,
       _mapper = mapper,
       _capturedOutputChunks = AgentActionCapturedOutputChunkStore(_database);

  final AppDatabase _database;
  final IUpdateMaintenanceGate? _maintenanceGate;

  Future<Result<T>> _withAdmission<T extends Object>(Future<Result<T>> Function() action) =>
      _maintenanceGate?.run(action) ?? action();
  final AgentActionDriftMapper _mapper;
  final AgentActionCapturedOutputChunkStore _capturedOutputChunks;

  @override
  Future<Result<AgentActionDefinition>> saveDefinition(
    AgentActionDefinition definition,
  ) async {
    return _withAdmission(() async {
      try {
        final now = DateTime.now();
        final existing = await (_database.select(
          _database.agentActionDefinitionTable,
        )..where((table) => table.id.equals(definition.id))).getSingleOrNull();
        final timestamped = definition.copyWith(
          createdAt: existing?.createdAt ?? definition.createdAt ?? now,
          updatedAt: now,
        );
        final row = _mapper.definitionToData(timestamped, now: now);
        await _database.into(_database.agentActionDefinitionTable).insertOnConflictUpdate(row);
        return Success(_mapper.definitionFromData(row));
      } on Exception catch (error) {
        return Failure(
          _databaseFailure(
            'Failed to save action definition',
            cause: error,
            context: {
              'operation': 'saveActionDefinition',
              'action_id': definition.id,
            },
          ),
        );
      }
    });
  }

  @override
  Future<Result<AgentActionDefinition>> getDefinition(String id) async {
    return _withAdmission(() async {
      try {
        final row = await (_database.select(
          _database.agentActionDefinitionTable,
        )..where((table) => table.id.equals(id))).getSingleOrNull();
        if (row == null) {
          return Failure(
            ActionNotFoundFailure.withContext(
              message: 'Action definition was not found.',
              context: {
                'operation': 'getActionDefinition',
                'action_id': id,
                'reason': AgentActionRpcConstants.agentActionExecutionNotFoundContextReason,
                'user_message': 'Action definition not found. Refresh the list and try again.',
              },
            ),
          );
        }

        return Success(_mapper.definitionFromData(row));
      } on Exception catch (error) {
        return Failure(
          _databaseFailure(
            'Failed to load action definition',
            cause: error,
            context: {
              'operation': 'getActionDefinition',
              'action_id': id,
            },
          ),
        );
      }
    });
  }

  @override
  Future<Result<List<AgentActionDefinition>>> listDefinitions() async {
    return _withAdmission(() async {
      try {
        final rows =
            await (_database.select(_database.agentActionDefinitionTable)..orderBy([
                  (table) => OrderingTerm.asc(table.name),
                  (table) => OrderingTerm.asc(table.id),
                ]))
                .get();
        return Success(
          rows.map(_mapper.definitionFromData).toList(growable: false),
        );
      } on Exception catch (error) {
        return Failure(
          _databaseFailure(
            'Failed to list action definitions',
            cause: error,
            context: const {'operation': 'listActionDefinitions'},
          ),
        );
      }
    });
  }

  @override
  Future<Result<void>> deleteDefinition(String id) async {
    return _withAdmission(() async {
      // By design, deleting a definition preserves its execution history and
      // captured output chunks. These rows use action_id as a soft reference
      // (no FK in the Drift schema) so they remain accessible for audit/history
      // purposes even after the definition is removed. Periodic purge jobs
      // (AgentActionExecutionPeriodicPurge, captured-output purge) handle cleanup.
      try {
        var definitionExisted = false;
        await _database.transaction(() async {
          final existing = await (_database.select(
            _database.agentActionDefinitionTable,
          )..where((table) => table.id.equals(id))).getSingleOrNull();
          if (existing == null) {
            return;
          }

          definitionExisted = true;
          await (_database.delete(
            _database.agentActionTriggerTable,
          )..where((table) => table.actionId.equals(id))).go();
          await (_database.delete(
            _database.agentActionDefinitionTable,
          )..where((table) => table.id.equals(id))).go();
        });

        if (!definitionExisted) {
          return Failure(
            ActionNotFoundFailure.withContext(
              message: 'Action definition was not found.',
              context: {
                'operation': 'deleteActionDefinition',
                'action_id': id,
                'reason': AgentActionRpcConstants.agentActionExecutionNotFoundContextReason,
                'user_message': 'Action definition not found. Refresh the list and try again.',
              },
            ),
          );
        }

        return const Success(unit);
      } on Exception catch (error) {
        return Failure(
          _databaseFailure(
            'Failed to delete action definition',
            cause: error,
            context: {
              'operation': 'deleteActionDefinition',
              'action_id': id,
            },
          ),
        );
      }
    });
  }

  @override
  Future<Result<AgentActionTrigger>> saveTrigger(
    AgentActionTrigger trigger,
  ) async {
    return _withAdmission(() async {
      try {
        final now = DateTime.now();
        final existing = await (_database.select(
          _database.agentActionTriggerTable,
        )..where((table) => table.id.equals(trigger.id))).getSingleOrNull();
        final timestamped = trigger.copyWith(
          createdAt: existing?.createdAt ?? trigger.createdAt ?? now,
          updatedAt: now,
        );
        final row = _mapper.triggerToData(timestamped, now: now);
        await _database.into(_database.agentActionTriggerTable).insertOnConflictUpdate(row);
        final stored = await (_database.select(
          _database.agentActionTriggerTable,
        )..where((table) => table.id.equals(trigger.id))).getSingle();
        return Success(_mapper.triggerFromData(stored));
      } on Exception catch (error) {
        return Failure(
          _databaseFailure(
            'Failed to save action trigger',
            cause: error,
            context: {
              'operation': 'saveActionTrigger',
              'trigger_id': trigger.id,
              'action_id': trigger.actionId,
            },
          ),
        );
      }
    });
  }

  @override
  Future<Result<bool>> updateTriggerRuntime(AgentActionTrigger expected, AgentActionTrigger updated) async {
    return _withAdmission(() async {
      try {
        return await _database.transaction(() async {
          final query = _database.select(_database.agentActionTriggerTable)
            ..where((table) => table.id.equals(expected.id));
          final current = await query.getSingleOrNull();
          if (current == null) return const Success(false);
          final snapshot = _mapper.triggerToData(_mapper.triggerFromData(current), now: current.updatedAt);
          if (snapshot != _mapper.triggerToData(expected, now: current.updatedAt)) {
            return const Success(false);
          }
          final row = _mapper.triggerToData(updated, now: current.updatedAt);
          await (_database.update(
            _database.agentActionTriggerTable,
          )..where((table) => table.id.equals(expected.id))).write(
            AgentActionTriggerTableCompanion(
              scheduleJson: Value(row.scheduleJson),
              lastRunAt: Value(row.lastRunAt),
              lastScheduledAt: Value(row.lastScheduledAt),
              nextRunAt: Value(row.nextRunAt),
            ),
          );
          return const Success(true);
        });
      } on Exception catch (error) {
        return Failure(
          _databaseFailure(
            'Failed to update trigger runtime',
            cause: error,
            context: {'operation': 'updateTriggerRuntime', 'trigger_id': expected.id},
          ),
        );
      }
    });
  }

  @override
  Future<Result<AgentActionTrigger>> getTrigger(String id) async {
    return _withAdmission(() async {
      try {
        final row = await (_database.select(
          _database.agentActionTriggerTable,
        )..where((table) => table.id.equals(id))).getSingleOrNull();
        if (row == null) {
          return Failure(
            ActionNotFoundFailure.withContext(
              message: 'Action trigger was not found.',
              context: {
                'operation': 'getActionTrigger',
                'trigger_id': id,
                'reason': AgentActionRpcConstants.agentActionExecutionNotFoundContextReason,
                'user_message': 'Trigger not found. Refresh the list and try again.',
              },
            ),
          );
        }

        return Success(_mapper.triggerFromData(row));
      } on Exception catch (error) {
        return Failure(
          _databaseFailure(
            'Failed to load action trigger',
            cause: error,
            context: {
              'operation': 'getActionTrigger',
              'trigger_id': id,
            },
          ),
        );
      }
    });
  }

  @override
  Future<Result<List<AgentActionTrigger>>> listTriggers({
    String? actionId,
    bool? isEnabled,
    Set<AgentActionTriggerType>? types,
  }) async {
    return _withAdmission(() async {
      try {
        final query = _database.select(_database.agentActionTriggerTable)
          ..orderBy([
            (table) => OrderingTerm.asc(table.actionId),
            (table) => OrderingTerm.asc(table.type),
            (table) => OrderingTerm.asc(table.id),
          ]);
        if (actionId != null) {
          query.where((table) => table.actionId.equals(actionId));
        }
        if (isEnabled != null) {
          query.where((table) => table.isEnabled.equals(isEnabled));
        }
        if (types != null && types.isNotEmpty) {
          query.where(
            (table) => table.type.isIn(
              types.map((type) => type.name).toList(growable: false),
            ),
          );
        }

        final rows = await query.get();
        return Success(
          rows.map(_mapper.triggerFromData).toList(growable: false),
        );
      } on Exception catch (error) {
        return Failure(
          _databaseFailure(
            'Failed to list action triggers',
            cause: error,
            context: {
              'operation': 'listActionTriggers',
              'action_id': ?actionId,
              'is_enabled': ?isEnabled,
              'types': ?(types != null && types.isNotEmpty
                  ? types.map((type) => type.name).toList(growable: false)
                  : null),
            },
          ),
        );
      }
    });
  }

  @override
  Future<Result<void>> deleteTrigger(String id) async {
    return _withAdmission(() async {
      try {
        final deleted = await (_database.delete(
          _database.agentActionTriggerTable,
        )..where((table) => table.id.equals(id))).go();
        if (deleted == 0) {
          return Failure(
            ActionNotFoundFailure.withContext(
              message: 'Action trigger was not found.',
              context: {
                'operation': 'deleteActionTrigger',
                'trigger_id': id,
                'reason': AgentActionRpcConstants.agentActionExecutionNotFoundContextReason,
                'user_message': 'Trigger not found. Refresh the list and try again.',
              },
            ),
          );
        }

        return const Success(unit);
      } on Exception catch (error) {
        return Failure(
          _databaseFailure(
            'Failed to delete action trigger',
            cause: error,
            context: {
              'operation': 'deleteActionTrigger',
              'trigger_id': id,
            },
          ),
        );
      }
    });
  }

  // This append-only extension survives execution retention. No credential,
  // command, arguments, output or raw key are retained in the guard table.
  String _keyDigest(String key) => sha256.convert(utf8.encode(key.trim())).toString();

  Future<bool> _alreadyConsumed(String key) async {
    final exists = await _database
        .customSelect(
          "SELECT 1 FROM sqlite_master WHERE type='table' AND name='action_guard_keys_v1'",
        )
        .getSingleOrNull();
    if (exists == null) return false;
    final row = await _database
        .customSelect(
          'SELECT 1 FROM action_guard_keys_v1 WHERE digest = ?',
          variables: [Variable.withString(_keyDigest(key))],
        )
        .getSingleOrNull();
    return row != null;
  }

  Future<void> _consumeGuardedKey(AgentActionExecution execution) async {
    final key = execution.idempotencyKey;
    if (execution.consumeGuardedKey) {
      if (execution.source != AgentActionRequestSource.remoteHub ||
          execution.status != AgentActionExecutionStatus.queued ||
          key == null ||
          key.trim().isEmpty) {
        throw const FormatException('Invalid guarded action admission');
      }
      // Create atomically on first use, including on upgraded installations.
      // Duplicate INSERT must abort this transaction before the queue sees it.
      await _database.customStatement(
        'CREATE TABLE IF NOT EXISTS action_guard_keys_v1 (digest TEXT NOT NULL PRIMARY KEY) WITHOUT ROWID',
      );
      await _database.customStatement('INSERT INTO action_guard_keys_v1 (digest) VALUES (?)', [_keyDigest(key)]);
    } else if (execution.status == AgentActionExecutionStatus.queued &&
        execution.source == AgentActionRequestSource.remoteHub &&
        key != null &&
        await _alreadyConsumed(key)) {
      throw const FormatException('Guarded action admission cannot be downgraded');
    }
  }

  @override
  Future<Result<AgentActionExecution>> saveExecution(
    AgentActionExecution execution,
  ) async {
    return _withAdmission(() async {
      try {
        // Wrap insert + chunk persistence in a transaction so a chunk-write
        // failure rolls back the execution row. The execution row must be
        // inserted first because the chunk table holds an FK to execution.id;
        // attempting to write chunks before the parent execution row violates
        // the FK constraint when PRAGMA foreign_keys=ON.
        late AgentActionExecution finalState;
        await _database.transaction(() async {
          await _consumeGuardedKey(execution);
          final preparedState = _prepareExecutionCapturedOutputState(execution);
          final row = _mapper.executionToData(preparedState);
          await _database.into(_database.agentActionExecutionTable).insertOnConflictUpdate(row);
          await _persistExecutionCapturedOutputChunks(execution);
          finalState = _mapper.executionFromData(row);
        });
        return Success(await _hydrateAfterSave(finalState, execution));
      } on Exception catch (error) {
        return Failure(
          _databaseFailure(
            'Failed to save action execution',
            cause: error,
            context: {
              'operation': 'saveActionExecution',
              'execution_id': execution.id,
              'action_id': execution.actionId,
            },
          ),
        );
      }
    });
  }

  /// Materialises the result of [saveExecution] without re-reading what was
  /// just persisted. The caller already holds the canonical captured output
  /// for any text that was spilled to chunks (the chunker round-trip is
  /// lossless for valid UTF-8), so reading it back from SQLite is wasted I/O
  /// on every action run that produces large stdout/stderr.
  ///
  /// Falls back to loading from chunks only when the caller passed a
  /// status-only update (text is null but the row's flags indicate chunks
  /// exist from a previous save).
  Future<AgentActionExecution> _hydrateAfterSave(
    AgentActionExecution finalState,
    AgentActionExecution original,
  ) async {
    var hydrated = finalState.copyWith(
      stdoutText: original.stdoutText,
      stderrText: original.stderrText,
    );
    final needsStdoutFromChunks = finalState.stdoutStoredInChunks && original.stdoutText == null;
    final needsStderrFromChunks = finalState.stderrStoredInChunks && original.stderrText == null;
    if (needsStdoutFromChunks) {
      final stdout = await _capturedOutputChunks.loadConcatenatedStream(
        executionId: original.id,
        stream: AgentActionCapturedOutputChunkStore.streamNameForStdout(),
      );
      hydrated = hydrated.copyWith(stdoutText: stdout);
    }
    if (needsStderrFromChunks) {
      final stderr = await _capturedOutputChunks.loadConcatenatedStream(
        executionId: original.id,
        stream: AgentActionCapturedOutputChunkStore.streamNameForStderr(),
      );
      hydrated = hydrated.copyWith(stderrText: stderr);
    }
    return hydrated;
  }

  @override
  Future<Result<AgentActionExecution>> getExecution(
    String id, {
    bool hydrateCapturedOutput = true,
  }) async {
    return _withAdmission(() async {
      try {
        final row = await (_database.select(
          _database.agentActionExecutionTable,
        )..where((table) => table.id.equals(id))).getSingleOrNull();
        if (row == null) {
          return Failure(
            ActionNotFoundFailure.withContext(
              message: 'Action execution was not found.',
              context: {
                'operation': 'getActionExecution',
                'execution_id': id,
                'reason': AgentActionRpcConstants.agentActionExecutionNotFoundContextReason,
                'user_message': 'Execution not found. Refresh the history and try again.',
              },
            ),
          );
        }

        return Success(
          await _hydrateExecutionCapturedOutput(
            _mapper.executionFromData(row),
            loadChunkedBodies: hydrateCapturedOutput,
          ),
        );
      } on Exception catch (error) {
        return Failure(
          _databaseFailure(
            'Failed to load action execution',
            cause: error,
            context: {
              'operation': 'getActionExecution',
              'execution_id': id,
            },
          ),
        );
      }
    });
  }

  @override
  Future<Result<List<AgentActionExecution>>> listExecutions({
    String? actionId,
    String? idempotencyKey,
    Set<AgentActionExecutionStatus>? statuses,
    DateTime? requestedAfter,
    int? limit,
    AgentActionHistoryCursor? after,
  }) async {
    return _withAdmission(() async {
      try {
        final query = _database.select(_database.agentActionExecutionTable)
          ..orderBy([
            (table) => OrderingTerm.desc(table.requestedAt),
            (table) => OrderingTerm.asc(table.id),
          ]);
        if (after != null) {
          query.where(
            (table) =>
                table.requestedAt.isSmallerThanValue(after.requestedAt) |
                (table.requestedAt.equals(after.requestedAt) & table.id.isBiggerThanValue(after.executionId)),
          );
        }
        if (actionId != null) {
          query.where((table) => table.actionId.equals(actionId));
        }
        if (idempotencyKey != null) {
          query.where((table) => table.idempotencyKey.equals(idempotencyKey));
        }
        if (statuses != null && statuses.isNotEmpty) {
          query.where(
            (table) => table.status.isIn(
              statuses.map((status) => status.name).toList(growable: false),
            ),
          );
        }
        if (requestedAfter != null) {
          query.where((table) => table.requestedAt.isBiggerOrEqualValue(requestedAfter));
        }
        final effectiveLimit = AgentActionRuntimeStateConstants.resolveListExecutionsLimit(limit);
        if (effectiveLimit != null) {
          query.limit(effectiveLimit);
        }

        final rows = await query.get();
        if (rows.isEmpty &&
            actionId != null &&
            idempotencyKey != null &&
            statuses == null &&
            requestedAfter == null &&
            after == null &&
            await _alreadyConsumed(idempotencyKey)) {
          return Failure(
            ActionValidationFailure.withContext(
              message: 'Action key has already been consumed. Its execution is unavailable.',
              context: const {'reason': 'ACTION_RECEIPT_UNAVAILABLE', 'retryable': false},
            ),
          );
        }
        return Success(
          rows.map(_mapper.executionFromData).toList(growable: false),
        );
      } on Exception catch (error) {
        return Failure(
          _databaseFailure(
            'Failed to list action executions',
            cause: error,
            context: {
              'operation': 'listActionExecutions',
              'action_id': ?actionId,
              'idempotency_key': ?idempotencyKey,
              'statuses': ?(statuses != null && statuses.isNotEmpty
                  ? statuses.map((status) => status.name).toList(growable: false)
                  : null),
              'requested_after': ?requestedAfter?.toIso8601String(),
            },
          ),
        );
      }
    });
  }

  @override
  Future<Result<List<AgentActionExecution>>> listExecutionPage({
    required int limit,
    AgentActionHistoryCursor? after,
    String? actionId,
    String? idempotencyKey,
    Set<AgentActionExecutionStatus>? statuses,
    DateTime? requestedAfter,
  }) async {
    if (limit < 1 || limit > 1000) {
      return Failure(ActionValidationFailure('History page size must be between 1 and 1000.'));
    }
    return listExecutions(
      limit: limit,
      after: after,
      actionId: actionId,
      idempotencyKey: idempotencyKey,
      statuses: statuses,
      requestedAfter: requestedAfter,
    );
  }

  @override
  Future<Result<int>> cleanupExecutions({
    required DateTime olderThan,
  }) async {
    return _withAdmission(() async {
      try {
        late final int deleted;
        await _database.transaction(() async {
          await _capturedOutputChunks.deleteForTerminalExecutionsOlderThan(olderThan);
          deleted =
              await (_database.delete(_database.agentActionExecutionTable)..where((table) {
                    final finishedBeforeRetention = table.finishedAt.isSmallerThanValue(olderThan);
                    final requestedBeforeRetention = table.requestedAt.isSmallerThanValue(olderThan);
                    final isTerminal = table.status.isIn(
                      AgentActionExecutionStatus.values
                          .where((status) => status.isTerminal)
                          .map((status) => status.name)
                          .toList(growable: false),
                    );
                    return isTerminal & (finishedBeforeRetention | requestedBeforeRetention);
                  }))
                  .go();
        });
        return Success(deleted);
      } on Exception catch (error) {
        return Failure(
          _databaseFailure(
            'Failed to cleanup action executions',
            cause: error,
            context: {
              'operation': 'cleanupActionExecutions',
              'older_than': olderThan.toIso8601String(),
            },
          ),
        );
      }
    });
  }

  @override
  Future<Result<int>> clearCapturedOutputOlderThan({
    required DateTime olderThan,
  }) async {
    return _withAdmission(() async {
      try {
        late final int updated;
        await _database.transaction(() async {
          await _capturedOutputChunks.deleteForTerminalExecutionsOlderThan(olderThan);
          final terminalStatusNames = AgentActionExecutionStatus.values
              .where((status) => status.isTerminal)
              .map((status) => status.name)
              .toList(growable: false);
          updated =
              await (_database.update(_database.agentActionExecutionTable)..where((table) {
                    final finishedBeforeRetention = table.finishedAt.isSmallerThanValue(olderThan);
                    final requestedBeforeRetention = table.requestedAt.isSmallerThanValue(olderThan);
                    final isTerminal = table.status.isIn(terminalStatusNames);
                    final hasCapturedOutput =
                        table.stdoutText.isNotNull() |
                        table.stderrText.isNotNull() |
                        table.stdoutStoredInChunks.equals(true) |
                        table.stderrStoredInChunks.equals(true);
                    return isTerminal & (finishedBeforeRetention | requestedBeforeRetention) & hasCapturedOutput;
                  }))
                  .write(
                    const AgentActionExecutionTableCompanion(
                      stdoutText: Value(null),
                      stderrText: Value(null),
                      stdoutTruncated: Value(false),
                      stderrTruncated: Value(false),
                      stdoutStoredInChunks: Value(false),
                      stderrStoredInChunks: Value(false),
                    ),
                  );
        });
        return Success(updated);
      } on Exception catch (error) {
        return Failure(
          _databaseFailure(
            'Failed to clear captured action execution output',
            cause: error,
            context: {
              'operation': 'clearCapturedOutputOlderThan',
              'older_than': olderThan.toIso8601String(),
            },
          ),
        );
      }
    });
  }

  /// Returns the execution with stdout/stderr blobs cleared and the
  /// `*StoredInChunks` flags raised when the captured output is large enough
  /// to spill into the chunk store. No chunk rows are written here — call
  /// [_persistExecutionCapturedOutputChunks] only after the parent execution
  /// row exists, since chunks hold an FK to the execution.
  AgentActionExecution _prepareExecutionCapturedOutputState(
    AgentActionExecution execution,
  ) {
    var persisted = execution;
    final stdout = execution.stdoutText;
    if (stdout != null && AgentActionCapturedOutputChunker.shouldSpillToChunks(stdout)) {
      persisted = persisted.copyWith(
        clearStdoutText: true,
        stdoutStoredInChunks: true,
      );
    }
    final stderr = execution.stderrText;
    if (stderr != null && AgentActionCapturedOutputChunker.shouldSpillToChunks(stderr)) {
      persisted = persisted.copyWith(
        clearStderrText: true,
        stderrStoredInChunks: true,
      );
    }
    return persisted;
  }

  /// Writes spilled stdout/stderr chunks. Caller must guarantee the parent
  /// execution row already exists and that this runs inside the same
  /// transaction as the execution insert.
  Future<void> _persistExecutionCapturedOutputChunks(
    AgentActionExecution execution,
  ) async {
    final stdout = execution.stdoutText;
    if (stdout != null && AgentActionCapturedOutputChunker.shouldSpillToChunks(stdout)) {
      await _capturedOutputChunks.replaceStream(
        executionId: execution.id,
        stream: AgentActionCapturedOutputChunkStore.streamNameForStdout(),
        text: stdout,
      );
    }
    final stderr = execution.stderrText;
    if (stderr != null && AgentActionCapturedOutputChunker.shouldSpillToChunks(stderr)) {
      await _capturedOutputChunks.replaceStream(
        executionId: execution.id,
        stream: AgentActionCapturedOutputChunkStore.streamNameForStderr(),
        text: stderr,
      );
    }
  }

  @override
  Future<Result<CapturedOutputUtf8Window>> sliceCapturedOutput({
    required String executionId,
    required String stream,
    required int offsetUtf8,
    required int maxBytes,
  }) async {
    return _withAdmission(() async {
      try {
        final window = await _capturedOutputChunks.sliceStreamWindow(
          executionId: executionId,
          stream: stream,
          offsetUtf8: offsetUtf8,
          maxBytes: maxBytes,
        );
        return Success(
          window ??
              (
                text: '',
                nextOffset: offsetUtf8,
                totalBytes: 0,
                responseTruncated: false,
                effectiveStart: offsetUtf8,
              ),
        );
      } on Exception catch (error) {
        return Failure(
          _databaseFailure(
            'Failed to slice captured action execution output',
            cause: error,
            context: {
              'operation': 'sliceCapturedOutput',
              'execution_id': executionId,
              'stream': stream,
            },
          ),
        );
      }
    });
  }

  Future<AgentActionExecution> _hydrateExecutionCapturedOutput(
    AgentActionExecution execution, {
    required bool loadChunkedBodies,
  }) async {
    if (!loadChunkedBodies) {
      return execution;
    }

    var hydrated = execution;
    if (execution.stdoutStoredInChunks) {
      final stdout = await _capturedOutputChunks.loadConcatenatedStream(
        executionId: execution.id,
        stream: AgentActionCapturedOutputChunkStore.streamNameForStdout(),
      );
      hydrated = hydrated.copyWith(stdoutText: stdout);
    }
    if (execution.stderrStoredInChunks) {
      final stderr = await _capturedOutputChunks.loadConcatenatedStream(
        executionId: execution.id,
        stream: AgentActionCapturedOutputChunkStore.streamNameForStderr(),
      );
      hydrated = hydrated.copyWith(stderrText: stderr);
    }
    return hydrated;
  }

  domain.DatabaseFailure _databaseFailure(
    String message, {
    Object? cause,
    Map<String, Object?> context = const {},
  }) {
    return domain.DatabaseFailure.withContext(
      message: message,
      cause: cause,
      context: context,
    );
  }
}
