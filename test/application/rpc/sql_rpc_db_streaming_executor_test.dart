import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_dotenv/flutter_dotenv.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:plug_agente/application/rpc/sql_db_streaming_auto_policy.dart';
import 'package:plug_agente/application/rpc/sql_rpc_db_streaming_executor.dart';
import 'package:plug_agente/application/rpc/sql_rpc_handler_support.dart';
import 'package:plug_agente/application/rpc/sql_rpc_stream_terminal_emitter.dart';
import 'package:plug_agente/application/rpc/sql_streaming_coordinator.dart';
import 'package:plug_agente/application/services/active_config_resolver.dart';
import 'package:plug_agente/application/services/config_service.dart';
import 'package:plug_agente/application/validation/config_validator.dart';
import 'package:plug_agente/core/config/feature_flags.dart';
import 'package:plug_agente/core/settings/app_settings_store.dart';
import 'package:plug_agente/core/utils/prepared_sql.dart';
import 'package:plug_agente/domain/entities/cancellation_token.dart';
import 'package:plug_agente/domain/entities/config.dart';
import 'package:plug_agente/domain/entities/query_request.dart';
import 'package:plug_agente/domain/protocol/protocol.dart';
import 'package:plug_agente/domain/query/prepared_query_execution.dart';
import 'package:plug_agente/domain/repositories/i_agent_config_repository.dart';
import 'package:plug_agente/domain/repositories/i_rpc_dispatch_metrics_collector.dart';
import 'package:plug_agente/domain/repositories/i_rpc_stream_emitter.dart';
import 'package:plug_agente/domain/repositories/i_streaming_database_gateway.dart';
import 'package:plug_agente/domain/streaming/i_streaming_named_parameter_preparer.dart';
import 'package:plug_agente/domain/streaming/streaming_cancel_reason.dart';
import 'package:plug_agente/domain/streaming/streaming_wire_chunk.dart';
import 'package:result_dart/result_dart.dart';
import 'package:uuid/uuid.dart';

class MockAgentConfigRepository extends Mock implements IAgentConfigRepository {}

class MockFeatureFlags extends Mock implements FeatureFlags {}

class _PassthroughStreamingNamedParameterPreparer implements IStreamingNamedParameterPreparer {
  @override
  Result<OdbcPreparedQueryExecution> prepare({
    required String sql,
    Map<String, dynamic>? parameters,
  }) {
    return Success(
      OdbcPreparedQueryExecution(sql: sql, parameters: parameters),
    );
  }
}

class _CapturingStreamingGateway implements IStreamingDatabaseGateway {
  String? lastConnectionString;
  StreamingWireChunk? wireChunk;
  bool? requestedWireOnly;
  int cancels = 0;
  List<StreamingWireChunk> batches = [];

  @override
  bool get hasActiveStream => false;

  @override
  Future<Result<void>> cancelActiveStream({
    String? executionId,
    StreamingCancelReason reason = StreamingCancelReason.user,
  }) async {
    cancels++;
    return const Success(unit);
  }

  @override
  Future<Result<void>> executeQueryStream(
    String query,
    String connectionString,
    Future<void> Function(List<Map<String, dynamic>> chunk) onChunk, {
    int fetchSize = 100,
    int chunkSizeBytes = 65536,
    String? executionId,
    Duration? queryTimeout,
    CancellationToken? cancellationToken,
    StreamingCancelReason? Function()? cancellationReasonProvider,
    Future<void> Function(StreamingWireChunk chunk)? onWireChunk,
    void Function()? onSetupComplete,
    Map<String, dynamic>? parameters,
    bool columnarWireOnly = false,
  }) async {
    lastConnectionString = connectionString;
    requestedWireOnly = columnarWireOnly;
    if (wireChunk case final chunk?) {
      if (onWireChunk == null) {
        await onChunk(chunk.rows);
      } else {
        await onWireChunk(chunk);
      }
      return const Success(unit);
    }
    await onChunk(const <Map<String, dynamic>>[
      <String, dynamic>{'id': 1},
    ]);
    return const Success(unit);
  }

