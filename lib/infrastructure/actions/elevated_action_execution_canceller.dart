import 'dart:async';
import 'dart:convert';
import 'dart:developer' as developer;
import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:plug_agente/core/constants/agent_action_elevated_constants.dart';
import 'package:plug_agente/core/constants/agent_action_process_constants.dart';
import 'package:plug_agente/core/storage/global_storage_path_resolver.dart';
import 'package:plug_agente/domain/actions/actions.dart';
import 'package:plug_agente/domain/repositories/i_elevated_action_execution_canceller.dart';
import 'package:result_dart/result_dart.dart';

/// Signals cancellation to the elevated helper and removes pending request files.
class ElevatedActionExecutionCanceller implements IElevatedActionExecutionCanceller {
  ElevatedActionExecutionCanceller({
    required GlobalStorageContext storageContext,
    DateTime Function()? now,
    Duration? helperStartGrace,
  }) : _storageContext = storageContext,
       _now = now ?? DateTime.now,
       _helperStartGrace = helperStartGrace ?? AgentActionElevatedConstants.helperStartGrace;

  final GlobalStorageContext _storageContext;
  final DateTime Function() _now;
  final Duration _helperStartGrace;

  @override
  Future<Result<AgentActionCancellationResult>> cancel({
    required String executionId,
  }) async {
    final trimmedId = executionId.trim();
    if (trimmedId.isEmpty) {
      return Failure(
        ActionValidationFailure.withContext(
          message: 'Execution id is required to cancel an elevated action.',
          context: const {
            'field': 'executionId',
            'user_message': 'Informe a execucao que sera cancelada.',
          },
        ),
      );
    }

    final cancelWriteResult = await _writeCancelMarker(trimmedId);
    if (cancelWriteResult.isError()) {
      return Failure(cancelWriteResult.exceptionOrNull()!);
    }

    await _deleteIfExists(
      File(AgentActionElevatedConstants.requestFilePath(_storageContext.appDirectoryPath, trimmedId)),
    );
    await _deleteIfExists(
      File(AgentActionElevatedConstants.materializedFilePath(_storageContext.appDirectoryPath, trimmedId)),
    );

    final graceDeadline = _now().add(_helperStartGrace);
    var seenLiveHelper = false;
    while (true) {
      final status = await _tryReadStatus(trimmedId);
      if (status != null && status.isTerminal) {
        return Success(_cancellationFromStatus(trimmedId, status));
      }
      if (status != null) {
        seenLiveHelper = true;
      } else if (seenLiveHelper) {
        return Failure(_helperAlreadyFinishedFailure(trimmedId));
      } else if (!_now().isBefore(graceDeadline)) {
        return Success(
          AgentActionCancellationResult(
            executionId: trimmedId,
            status: AgentActionExecutionStatus.cancelled,
            killed: false,
            message: 'Elevated execution cancel requested.',
          ),
        );
      }
      await Future<void>.delayed(AgentActionElevatedConstants.statusPollInterval);
    }
  }

  @override
  Future<void> cancelAllPendingExecutions() async {
    final requestsDir = Directory(
      AgentActionElevatedConstants.requestsDirectoryPath(_storageContext.appDirectoryPath),
    );
    if (!requestsDir.existsSync()) {
      return;
    }

    await for (final entity in requestsDir.list()) {
      if (entity is! File) {
        continue;
      }
      final executionId = p.basenameWithoutExtension(entity.path);
      if (executionId.isEmpty) {
        continue;
      }
      await _writeCancelMarker(executionId);
      await _deleteIfExists(
        File(AgentActionElevatedConstants.requestFilePath(_storageContext.appDirectoryPath, executionId)),
      );
      await _deleteIfExists(
        File(AgentActionElevatedConstants.materializedFilePath(_storageContext.appDirectoryPath, executionId)),
      );
    }
  }

  ActionFailure _helperAlreadyFinishedFailure(String executionId) {
    return ActionNotFoundFailure.withContext(
      message: 'Elevated execution process is no longer running.',
      code: AgentActionFailureCode.processNotActive,
      context: {
        'execution_id': executionId,
        'reason': AgentActionProcessConstants.processNotActiveReason,
        'user_message': 'O helper elevado ja havia terminado esta execucao.',
      },
    );
  }

  AgentActionCancellationResult _cancellationFromStatus(String executionId, _ElevatedStatusSnapshot status) {
    return AgentActionCancellationResult(
      executionId: executionId,
      status: status.status,
      killed: status.status == AgentActionExecutionStatus.killed,
      pid: status.pid,
      message: status.failureMessage ?? 'Elevated execution cancel requested.',
    );
  }

