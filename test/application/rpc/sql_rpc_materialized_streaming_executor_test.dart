import 'package:flutter_test/flutter_test.dart';
import 'package:plug_agente/application/rpc/sql_rpc_materialized_streaming_executor.dart';
import 'package:plug_agente/application/rpc/sql_rpc_stream_terminal_emitter.dart';
import 'package:plug_agente/domain/entities/expected_source.dart';
import 'package:plug_agente/domain/entities/query_request.dart';
import 'package:plug_agente/domain/entities/query_response.dart';
import 'package:plug_agente/domain/protocol/protocol.dart';
import 'package:plug_agente/domain/repositories/i_rpc_stream_emitter.dart';
import 'package:plug_agente/infrastructure/streaming/backpressure_stream_emitter.dart';

class _RecordingStreamEmitter implements IRpcStreamEmitter {
  final List<RpcStreamChunk> chunks = <RpcStreamChunk>[];

  @override
  Future<bool> emitChunk(RpcStreamChunk chunk) async {
    chunks.add(chunk);
    return true;
  }

  @override
  Future<StreamCompletion> emitComplete(RpcStreamComplete complete) async => StreamCompletion.sent;
}

void main() {
  group('SqlRpcMaterializedStreamingExecutor', () {
    late SqlRpcMaterializedStreamingExecutor executor;
    late _RecordingStreamEmitter streamEmitter;

    setUp(() {
      streamEmitter = _RecordingStreamEmitter();
      executor = const SqlRpcMaterializedStreamingExecutor(
        terminalEmitter: SqlRpcStreamTerminalEmitter(),
      );
    });

    for (final overflow in [false, true]) {
      test('should reject ${overflow ? "overflow" : "failed terminal"} and count only sent rows', () async {
        final terminals = <Map<String, dynamic>>[];
        final emitter = BackpressureStreamEmitter(
          initialSendCredit: 2,
          maxQueueSize: 1,
          onRegister: (_, _) => true,
          onUnregister: (_) {},
          emit: (event, data) async {
            if (event == 'rpc:chunk') return true;
            terminals.add(data);
            return overflow;
          },
        );
        final rows = List.generate(overflow ? 4 : 2, (i) => <String, dynamic>{'id': i});
        final response = await executor.streamMaterializedResult(
          request: const RpcRequest(jsonrpc: '2.0', method: 'sql.execute', id: 'r'),
          queryRequest: QueryRequest(
            id: 'q',
            agentId: 'a',
            query: 'SELECT id FROM fixture',
            timestamp: DateTime.utc(2026),
          ),
          normalized: QueryResponse(
            id: 'exec',
            requestId: 'r',
            agentId: 'a',
            data: rows,
            timestamp: DateTime.utc(2026),
          ),
          limitedRows: rows,
          effectiveMaxRows: 10,
          wasTruncated: false,
          limits: const TransportLimits(streamingChunkSize: 1),
          streamEmitter: emitter,
        );
        expect(response.isSuccess, isFalse);
        expect(response.error?.code, overflow ? RpcErrorCode.resultTooLarge : RpcErrorCode.internalError);
        if (!overflow) {
          final data = response.error!.data! as Map<String, dynamic>;
          expect(data['retryable'], isFalse);
          expect(data['subreason'], 'QUERY_RESPONSE_UNAVAILABLE');
        }
        expect(terminals.single['total_rows'], 2);
        expect(terminals.single['terminal_status'], overflow ? 'aborted' : null);
        expect(emitter.queuedChunks, 0);
      });
    }

    test('verified materialized streaming preserves explicit completeness and upstream truncation', () async {
      for (final truncated in [false, true]) {
        final query = QueryRequest(
          id: 'q',
          agentId: 'agent',
          query: 'SELECT id FROM fixture',
          timestamp: DateTime.utc(2026),
          expectedSource: ExpectedSource(dialect: 'mssql', identityHash: 'a' * 64),
        );
        final response = await executor.streamMaterializedResult(
          request: const RpcRequest(jsonrpc: '2.0', method: 'sql.execute', id: 'req'),
          queryRequest: query,
          normalized: QueryResponse(
            id: 'exec',
            requestId: 'req',
            agentId: 'agent',
            data: const [
              {'id': 1},
            ],
            timestamp: DateTime.utc(2026),
            wasTruncated: truncated,
          ),
          limitedRows: const [
            {'id': 1},
          ],
          effectiveMaxRows: 10,
          wasTruncated: false,
          limits: const TransportLimits(streamingChunkSize: 2),
          streamEmitter: streamEmitter,
        );
        expect((response.result as Map<String, dynamic>)['truncated'], truncated);
      }
    });

    test('should include column_metadata only on chunk 0', () async {
      const columnMetadata = <Map<String, dynamic>>[
        {'name': 'id', 'type': 'int'},
        {'name': 'name', 'type': 'string'},
      ];
      const request = RpcRequest(
        jsonrpc: '2.0',
        method: 'sql.execute',
        id: 'req-1',
        params: <String, dynamic>{'sql': 'SELECT * FROM users'},
      );
      final queryRequest = QueryRequest(
        id: 'q-1',
        agentId: 'agent-1',
        query: 'SELECT * FROM users',
        timestamp: DateTime.utc(2026, 6, 11),
      );
      final normalized = QueryResponse(
        id: 'exec-1',
        requestId: 'req-1',
        agentId: 'agent-1',
        data: const [],
        columnMetadata: columnMetadata,
        timestamp: DateTime.utc(2026, 6, 11, 0, 0, 1),
      );
      final limitedRows = List<Map<String, dynamic>>.generate(
        5,
        (index) => <String, dynamic>{'id': index, 'name': 'user$index'},
      );

      await executor.streamMaterializedResult(
        request: request,
        queryRequest: queryRequest,
        normalized: normalized,
        limitedRows: limitedRows,
        effectiveMaxRows: 100,
        wasTruncated: false,
        limits: const TransportLimits(streamingChunkSize: 2),
        streamEmitter: streamEmitter,
      );

      expect(streamEmitter.chunks, hasLength(3));
      expect(streamEmitter.chunks[0].chunkIndex, 0);
      expect(streamEmitter.chunks[0].columnMetadata, columnMetadata);
      expect(streamEmitter.chunks[1].chunkIndex, 1);
      expect(streamEmitter.chunks[1].columnMetadata, isNull);
      expect(streamEmitter.chunks[2].chunkIndex, 2);
      expect(streamEmitter.chunks[2].columnMetadata, isNull);
    });
  });
}