  @override
  Future<Result<void>> executeMultiResultQueryStream(
    String query,
    String connectionString,
    Future<void> Function(StreamingWireChunk chunk) onWireChunk, {
    String? executionId,
    Duration? queryTimeout,
    CancellationToken? cancellationToken,
    StreamingCancelReason? Function()? cancellationReasonProvider,
    void Function()? onSetupComplete,
  }) async {
    lastConnectionString = connectionString;
    for (final batch in batches) {
      await onWireChunk(batch);
    }
    return const Success(unit);
  }
}

class _StreamMetrics extends Mock implements IRpcDispatchMetricsCollector {}

class _AcceptingStreamEmitter implements IRpcStreamEmitter {
  StreamCompletion completion = StreamCompletion.sent;
  bool throwOnComplete = false;
  final chunks = <RpcStreamChunk>[];
  int? totalRows;
  bool accept = true;
  StreamTerminalStatus? status;

  @override
  Future<bool> emitChunk(RpcStreamChunk chunk) async {
    if (!accept) return false;
    chunks.add(chunk);
    return true;
  }

  @override
  Future<StreamCompletion> emitComplete(RpcStreamComplete complete) async {
    status = complete.terminalStatus;
    totalRows = complete.totalRows;
    if (throwOnComplete) throw StateError('synthetic delivery failure');
    return completion;
  }
}

SqlRpcMethodHandlerSupport _support() {
  return SqlRpcMethodHandlerSupport(
    invalidParams: (_, detail, {rpcReason, extraFields = const {}}) => throw UnimplementedError(),
    methodNotFound: (_) => throw UnimplementedError(),
    executionNotFound: (_) => throw UnimplementedError(),
    consumeIdempotentCacheIfAny: (_, key, fingerprint) async => null,
    storeIdempotentSuccessIfApplicable:
        ({
          required request,
          required idempotencyKey,
          required idempotencyFingerprint,
          required response,
        }) async {},
    runIdempotentExecution:
        ({
          required request,
          required idempotencyKey,
          required idempotencyFingerprint,
          required execute,
          idempotentCachePrefetched = false,
        }) => execute(),
    buildMissingClientTokenFailure: () => throw UnimplementedError(),
    authorizeWithBudget:
        ({
          required token,
          required sql,
          required requestDatabase,
          required requestId,
          required method,
          required deadline,
          preparedSql,
        }) async => const Success(unit),
    effectiveStageTimeout: ({required deadline, required stageBudget}) =>
        deadline != null && deadline.isBefore(DateTime.now()) ? Duration.zero : stageBudget,
  );
}