  Future<_ElevatedStatusSnapshot?> _tryReadStatus(String executionId) async {
    try {
      final file = File(
        AgentActionElevatedConstants.statusFilePath(_storageContext.appDirectoryPath, executionId),
      );
      if (!file.existsSync()) {
        return null;
      }
      final decoded = jsonDecode(await file.readAsString());
      if (decoded is! Map) {
        return null;
      }
      final statusName = decoded['status'];
      if (statusName is! String) {
        return null;
      }
      AgentActionExecutionStatus? status;
      for (final value in AgentActionExecutionStatus.values) {
        if (value.name == statusName) {
          status = value;
          break;
        }
      }
      if (status == null) {
        return null;
      }
      final pid = decoded['pid'];
      return _ElevatedStatusSnapshot(
        status: status,
        pid: pid is int && pid > 0 ? pid : 0,
        failureMessage: decoded['failureMessage'] as String?,
      );
    } on Object {
      return null;
    }
  }

  Future<Result<void>> _writeCancelMarker(String executionId) async {
    final cancelPath = AgentActionElevatedConstants.cancelFilePath(
      _storageContext.appDirectoryPath,
      executionId,
    );
    // Echo the materialized nonce so the helper can reject forged cancel
    // markers written by other processes with directory write access.
    // A later cancel (shutdown apply-on-exit after cancelAll) must not
    // overwrite a nonce-bearing marker after materialized was deleted.
    final nonce = await _readMaterializedNonce(executionId) ?? await _readCancelNonce(executionId);
    final payload = <String, Object?>{
      'version': AgentActionElevatedConstants.cancelSchemaVersion,
      'executionId': executionId,
      'requestedAt': _now().toUtc().toIso8601String(),
      'nonce': ?nonce,
    };

    try {
      final directory = Directory(AgentActionElevatedConstants.cancelDirectoryPath(_storageContext.appDirectoryPath));
      await directory.create(recursive: true);
      final tempPath = '$cancelPath.tmp';
      await File(tempPath).writeAsString(jsonEncode(payload), flush: true);
      await File(tempPath).rename(cancelPath);
      return const Success(unit);
    } on IOException catch (error) {
      return Failure(
        ActionRuntimeFailure.withContext(
          message: 'Unable to write elevated cancel marker file.',
          cause: error,
          context: {
            'execution_id': executionId,
            'user_message': 'Nao foi possivel sinalizar o cancelamento para o executor elevado.',
          },
        ),
      );
    }
  }

  Future<void> _deleteIfExists(File file) async {
    try {
      if (file.existsSync()) {
        await file.delete();
      }
    } on Object catch (error, stackTrace) {
      developer.log(
        'Unable to delete elevated artifact during cancel',
        name: 'elevated_action_execution_canceller',
        error: error,
        stackTrace: stackTrace,
        level: 900,
      );
    }
  }

  Future<String?> _readCancelNonce(String executionId) async {
    try {
      final file = File(
        AgentActionElevatedConstants.cancelFilePath(_storageContext.appDirectoryPath, executionId),
      );
      if (!file.existsSync()) {
        return null;
      }
      return _nonceFromDecodedJson(jsonDecode(await file.readAsString()));
    } on Object catch (error, stackTrace) {
      developer.log(
        'Unable to read existing elevated cancel nonce',
        name: 'elevated_action_execution_canceller',
        error: error,
        stackTrace: stackTrace,
        level: 800,
      );
      return null;
    }
  }

  String? _nonceFromDecodedJson(Object? decoded) {
    if (decoded is! Map) {
      return null;
    }
    final nonce = decoded['nonce'];
    if (nonce is String && nonce.isNotEmpty) {
      return nonce;
    }
    return null;
  }

  /// Reads the nonce previously written into the materialized launch plan.
  /// Returns `null` when the file is absent, unreadable, or does not carry
  /// the field; helper falls back to legacy "execution-id only" behavior in
  /// that case.
  Future<String?> _readMaterializedNonce(String executionId) async {
    try {
      final file = File(
        AgentActionElevatedConstants.materializedFilePath(_storageContext.appDirectoryPath, executionId),
      );
      if (!file.existsSync()) {
        return null;
      }
      return _nonceFromDecodedJson(jsonDecode(await file.readAsString()));
    } on Object catch (error, stackTrace) {
      developer.log(
        'Unable to read elevated materialized nonce for cancel',
        name: 'elevated_action_execution_canceller',
        error: error,
        stackTrace: stackTrace,
        level: 800,
      );
      return null;
    }
  }
}

final class _ElevatedStatusSnapshot {
  const _ElevatedStatusSnapshot({
    required this.status,
    required this.pid,
    this.failureMessage,
  });

  final AgentActionExecutionStatus status;
  final int pid;
  final String? failureMessage;

  bool get isTerminal => status.isTerminal;
}
