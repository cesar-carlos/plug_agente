import 'dart:developer' as developer;

import 'package:plug_agente/domain/protocol/protocol.dart';
import 'package:plug_agente/domain/repositories/i_rpc_dispatch_metrics_collector.dart';
import 'package:plug_agente/domain/repositories/i_rpc_stream_emitter.dart';

class SqlRpcStreamTerminalEmitter {
  const SqlRpcStreamTerminalEmitter({
    IRpcDispatchMetricsCollector? dispatchMetrics,
  }) : _dispatchMetrics = dispatchMetrics;

  final IRpcDispatchMetricsCollector? _dispatchMetrics;

  Future<RpcResponse?> finish(IRpcStreamEmitter emitter, RpcStreamComplete complete) async {
    try {
      if (await emitter.emitComplete(complete) != StreamCompletion.failed) return null;
    } on Object catch (error, stackTrace) {
      developer.log('Failed to complete SQL stream', name: 'rpc.dispatcher', error: error, stackTrace: stackTrace);
    }
    _dispatchMetrics?.recordStreamTerminalCompleteFailed();
    return RpcResponse.error(
      id: complete.requestId,
      error: RpcError(
        code: RpcErrorCode.internalError,
        message: RpcErrorCode.getMessage(RpcErrorCode.internalError),
        data: RpcErrorCode.buildErrorData(
          code: RpcErrorCode.internalError,
          technicalMessage: 'SQL stream delivery failed after execution. Do not replay.',
          correlationId: complete.requestId.toString(),
          subreason: 'QUERY_RESPONSE_UNAVAILABLE',
          retryable: false,
        ),
      ),
    );
  }

  /// Emits `rpc:complete` with [status] so the hub can deterministically close
  /// a stream that ended without full success.
  ///
  /// Swallows emit errors and records a failure counter so the caller can
  /// return the RPC error response even when the terminal complete fails.
  Future<void> emitTerminalComplete({
    required IRpcStreamEmitter streamEmitter,
    required String streamId,
    required dynamic requestId,
    required int totalRows,
    required StreamTerminalStatus status,
  }) async {
    try {
      final outcome = await streamEmitter.emitComplete(
        RpcStreamComplete(
          streamId: streamId,
          requestId: requestId,
          totalRows: totalRows,
          terminalStatus: status,
        ),
      );
      if (outcome == StreamCompletion.sent) {
        _dispatchMetrics?.recordStreamTerminalCompleteEmitted();
      } else {
        _dispatchMetrics?.recordStreamTerminalCompleteFailed();
      }
    } on Object catch (error, stackTrace) {
      _dispatchMetrics?.recordStreamTerminalCompleteFailed();
      developer.log(
        'Failed to emit terminal rpc:complete '
        'stream_id=$streamId status=${status.name}',
        name: 'rpc.dispatcher',
        error: error,
        stackTrace: stackTrace,
      );
    }
  }
}