void main() {
  late MockAgentConfigRepository repository;
  late ActiveConfigResolver resolver;
  late MockFeatureFlags featureFlags;
  late _CapturingStreamingGateway gateway;
  late SqlRpcDbStreamingExecutor executor;

  final now = DateTime.utc(2026, 6, 15);
  final fullConfig = Config(
    id: 'cfg-1',
    agentId: 'agent-1',
    driverName: 'SQL Server',
    odbcDriverName: 'ODBC Driver 17 for SQL Server',
    connectionString: 'DRIVER={ODBC Driver 17 for SQL Server};SERVER=localhost;DATABASE=demo;UID=sa',
    username: 'sa',
    password: 'db-secret',
    databaseName: 'demo',
    host: 'localhost',
    port: 1433,
    createdAt: now,
    updatedAt: now,
  );

  setUp(() {
    repository = MockAgentConfigRepository();
    resolver = ActiveConfigResolver(repository, InMemoryAppSettingsStore());
    featureFlags = MockFeatureFlags();
    gateway = _CapturingStreamingGateway();

    when(() => featureFlags.enableSocketStreamingFromDb).thenReturn(true);
    when(() => featureFlags.enableSocketStreamingChunks).thenReturn(true);
    when(() => featureFlags.enableSocketTimeoutByStage).thenReturn(false);
    when(() => repository.getCurrentConfig()).thenAnswer((_) async => Success(fullConfig));
    when(() => repository.getById('cfg-1')).thenAnswer((_) async => Success(fullConfig));

    executor = SqlRpcDbStreamingExecutor(
      featureFlags: featureFlags,
      support: _support(),
      sqlStreamingCoordinator: SqlStreamingCoordinator(gateway: gateway),
      autoPolicy: SqlDbStreamingAutoPolicy(),
      terminalEmitter: const SqlRpcStreamTerminalEmitter(),
      uuid: const Uuid(),
      sqlExecuteTotalBudget: const Duration(seconds: 30),
      streamingNamedParameterPreparer: _PassthroughStreamingNamedParameterPreparer(),
      activeConfigResolver: resolver,
      connectionStringSource: ConfigService(ConfigValidator()),
      streamingGateway: gateway,
    );
  });

  Future<RpcResponse> send(
    _AcceptingStreamEmitter emitter, {
    bool multi = false,
    bool expired = false,
    bool explicit = false,
    int maxRows = 5000,
    int? maxBytes,
  }) async {
    const sql = 'SELECT id FROM users';
    final attempt = await executor.tryStreamingFromDb(
      RpcRequest(
        jsonrpc: '2.0',
        method: 'sql.execute',
        id: 'r',
        params: {
          'sql': sql,
          if (explicit) 'options': {'max_rows': maxRows},
        },
      ),
      QueryRequest(id: 'q', agentId: 'agent-1', query: sql, timestamp: now, expectMultipleResults: multi),
      sql,
      emitter,
      limits: TransportLimits(streamingChunkSize: 2, maxDecodedPayloadBytes: maxBytes),
      deadline: expired ? DateTime.utc(2000) : null,
      timeoutMs: 0,
      negotiatedExtensions: {'streamingResults': true},
      preferDbStreaming: true,
      effectiveMaxRows: maxRows,
    );
    return attempt.response!;
  }

  for (final multi in [false, true]) {
    test('expired budget never enters ODBC (multi $multi)', () async {
      final r = await send(_AcceptingStreamEmitter(), multi: multi, expired: true);
      expect(gateway.lastConnectionString, isNull);
      expect(r.error?.code, RpcErrorCode.queryTimeout);
    });
  }
  for (final throws in [false, true]) {
    test('failed direct completion returns a non-retryable error (throws=$throws)', () async {
      final emitter = _AcceptingStreamEmitter()
        ..completion = StreamCompletion.failed
        ..throwOnComplete = throws;
      final response = await send(emitter);
      expect(response.error?.code, RpcErrorCode.internalError);
      final data = response.error!.data as Map<String, dynamic>;
      expect(data['retryable'], isFalse);
      expect(data['subreason'], 'QUERY_RESPONSE_UNAVAILABLE');
      expect(emitter.chunks, hasLength(1));
      expect(emitter.totalRows, 1);
    });
  }

  test('failed abort records a terminal failure instead of a sent event', () async {
    final metrics = _StreamMetrics();
    final emitter = _AcceptingStreamEmitter()..completion = StreamCompletion.failed;
    await SqlRpcStreamTerminalEmitter(dispatchMetrics: metrics).emitTerminalComplete(
      streamEmitter: emitter,
      streamId: 's',
      requestId: 'r',
      totalRows: 2,
      status: StreamTerminalStatus.aborted,
    );
    verify(metrics.recordStreamTerminalCompleteFailed).called(1);
    verifyNever(metrics.recordStreamTerminalCompleteEmitted);
    expect(emitter.status, StreamTerminalStatus.aborted);
  });

  test('rejected chunk aborts without counting undelivered rows', () async {
    gateway.batches = [
      const StreamingWireChunk(
        rows: [
          {'id': 1},
        ],
        resultSetIndex: 0,
      ),
    ];
    final emitter = _AcceptingStreamEmitter()..accept = false;
    final r = await send(emitter);
    expect(r.error?.code, RpcErrorCode.resultTooLarge);
    expect(gateway.cancels, 1);
    expect(emitter.status, StreamTerminalStatus.aborted);
    expect(emitter.totalRows, 0);
  });

  test('multi byte budget matches the entire UTF-8 envelope at the exact boundary', () {
    final budget = SqlMultiResultBudget(100000);
    final rows = <Map<String, dynamic>>[];
    final sets = <Map<String, dynamic>>[
      {'rows': rows, 'index': 0},
      {'rows': const <Map<String, dynamic>>[], 'index': 1},
    ];
    final reply = <String, dynamic>{
      'id': 'r',
      'jsonrpc': '2.0',
      'result': {
        'rows': rows,
        'column_metadata': [
          {'name': 'ação'},
        ],
        'result_sets': sets,
        'items': [
          sets.first,
          {'type': 'row_count', 'affected_rows': 7},
          sets.last,
        ],
      },
    };
    for (final batch in <List<Map<String, dynamic>>>[
      [],
      [
        {'id': 1, 'text': 'ç💡漢字' * 300},
      ],
      [],
      [
        {'v': 'AAH/', 'd': DateTime.utc(2026).toIso8601String()},
        {'id': null},
      ],
    ]) {
      expect(budget.append(rows, batch), isTrue);
      final bytes = utf8.encode(jsonEncode(reply)).length;
      expect(budget.fits(reply, bytes - 1), isFalse);
      expect(budget.fits(reply, bytes), isTrue);
      expect(budget.fits(reply, bytes + 1), isTrue);
      expect(identical(sets.first['rows'], rows), isTrue);
    }
    expect(rows, hasLength(3));
    expect(
      SqlMultiResultBudget(2).append(rows, [
        {'id': 2},
      ]),
      isFalse,
    );
    expect(rows, hasLength(3));
  });

  test('multi preserves typed cells, result boundaries, continuation and ordered counts', () async {
    gateway.batches = [
      StreamingWireChunk(
        resultSetIndex: 0,
        rows: [
          {'v': DateTime.utc(2026)},
          {
            'v': Uint8List.fromList([0, 1, 255]),
          },
          {'v': null},
        ],
      ),
      const StreamingWireChunk(
        resultSetIndex: 0,
        rows: [
          {'v': 4},
        ],
      ),
      const StreamingWireChunk(rows: [], rowCountOnly: 7),
      const StreamingWireChunk(
        resultSetIndex: 1,
        rows: [
          {'v': 5},
        ],
      ),
    ];
    final emitter = _AcceptingStreamEmitter();
    final r = await send(emitter, multi: true, maxRows: 3);
    final result = r.result as Map<String, dynamic>;
    expect(emitter.chunks, isEmpty);
    expect(emitter.totalRows, isNull);
    expect(result.containsKey('stream_id'), isFalse);
    expect(result['truncated'], true);
    expect(result['rows'], [
      {'v': '2026-01-01T00:00:00.000Z'},
      {'v': 'AAH/'},
      {'v': null},
    ]);
    expect(result['affected_rows'], 7);
    expect(result['result_set_count'], 2);
    expect(result['item_count'], 3);
    final items = result['items'] as List<dynamic>;
    expect(items[1], {'index': 1, 'type': 'row_count', 'affected_rows': 7});
    expect((items[2] as Map)['rows'], [
      {'v': 5},
    ]);
  });
  for (final columnar in [false, true]) {
    for (final limit in [1, 2, 3]) {
      test('explicit max_rows $limit limits a three-row stream (columnar $columnar)', () async {
        dotenv.loadFromString(envString: 'ODBC_STREAM_COLUMNAR_WIRE=$columnar');
        addTearDown(dotenv.clean);
        gateway.wireChunk = StreamingWireChunk(
          rows: columnar
              ? const []
              : const [
                  {'id': 1},
                  {'id': null},
                  {'id': 3},
                ],
          columnar: columnar
              ? const {
                  'row_count': 3,
                  'columns': [
                    {
                      'name': 'id',
                      'type': 'int32',
                      'values': [1, null, 3],
                    },
                  ],
                }
              : null,
        );
        final emitter = _AcceptingStreamEmitter();
        final response = await send(emitter, explicit: true, maxRows: limit);
        expect(emitter.totalRows, limit);
        final result = response.result as Map<String, dynamic>;
        expect(result['truncated'], limit < 3 ? true : null);
        expect(
          emitter.chunks.expand(
            (chunk) => columnar
                ? ((chunk.columnar!['columns'] as List<Map<String, dynamic>>).first['values'] as List<dynamic>)
                : chunk.rows.map((row) => row['id']),
          ),
          [1, null, 3].take(limit),
        );
        expect(gateway.cancels, 0);
      });
    }
  }

  test('oversized columnar batches respect negotiated size and keep null positions', () async {
    dotenv.loadFromString(envString: 'ODBC_STREAM_COLUMNAR_WIRE=true');
    addTearDown(dotenv.clean);
    gateway.wireChunk = const StreamingWireChunk(
      rows: [],
      columnar: {
        'row_count': 3,
        'columns': [
          {
            'name': 'id',
            'type': 'int32',
            'values': [1, null, 3],
          },
        ],
      },
    );
    final emitter = _AcceptingStreamEmitter();
    await send(emitter);
    expect(emitter.chunks.map((c) => c.columnar!['row_count']), [2, 1]);
    expect(
      emitter.chunks
          .map((c) => (c.columnar!['columns'] as List<dynamic>).first as Map<String, dynamic>)
          .map((c) => c['values']),
      [
        [1, null],
        [3],
      ],
    );
    expect(emitter.totalRows, 3);
  });

  test('splits oversized row batches without reordering or duplicating rows', () async {
    final rows = List.generate(5, (i) => <String, dynamic>{'id': i});
    gateway.wireChunk = StreamingWireChunk(rows: rows);
    final emitter = _AcceptingStreamEmitter();
    final response = await send(emitter);
    expect(response.isSuccess, isTrue);
    expect(emitter.chunks.map((chunk) => chunk.chunkIndex), [0, 1, 2]);
    expect(emitter.chunks.map((chunk) => chunk.rows.length), [2, 2, 1]);
    expect(emitter.chunks.expand((chunk) => chunk.rows), rows);
    expect(emitter.totalRows, 5);
  });

  test('multi stops at 65 update counts even without result sets', () async {
    gateway.batches = List.filled(65, const StreamingWireChunk(rows: [], rowCountOnly: 1));
    final result = await send(_AcceptingStreamEmitter(), multi: true);
    expect(result.error?.code, RpcErrorCode.resultTooLarge);
    expect(gateway.cancels, 1);
  });

  test('multi rejects a skipped cursor index before delivering any rows', () async {
    gateway.batches = [const StreamingWireChunk(resultSetIndex: 1, rows: [])];
    final result = await send(_AcceptingStreamEmitter(), multi: true);
    expect(result.error?.code, RpcErrorCode.resultTooLarge);
    expect(gateway.cancels, 1);
  });

  test('aggregate row budget applies across separate cursors', () async {
    dotenv.loadFromString(envString: 'SQL_EXECUTE_MATERIALIZED_MAX_ROWS=3');
    addTearDown(dotenv.clean);
    gateway.batches = [
      for (var i = 0; i < 2; i++)
        StreamingWireChunk(
          resultSetIndex: i,
          rows: const [
            {'id': 1},
            {'id': 2},
          ],
        ),
    ];
    final result = await send(_AcceptingStreamEmitter(), multi: true, maxRows: 2);
    expect(result.error?.code, RpcErrorCode.resultTooLarge);
    expect(gateway.cancels, 1);
  });

  test('multi cancels early on metadata overflow even with zero rows', () async {
    gateway.batches = [
      StreamingWireChunk(
        resultSetIndex: 0,
        rows: const [],
        columnMetadata: [
          {'name': 'ç' * 800},
        ],
      ),
    ];
    final emitter = _AcceptingStreamEmitter();
    final result = await send(emitter, multi: true, maxBytes: 1024);
    expect(result.error?.code, RpcErrorCode.resultTooLarge);
    expect(gateway.cancels, 1);
    expect(emitter.chunks, isEmpty);
  });

  test('multi counts repeated rows in the final JSON before returning success', () async {
    gateway.batches = [
      StreamingWireChunk(
        resultSetIndex: 0,
        rows: [
          {'a': 'ç' * 210},
        ],
      ),
    ];
    final emitter = _AcceptingStreamEmitter();
    final result = await send(emitter, multi: true, maxBytes: 1024);
    expect(result.error?.code, RpcErrorCode.resultTooLarge);
    expect(gateway.cancels, 0);
    expect(emitter.chunks, isEmpty);
  });

  test('multi rejects a 33rd result set before returning partial results', () async {
    gateway.batches = List.generate(33, (i) => StreamingWireChunk(resultSetIndex: i, rows: []));
    final r = await send(_AcceptingStreamEmitter(), multi: true);
    expect(r.error?.code, RpcErrorCode.resultTooLarge);
    expect(gateway.cancels, 1);
  });
  test('empty multi returns no stream, preserving the empty set', () async {
    gateway.batches = [const StreamingWireChunk(resultSetIndex: 0, rows: [])];
    final r = await send(_AcceptingStreamEmitter(), multi: true);
    expect(r.result, isNot(contains('stream_id')));
    expect(r.result, containsPair('result_set_count', 1));
  });
  test('large multi does not lose the last block under queue pressure', () async {
    gateway.batches = List.generate(
      1013,
      (i) => StreamingWireChunk(
        resultSetIndex: 0,
        rows: [
          {'id': i},
        ],
      ),
    );
    final emitter = _AcceptingStreamEmitter()..accept = false;
    final r = await send(emitter, multi: true);
    expect(r.result, containsPair('row_count', 1013));
    expect(emitter.chunks, isEmpty);
  });
  group('SqlRpcDbStreamingExecutor config resolution', () {
    test('uses full config with secure password and hub database override', () async {
      const request = RpcRequest(
        jsonrpc: '2.0',
        method: 'sql.execute',
        id: 'req-1',
        params: <String, dynamic>{
          'sql': 'SELECT * FROM users',
          'database': 'hub_target_db',
        },
      );
      final queryRequest = QueryRequest(
        id: 'q-1',
        agentId: 'agent-1',
        query: 'SELECT * FROM users',
        timestamp: now,
      );

      final tryResult = await executor.tryStreamingFromDb(
        request,
        queryRequest,
        'SELECT * FROM users',
        _AcceptingStreamEmitter(),
        limits: const TransportLimits(streamingRowThreshold: 10),
        deadline: DateTime.now().add(const Duration(seconds: 30)),
        timeoutMs: 0,
        negotiatedExtensions: const <String, dynamic>{'streamingResults': true},
        preferDbStreaming: true,
        effectiveMaxRows: 10_000,
        database: 'hub_target_db',
      );

      expect(tryResult.succeeded, isTrue);
      expect(tryResult.response, isNotNull);
      expect(tryResult.response!.isSuccess, isTrue);
      expect(gateway.lastConnectionString, isNotNull);
      expect(gateway.lastConnectionString, contains('PWD=db-secret'));
      expect(gateway.lastConnectionString, contains('DATABASE=hub_target_db'));
      expect(gateway.lastConnectionString, isNot(contains('DATABASE=demo')));
      verify(() => repository.getCurrentConfig()).called(1);
      verifyNever(() => repository.getCurrentConfigMetadata());
      verifyNever(() => repository.getByIdMetadata(any()));
    });

    for (final mode in ['configured', 'negotiated', 'columnar', 'empty']) {
      test('counts delivered rows under columnar wire-only mode ($mode)', () async {
        final wireOverride = mode == 'negotiated' ? '' : 'ODBC_STREAM_WIRE_ONLY=true';
        dotenv.loadFromString(envString: 'ODBC_STREAM_COLUMNAR_WIRE=true\n$wireOverride');
        addTearDown(dotenv.clean);
        if (mode == 'columnar' || mode == 'empty') {
          gateway.wireChunk = StreamingWireChunk(
            rows: const [],
            columnar: {
              'row_count': mode == 'empty' ? 0 : 2,
              'columns': [
                {
                  'name': 'id',
                  'type': 'int32',
                  'values': mode == 'empty' ? <int>[] : [1, null],
                },
              ],
            },
          );
        }
        const sql = 'SELECT id FROM users';
        final emitter = _AcceptingStreamEmitter();
        final attempt = await executor.tryStreamingFromDb(
          const RpcRequest(jsonrpc: '2.0', method: 'sql.execute', id: 'r', params: {'sql': sql}),
          QueryRequest(id: 'q', agentId: 'agent-1', query: sql, timestamp: now),
          sql,
          emitter,
          limits: const TransportLimits(streamingRowThreshold: 10),
          deadline: DateTime.now().add(const Duration(seconds: 30)),
          timeoutMs: 0,
          negotiatedExtensions: {'streamingResults': true, 'columnarWireOnly': mode == 'negotiated'},
          preferDbStreaming: true,
          effectiveMaxRows: 10000,
        );
        expect(gateway.requestedWireOnly, isTrue);
        final result = attempt.response!.result as Map;
        if (mode == 'empty') {
          expect(result, isNot(contains('stream_id')));
          expect(emitter.chunks, isEmpty);
          expect(emitter.totalRows, isNull);
          return;
        }
        expect(emitter.chunks, hasLength(1));
        final chunk = emitter.chunks.single;
        expect(result['stream_id'], chunk.streamId);
        expect(emitter.totalRows, mode == 'columnar' ? 2 : 1);
        expect(result['affected_rows'], emitter.totalRows);
        if (mode == 'columnar') {
          expect(chunk.rows, isEmpty);
          expect(chunk.columnar, gateway.wireChunk!.columnar);
        } else {
          expect(chunk.rows, [
            {'id': 1},
          ]);
          expect(chunk.columnar, isNull);
        }
      });
    }

    test('uses PreparedSql without changing streaming success', () async {
      const sql = '/* docs */ SELECT * FROM users';
      const request = RpcRequest(
        jsonrpc: '2.0',
        method: 'sql.execute',
        id: 'req-prepared',
        params: <String, dynamic>{'sql': sql},
      );
      final queryRequest = QueryRequest(
        id: 'q-prepared',
        agentId: 'agent-1',
        query: sql,
        timestamp: now,
      );

      final tryResult = await executor.tryStreamingFromDb(
        request,
        queryRequest,
        sql,
        _AcceptingStreamEmitter(),
        limits: const TransportLimits(streamingRowThreshold: 10),
        deadline: DateTime.now().add(const Duration(seconds: 30)),
        timeoutMs: 0,
        negotiatedExtensions: const <String, dynamic>{'streamingResults': true},
        preferDbStreaming: true,
        effectiveMaxRows: 10_000,
        preparedSql: PreparedSql.parse(sql),
      );

      expect(tryResult.succeeded, isTrue);
      expect(tryResult.response, isNotNull);
      expect(tryResult.response!.isSuccess, isTrue);
    });
  });
}
