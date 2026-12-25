import 'dart:async';

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:plug_agente/application/rpc/client_token_get_policy_rate_limiter.dart';
import 'package:plug_agente/application/rpc/rpc_method_dispatcher.dart';
import 'package:plug_agente/application/rpc/rpc_method_handler.dart';
import 'package:plug_agente/application/rpc/sql_operation_params_reader.dart';
import 'package:plug_agente/application/rpc/sql_operation_rpc_handler.dart';
import 'package:plug_agente/application/services/health_service.dart';
import 'package:plug_agente/application/services/sql_operation_executor.dart';
import 'package:plug_agente/application/services/update_maintenance_admission.dart';
import 'package:plug_agente/domain/entities/config.dart';
import 'package:plug_agente/domain/entities/sql_operation_journal_entry.dart';
import 'package:plug_agente/domain/entities/sql_operation_plan.dart';
import 'package:plug_agente/domain/errors/sql_operation_failure.dart';
import 'package:plug_agente/domain/protocol/protocol.dart';
import 'package:plug_agente/domain/protocol/sql_operation_capability.dart';
import 'package:plug_agente/domain/repositories/i_sql_operation_transaction.dart';
import 'package:plug_agente/infrastructure/metrics/metrics_collector.dart';
import 'package:plug_agente/infrastructure/stores/drift_sql_operation_journal.dart';
import 'package:plug_agente/infrastructure/stores/sql_operation_journal_database.dart';
import 'package:result_dart/result_dart.dart';
import 'package:uuid/uuid.dart';

import '../../helpers/rpc_method_dispatcher_test_support.dart';
import '../rpc/rpc_method_dispatcher_test.dart'
    show
        MockAuthorizeSqlOperation,
        MockDatabaseGateway,
        MockFeatureFlags,
        MockGetClientTokenPolicy,
        MockQueryNormalizerService;

Map<String, dynamic> envelope() => {
  'contractVersion': 1,
  'operationId': '00000000-0000-4000-8000-000000000001',
  'fingerprint': 'b' * 64,
  'sourcePhysicalId': 'c' * 64,
  'database': 'test_db',
  'timeoutMs': 10000,
  'maxAffectedRows': 2,
  'steps': <Map<String, dynamic>>[
    {
      'id': 'insert_parent',
      'effect': 'insert',
      'sql': 'INSERT INTO parent(name) VALUES (:name) RETURNING id',
      'params': {
        'name': {
          'kind': 'value',
          'scalar': {'type': 'string', 'value': "x'); DELETE FROM parent; --"},
        },
      },
      'outputs': {'id': 'integer'},
      'affectedRows': {'min': 1, 'max': 1},
    },
    {
      'id': 'insert_child',
      'effect': 'insert',
      'sql': 'INSERT INTO child(parent_id) VALUES (:parent_id) RETURNING id',
      'params': {
        'parent_id': {'kind': 'step_output', 'stepId': 'insert_parent', 'output': 'id'},
      },
      'outputs': <String, dynamic>{},
      'affectedRows': {'min': 1, 'max': 1},
    },
  ],
};

final fixtureConfig = Config(
  id: 'config',
  driverName: 'PostgreSQL',
  odbcDriverName: 'PostgreSQL',
  connectionString: '',
  username: '',
  databaseName: 'test_db',
  host: 'localhost',
  port: 1,
  createdAt: DateTime.utc(2026),
  updatedAt: DateTime.utc(2026),
);

class Authorizer implements ISqlOperationAuthorizer {
  int calls = 0;
  int? denyAt;
  String revision = 'revision';
  void Function()? onAuthorize;
  @override
  Future<Result<SqlOperationTarget>> authorize(
    SqlOperationReference ref,
    String token,
    String agent,
    List<SqlOperationStep> steps,
  ) async {
    calls++;
    onAuthorize?.call();
    if (calls == denyAt) return Failure(SqlOperationFailure(code: 'DENIED', message: 'revoked'));
    return Success(
      SqlOperationTarget(
        config: fixtureConfig,
        database: ref.database,
        scopeHash: 'a' * 64,
        authorizationHash: revision,
      ),
    );
  }
}

class OperationStopwatch extends Stopwatch {
  Duration time = Duration.zero;
  @override
  Duration get elapsed => time;
}

class Transactions implements ISqlOperationTransactionFactory, ISqlOperationTransaction {
  int opened = 0;
  int commits = 0;
  int rollbacks = 0;
  int closes = 0;
  final executed = <SqlOperationStep>[];
  final bindings = <Map<String, SqlScalar>>[];
  final results = <SqlOperationStepResult>[
    const SqlOperationStepResult(
      rows: [
        {'id': 42},
      ],
      directlyAffectedRows: 1,
    ),
    const SqlOperationStepResult(
      rows: [
        {'id': 43},
      ],
      directlyAffectedRows: 1,
    ),
  ];
  Future<void> Function()? afterStep;
  Future<void> Function()? onCommit;
  SqlOperationPlan? openedPlan;
  bool loseCommit = false;
  bool failRollback = false;
  Exception? executeFailure;
  Exception? openFailure;
  Result<void>? planValidation;
  @override
  Future<Result<ISqlOperationTransaction>> open(
    SqlOperationTarget target,
    Duration timeout, {
    SqlOperationPlan? plan,
  }) async {
    opened++;
    openedPlan = plan;
    if (openFailure != null) return Failure(openFailure!);
    return Success(this);
  }

  @override
  Result<void> validatePlan(SqlOperationPlan plan) => planValidation ?? const Success(unit);
  @override
  Future<Result<SqlOperationStepResult>> execute(
    SqlOperationStep step,
    Map<String, SqlScalar> parameters,
    Duration timeout,
  ) async {
    executed.add(step);
    bindings.add(parameters);
    await afterStep?.call();
    if (executeFailure != null) return Failure(executeFailure!);
    return Success(results[executed.length - 1]);
  }

  @override
  Future<Result<void>> commit(Duration timeout) async {
    commits++;
    await onCommit?.call();
    return loseCommit
        ? Failure(SqlOperationFailure(code: 'LOST', message: 'commit response lost'))
        : const Success(unit);
  }

  @override
  Future<Result<void>> rollback(Duration timeout) async {
    rollbacks++;
    return failRollback
        ? Failure(SqlOperationFailure(code: 'LOST', message: 'rollback response lost'))
        : const Success(unit);
  }

  @override
  Future<Result<void>> close() async {
    closes++;
    return const Success(unit);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late SqlOperationJournalDatabase database;
  late DriftSqlOperationJournal journal;
  late Authorizer authorizer;
  late Transactions transactions;
  late SqlOperationExecutor executor;
  late SqlOperationPlan plan;
  setUp(() {
    database = SqlOperationJournalDatabase(NativeDatabase.memory());
    addTearDown(database.close);
    journal = DriftSqlOperationJournal(database);
    authorizer = Authorizer();
    transactions = Transactions();
    executor = SqlOperationExecutor(journal: journal, authorizer: authorizer, transactions: transactions);
    plan = const SqlOperationParamsReader().plan(envelope());
  });
  Future<SqlOperationJournalEntry> run() async => (await executor.execute(plan, 'token', 'agent')).getOrThrow();

  test('durable intent precedes SQL; ordered scalar bindings preserve values and one transaction', () async {
    transactions.afterStep = () async {
      expect(
        (await journal.get(plan.operationId, 'a' * 64, plan.fingerprint)).getOrThrow().state,
        SqlOperationJournalState.executing,
      );
    };
    final result = await run();
    expect(result.state, SqlOperationJournalState.completed);
    expect(result.directlyAffectedRows, 2);
    expect(transactions.opened, 1);
    expect(transactions.commits, 1);
    expect(transactions.closes, 1);
    expect(transactions.bindings[1]['parent_id']!.value, '42');
    expect(transactions.bindings[0]['name']!.value, contains('DELETE'));
    expect(authorizer.calls, 4);
    expect((await run()).executionId, result.executionId);
    expect(transactions.executed.length, 2);
  });
  for (final code in [
    SqlOperationFailureCode.sourceIdentityMismatch,
    SqlOperationFailureCode.sourceStructureMismatch,
  ]) {
    test('durable open refusal preserves ${code.code} for get and duplicate without replay', () async {
      transactions.openFailure = SqlOperationFailure(code: code.code, message: 'PRIVATE_NATIVE_DIAGNOSTIC');
      final first = await run();
      expect(first.state, SqlOperationJournalState.cancelled);
      expect(first.failureCode, code);
      expect((await executor.get(plan, 'token', 'agent')).getOrThrow().failureCode, code);
      expect((await run()).failureCode, code);
      expect(transactions.opened, 1);
      expect(transactions.executed, isEmpty);
      expect(transactions.commits, 0);
    });
  }
  test('RPC exposes only the safe code, never diagnostic text', () async {
    transactions.openFailure = SqlOperationFailure(
      code: 'SOURCE_STRUCTURE_MISMATCH',
      message: 'PRIVATE_NATIVE_DIAGNOSTIC',
    );
    final handler = SqlOperationRpcHandler('sql.operation.execute', executor, enabled: () => true);
    final response = await handler.handle(
      RpcRequest(jsonrpc: '2.0', id: 'safe-reason', method: handler.method, params: envelope()),
      const RpcDispatchContext(
        agentId: 'agent',
        clientToken: 'token',
        streamEmitter: null,
        limits: TransportLimits(),
        negotiatedExtensions: {SqlOperationCapability.key: SqlOperationCapability.advertisement},
      ),
    );
    expect(response.error, isNull);
    expect((response.result as Map)['failureCode'], 'SOURCE_STRUCTURE_MISMATCH');
    expect(response.result.toString(), isNot(contains('PRIVATE_NATIVE_DIAGNOSTIC')));
  });
  test('unrecognized native code is reduced to a safe failure category', () async {
    transactions.openFailure = SqlOperationFailure(code: 'PRIVATE_DRIVER_SQL', message: 'PRIVATE_NATIVE_DIAGNOSTIC');
    expect((await run()).failureCode, SqlOperationFailureCode.failed);
  });
  test('concurrent duplicate calls dispatch once', () async {
    final completed = await Future.wait([run(), run()]);
    expect(completed.map((r) => r.executionId).toSet().length, 1);
    expect(transactions.opened, 1);
  });
  test('same supplied fingerprint with changed SQL is refused by local content hash', () async {
    await run();
    final changed = envelope();
    (changed['steps'] as List<Map<String, dynamic>>).first['sql'] =
        'INSERT INTO other_table(name) VALUES (:name) RETURNING id';
    final result = await executor.execute(const SqlOperationParamsReader().plan(changed), 'token', 'agent');
    expect(result.isError(), isTrue);
    expect(transactions.opened, 1);
  });
  for (final count in <int?>[null, -1, 2]) {
    test('unreliable or excessive row count $count causes confirmed rollback', () async {
      transactions.results[0] = SqlOperationStepResult(
        rows: const [
          {'id': 42},
        ],
        directlyAffectedRows: count,
      );
      final result = await run();
      expect(result.state, SqlOperationJournalState.rolledBack);
      expect(result.directlyAffectedRows, isNull);
      expect(transactions.commits, 0);
      expect(transactions.rollbacks, 1);
    });
  }
  test('failed read condition rolls back and suppresses subsequent writes', () async {
    final raw = envelope();
    (raw['steps'] as List<Map<String, dynamic>>).first['expectedRows'] = {'min': 0, 'max': 0};
    plan = const SqlOperationParamsReader().plan(raw);
    expect((await run()).state, SqlOperationJournalState.rolledBack);
    expect(transactions.executed.length, 1);
  });
  test('native capability refusal is checked before any business SQL', () async {
    transactions.planValidation = Failure(SqlOperationFailure(code: 'UNAVAILABLE', message: 'unsupported'));
    expect((await run()).state, SqlOperationJournalState.rolledBack);
    expect(transactions.executed, isEmpty);
  });
  test('initial denial has no journal claim or connection', () async {
    authorizer.denyAt = 1;
    expect((await executor.execute(plan, 'token', 'agent')).isError(), isTrue);
    expect(transactions.opened, 0);
    expect((await journal.get(plan.operationId, 'a' * 64, plan.fingerprint)).isError(), isTrue);
  });
  test('revocation immediately before commit causes rollback', () async {
    authorizer.denyAt = 4;
    expect((await run()).state, SqlOperationJournalState.rolledBack);
    expect(transactions.commits, 0);
  });
  for (final failRollback in [false, true]) {
    test('deadline before commit dispatch preserves rollback result ($failRollback)', () async {
      final watch = OperationStopwatch();
      executor = SqlOperationExecutor(
        journal: journal,
        authorizer: authorizer,
        transactions: transactions,
        stopwatchFactory: () => watch,
      );
      authorizer.onAuthorize = () {
        if (authorizer.calls == 4) watch.time = plan.timeout;
      };
      transactions.failRollback = failRollback;
      final receipt = await run();
      expect(
        receipt.state,
        failRollback ? SqlOperationJournalState.outcomeUnknown : SqlOperationJournalState.rolledBack,
      );
      expect(receipt.failureCode, SqlOperationFailureCode.timeout);
      expect(transactions.commits, 0);
      expect(transactions.rollbacks, 1);
      expect(transactions.closes, 1);
      watch.time = Duration.zero;
      await run();
      expect(transactions.opened, 1);
      expect(transactions.executed, hasLength(2));
    });
  }
  test('changed live source or policy during SQL prevents commit', () async {
    transactions.afterStep = () async {
      authorizer.revision = 'changed';
    };
    expect((await run()).state, SqlOperationJournalState.rolledBack);
    expect(transactions.executed.length, 1);
  });
  test('accepted cancellation rolls back between steps, never claims reversal early', () async {
    transactions.afterStep = () async {
      final receipt = (await executor.cancel(plan, 'token', 'agent')).getOrThrow();
      expect(receipt.state, SqlOperationJournalState.cancellationRequested);
    };
    expect((await run()).state, SqlOperationJournalState.rolledBack);
    expect(transactions.executed.length, 1);
  });
  test('cancellation after commit begins may still complete', () async {
    transactions.onCommit = () async {
      await executor.cancel(plan, 'token', 'agent');
    };
    expect((await run()).state, SqlOperationJournalState.completed);
  });
  test('lost commit response remains unknown and duplicate does not retry', () async {
    transactions.loseCommit = true;
    expect((await run()).state, SqlOperationJournalState.outcomeUnknown);
    expect((await run()).state, SqlOperationJournalState.outcomeUnknown);
    expect(transactions.commits, 1);
    expect(transactions.rollbacks, 0);
  });
  test('rollback failure remains unknown', () async {
    transactions.results[0] = const SqlOperationStepResult(rows: [], directlyAffectedRows: null);
    transactions.failRollback = true;
    expect((await run()).state, SqlOperationJournalState.outcomeUnknown);
  });
  test('native timeout never overlaps a rollback and cannot be reexecuted', () async {
    transactions.executeFailure = TimeoutException('native call in progress');
    final receipt = await run();
    expect(receipt.state, SqlOperationJournalState.outcomeUnknown);
    expect(receipt.failureCode, SqlOperationFailureCode.timeout);
    await run();
    expect(transactions.executed.length, 1);
    expect(transactions.rollbacks, 0);
  });
  test('binary floating point scalar output is not silently treated as exact decimal', () async {
    final raw = envelope();
    (raw['steps'] as List<Map<String, dynamic>>).first['outputs'] = {'id': 'decimal'};
    plan = const SqlOperationParamsReader().plan(raw);
    transactions.results[0] = const SqlOperationStepResult(
      rows: [
        {'id': 0.1},
      ],
      directlyAffectedRows: 1,
    );
    expect((await run()).state, SqlOperationJournalState.rolledBack);
  });
  RpcMethodDispatcher createDispatcher() {
    final gateway = MockDatabaseGateway();
    return RpcMethodDispatcher(
      streamingConnectionStringCache: rpcTestStreamingConnectionStringCache(),
      databaseGateway: gateway,
      healthService: HealthService(metricsCollector: MetricsCollector(), gateway: gateway),
      normalizerService: MockQueryNormalizerService(),
      uuid: const Uuid(),
      authorizeSqlOperation: MockAuthorizeSqlOperation(),
      getClientTokenPolicy: MockGetClientTokenPolicy(),
      getPolicyRateLimiter: ClientTokenGetPolicyRateLimiter(maxCallsPerMinute: 0),
      featureFlags: MockFeatureFlags(),
      loadOpenRpcDocument: () async => {
        'methods': ['existing'],
      },
      additionalHandlers: [
        for (final method in ['sql.operation.execute', 'sql.operation.get', 'sql.operation.cancel'])
          SqlOperationRpcHandler(method, executor, enabled: () => true),
      ],
    );
  }

  test('[fault injection] a protected batch delivered to a status handler stops before authorization', () async {
    final request = RpcRequest(
      jsonrpc: '2.0',
      id: 'misrouted',
      method: 'sql.executeBatch',
      params: envelope()
        ..['protectedOperation'] = 1
        ..['expectedSource'] = {'version': 1, 'dialect': 'postgres', 'identityHash': 'a' * 64},
    );
    const context = RpcDispatchContext(
      agentId: 'agent',
      clientToken: 'token',
      streamEmitter: null,
      limits: TransportLimits(),
      negotiatedExtensions: {SqlOperationCapability.key: SqlOperationCapability.advertisement, 'sourceIdentity': 1},
    );
    final misrouted = SqlOperationRpcHandler('sql.operation.get', executor, enabled: () => true);
    final rejected = await misrouted.handle(request, context);
    expect((rejected.error!.data as Map)['failure_code'], 'CAPABILITY_UNAVAILABLE');
    expect(authorizer.calls, 0);
    expect(transactions.opened, 0);
    expect((await journal.get(plan.operationId, 'a' * 64, plan.fingerprint)).isError(), isTrue);

    final correct = SqlOperationRpcHandler('sql.operation.execute', executor, enabled: () => true);
    expect((await correct.handle(request, context)).error, isNull);
    expect(transactions.commits, 1);
  });

  test('the transport batch limit applies only to protected batches with a step list', () async {
    final dispatcher = createDispatcher();
    final params = envelope()
      ..['protectedOperation'] = 1
      ..['expectedSource'] = {'version': 1, 'dialect': 'postgres', 'identityHash': 'a' * 64};
    Future<String?> refusal(String method, Map<String, dynamic> payload) async {
      final response = await dispatcher.dispatch(
        RpcRequest(jsonrpc: '2.0', id: 'size', method: method, params: payload),
        'agent',
        clientToken: 'token',
        limits: const TransportLimits(maxBatchSize: 1),
        negotiatedExtensions: {SqlOperationCapability.key: SqlOperationCapability.advertisement, 'sourceIdentity': 1},
      );
      return (response.error?.data as Map?)?['failure_code'] as String?;
    }

    expect(await refusal('sql.executeBatch', params), 'SQL_OPERATION_NEGOTIATED_LIMIT');
    expect(await refusal('sql.executeBatch', {...params, 'steps': 'invalid'}), 'SQL_OPERATION_INVALID');
    // The protected marker is invalid on the ordinary route, after the size check.
    expect(await refusal('sql.operation.execute', params), 'SQL_OPERATION_INVALID');
    expect(authorizer.calls, 0);
    expect(transactions.opened, 0);
  });

  for (final method in ['sql.bulkInsert', 'sql.executeBatch']) {
    test('$method enforces negotiated limits and identity before opening a transaction', () async {
      final dispatcher = createDispatcher();
      final raw = envelope()
        ..['protectedOperation'] = 1
        ..['expectedSource'] = {'version': 1, 'dialect': 'postgres', 'identityHash': 'a' * 64};
      Future<RpcResponse> send(
        Map<String, dynamic> params, {
        int batchSize = 2,
        num identity = 1,
      }) async {
        final response = await dispatcher.dispatch(
          RpcRequest(jsonrpc: '2.0', id: 'limit', method: method, params: params),
          'agent',
          clientToken: 'token',
          limits: TransportLimits(maxBatchSize: batchSize),
          negotiatedExtensions: {
            SqlOperationCapability.key: SqlOperationCapability.advertisement,
            'sourceIdentity': identity,
          },
        );
        return response;
      }

      String? failureCode(RpcResponse response) => (response.error?.data as Map?)?['failure_code'] as String?;
      expect(failureCode(await send(raw, identity: 1.0)), 'CAPABILITY_UNAVAILABLE');
      expect(failureCode(await send({...raw}..remove('expectedSource'), identity: 2)), 'CAPABILITY_UNAVAILABLE');
      final batch = await send(raw, batchSize: 1);
      final batchCode = failureCode(batch);
      expect(batchCode, 'SQL_OPERATION_NEGOTIATED_LIMIT');
      final refusals = <(String?, int?)>{(batchCode, batch.error?.code)};
      for (final field in ['maxAffectedRows', 'timeoutMs']) {
        final excess = await send({...raw, field: SqlOperationCapability.limits[field]! + 1});
        final limitCode = failureCode(excess);
        expect(limitCode, 'SQL_OPERATION_NEGOTIATED_LIMIT');
        refusals.add((limitCode, excess.error?.code));
      }
      for (final field in ['steps', 'maxAffectedRows', 'timeoutMs']) {
        final malformed = await send({...raw, field: 'invalid'});
        final invalidCode = failureCode(malformed);
        expect(invalidCode, 'SQL_OPERATION_INVALID');
        refusals.add((invalidCode, malformed.error?.code));
      }
      expect(transactions.opened, 0);
      expect((await send(raw)).isSuccess, isTrue);
      expect(transactions.commits, 1);
      expect(transactions.closes, 1);
      expect(transactions.opened, transactions.closes);
      // The public SQL failure must agree with the JSON-RPC error category.
      expect(refusals, {
        ('SQL_OPERATION_INVALID', RpcErrorCode.invalidParams),
        ('SQL_OPERATION_NEGOTIATED_LIMIT', -32000),
      });
    });

    test('$method rolls back the entire plan when its second step loses authority', () async {
      final dispatcher = createDispatcher();
      authorizer.denyAt = 3;
      final raw = envelope()
        ..['protectedOperation'] = 1
        ..['expectedSource'] = {'version': 1, 'dialect': 'postgres', 'identityHash': 'a' * 64};
      final result = await dispatcher.dispatch(
        RpcRequest(jsonrpc: '2.0', id: 'revoke', method: method, params: raw),
        'agent',
        clientToken: 'token',
        negotiatedExtensions: {SqlOperationCapability.key: SqlOperationCapability.advertisement, 'sourceIdentity': 1},
      );
      expect(result.error, isNull);
      expect((result.result as Map)['state'], 'rollback_confirmado');
      expect(transactions.executed, hasLength(1));
      expect(transactions.rollbacks, 1);
      expect(transactions.commits, 0);
    });

    test('$method uses the durable journal, never a second transaction or fallback', () async {
      final dispatcher = createDispatcher();
      final raw = envelope()
        ..['protectedOperation'] = 1
        ..['expectedSource'] = {'version': 1, 'dialect': 'postgres', 'identityHash': 'a' * 64};
      final negotiated = <String, dynamic>{
        SqlOperationCapability.key: SqlOperationCapability.advertisement,
        'sourceIdentity': 1,
      };
      Future<RpcResponse> send(Map<String, dynamic> params, {String? route, String? id = 'one'}) => dispatcher.dispatch(
        RpcRequest(jsonrpc: '2.0', id: id, method: route ?? method, params: params),
        'agent',
        clientToken: 'token',
        negotiatedExtensions: negotiated,
      );
      expect((await send(raw, id: null)).error, isNotNull);
      for (final field in ['protectedOperation', 'expectedSource', 'operationId']) {
        expect((await send({...raw}..remove(field))).error, isNotNull);
      }
      for (final extra in [
        {'protectedOperation': 1.0},
        {'commands': <Object?>[]},
        {
          'options': {'transaction': false},
        },
        {'table': 'x', 'rows': <Object?>[], 'columns': <Object?>[]},
      ]) {
        expect((await send({...raw, ...extra})).error, isNotNull);
      }
      negotiated[SqlOperationCapability.key] = {...SqlOperationCapability.advertisement}..remove('protectedBatch');
      expect((await send(raw)).error, isNotNull);
      negotiated[SqlOperationCapability.key] = SqlOperationCapability.advertisement;
      negotiated.remove('sourceIdentity');
      expect((await send(raw)).error, isNotNull);
      negotiated['sourceIdentity'] = 1;
      if (method == 'sql.bulkInsert') {
        final first = (raw['steps'] as List).first as Map;
        first['effect'] = 'update';
        expect((await send(raw)).error, isNotNull);
        first['effect'] = 'insert';
      }
      expect(transactions.opened, 0);
      transactions.loseCommit = method == 'sql.executeBatch';
      final result = await send(raw);
      expect(result.error, isNull);
      final receipt = result.result as Map;
      expect(receipt['state'], transactions.loseCommit ? 'resultado_desconhecido' : 'concluida');
      expect((await send(raw, id: 'again')).result, receipt);
      expect(
        (await send(raw, route: method == 'sql.executeBatch' ? 'sql.bulkInsert' : 'sql.executeBatch')).error,
        isNotNull,
      );
      expect((await send({...raw, 'maxAffectedRows': 3})).error, isNotNull);
      final reference = {...raw}
        ..remove('protectedOperation')
        ..remove('steps')
        ..remove('timeoutMs')
        ..remove('maxAffectedRows');
      expect((await send(reference, route: 'sql.operation.get')).result, receipt);
      expect(transactions.executed, hasLength(2));
      expect(transactions.opened, 1);
      expect(transactions.commits, 1);
    });
  }
  test('dispatcher adds durable operation handlers without replacing existing methods', () async {
    final dispatcher = createDispatcher();
    final result = await dispatcher.dispatch(
      RpcRequest(jsonrpc: '2.0', id: 'dispatch', method: 'sql.operation.execute', params: envelope()),
      'agent',
      clientToken: 'token',
      negotiatedExtensions: {SqlOperationCapability.key: SqlOperationCapability.advertisement},
    );
    expect(result.error, isNull);
    expect(transactions.commits, 1);
    final discovery = await dispatcher.dispatch(
      const RpcRequest(jsonrpc: '2.0', id: 'discover', method: 'rpc.discover'),
      'agent',
    );
    expect(discovery.error, isNull);
    final denied = await dispatcher.dispatch(
      RpcRequest(jsonrpc: '2.0', id: 'unauthenticated', method: 'sql.operation.execute', params: envelope()),
      'agent',
    );
    expect(denied.error, isNotNull);
    expect(transactions.opened, 1);
  });
  for (final field in ['maxSteps', 'maxAffectedRows', 'timeoutMs']) {
    test('RPC accepts the exact negotiated $field and refuses one unit over it', () async {
      final raw = envelope();
      final requested = field == 'maxSteps' ? (raw['steps'] as List).length : raw[field] as int;
      final dispatcher = createDispatcher();
      Future<RpcResponse> send(int limit) => dispatcher.dispatch(
        RpcRequest(jsonrpc: '2.0', id: 'limit-$field', method: 'sql.operation.execute', params: raw),
        'agent',
        clientToken: 'token',
        negotiatedExtensions: {
          SqlOperationCapability.key: {...SqlOperationCapability.advertisement, field: limit},
        },
      );

      final rejected = await send(requested - 1);
      expect(rejected.error, isNotNull);
      expect((rejected.error!.data as Map)['failure_code'], 'SQL_OPERATION_NEGOTIATED_LIMIT');
      expect(authorizer.calls, 0);
      expect(transactions.opened, 0);
      final accepted = await send(requested);
      expect(accepted.error, isNull);
      expect((accepted.result as Map)['state'], 'concluida');
      expect(transactions.commits, 1);
    });
  }

  test('RPC requires live opt-in and negotiated capability before opening a transaction', () async {
    var enabled = false;
    final handler = SqlOperationRpcHandler('sql.operation.execute', executor, enabled: () => enabled);
    Future<RpcResponse> request(Map<String, dynamic> extensions) => handler.handle(
      RpcRequest(jsonrpc: '2.0', id: 'gate', method: handler.method, params: envelope()),
      RpcDispatchContext(
        agentId: 'agent',
        clientToken: 'token',
        streamEmitter: null,
        limits: const TransportLimits(),
        negotiatedExtensions: extensions,
      ),
    );
    String? code(RpcResponse response) => (response.error?.data as Map<String, dynamic>?)?['failure_code'] as String?;
    final capability = <String, dynamic>{SqlOperationCapability.key: SqlOperationCapability.advertisement};
    expect(code(await request(capability)), 'CAPABILITY_UNAVAILABLE');
    enabled = true;
    for (final raw in <Object?>[
      null,
      true,
      <String, dynamic>{},
      {...SqlOperationCapability.advertisement, 'version': 2},
    ]) {
      expect(code(await request({SqlOperationCapability.key: raw})), 'CAPABILITY_UNAVAILABLE');
    }
    expect(
      code(
        await request({
          SqlOperationCapability.key: {...SqlOperationCapability.advertisement, 'maxSteps': 1},
        }),
      ),
      'SQL_OPERATION_NEGOTIATED_LIMIT',
    );
    expect(transactions.opened, 0);
    expect((await request(capability)).error, isNull);
    enabled = false;
    expect(code(await request(capability)), 'CAPABILITY_UNAVAILABLE');
    expect(transactions.opened, 1);
  });
  test('structural RPC guard requires every exact capability before durable claim or open', () async {
    final raw = envelope()
      ..['expectedSource'] = {'version': 1, 'dialect': 'postgres', 'identityHash': 'a' * 64}
      ..['expectedStructure'] = {
        'version': 1,
        'resources': [
          {
            'resource': {'schema': 'public', 'name': 'parent', 'type': 'table'},
            'columns': [
              {'name': 'id', 'nativeType': 'int4', 'nullable': false, 'size': 32, 'scale': 0},
            ],
            'constraints': {'primaryKeys': <Object?>[], 'uniqueKeys': <Object?>[], 'foreignKeys': <Object?>[]},
          },
        ],
      };
    final extensions = <String, dynamic>{
      SqlOperationCapability.key: SqlOperationCapability.advertisement,
      'sourceIdentity': 1,
      'sourceSchema': 1,
      'sourceConstraints': 1,
    };
    final handler = SqlOperationRpcHandler('sql.operation.execute', executor, enabled: () => true);
    Future<RpcResponse> send(Map<String, dynamic> negotiated) => handler.handle(
      RpcRequest(jsonrpc: '2.0', id: 'structure', method: handler.method, params: raw),
      RpcDispatchContext(
        agentId: 'agent',
        clientToken: 'token',
        streamEmitter: null,
        limits: const TransportLimits(),
        negotiatedExtensions: negotiated,
      ),
    );
    for (final key in ['sourceIdentity', 'sourceSchema', 'sourceConstraints']) {
      final missing = {...extensions}..remove(key);
      final response = await send(missing);
      expect((response.error!.data as Map)['failure_code'], 'CAPABILITY_UNAVAILABLE');
    }
    final old = {...SqlOperationCapability.advertisement}..remove('structureGuard');
    expect((await send({...extensions, SqlOperationCapability.key: old})).error, isNotNull);
    expect(transactions.opened, 0);
    expect((await send(extensions)).error, isNull);
    expect(transactions.openedPlan!.expectedStructure!.resources.single.resource.name, 'parent');
    raw['expectedStructure'] = {'version': 1, 'resources': <Object?>[]};
    expect((await send(extensions)).error!.code, RpcErrorCode.invalidParams);
    expect(transactions.opened, 1);
  });
  test('maintenance drains admitted operations and refuses new claims until recovery', () async {
    final maintenance = UpdateMaintenanceAdmission();
    addTearDown(maintenance.dispose);
    executor = SqlOperationExecutor(
      journal: journal,
      authorizer: authorizer,
      transactions: transactions,
      maintenanceGate: maintenance,
    );
    transactions.afterStep = () async {
      expect(maintenance.idle, isFalse);
      maintenance.transition('update', UpdateMaintenancePhase.draining);
    };
    expect((await run()).state, SqlOperationJournalState.completed);
    expect(maintenance.idle, isTrue);
    expect((await executor.execute(plan, 'token', 'agent')).isError(), isTrue);
    expect(transactions.opened, 1);
  });
  test('RPC execute and status use the durable receipt, cancellation is not a second execution', () async {
    const context = RpcDispatchContext(
      negotiatedExtensions: {SqlOperationCapability.key: SqlOperationCapability.advertisement},
      streamEmitter: null,
      agentId: 'agent',
      clientToken: 'token',
      limits: TransportLimits(),
    );
    final execute = SqlOperationRpcHandler('sql.operation.execute', executor, enabled: () => true);
    final response = await execute.handle(
      RpcRequest(jsonrpc: '2.0', id: 'rpc1', method: execute.method, params: envelope()),
      context,
    );
    expect(response.error, isNull);
    final ref = envelope()
      ..remove('steps')
      ..remove('timeoutMs')
      ..remove('maxAffectedRows');
    final status = await SqlOperationRpcHandler(
      'sql.operation.get',
      executor,
      enabled: () => true,
    ).handle(RpcRequest(jsonrpc: '2.0', id: 'rpc2', method: 'sql.operation.get', params: ref), context);
    expect(status.result, response.result);
    final mismatched = envelope()..['client_token'] = 'another-token';
    expect(
      (await execute.handle(
        RpcRequest(jsonrpc: '2.0', id: 'rpc3', method: execute.method, params: mismatched),
        context,
      )).error,
      isNotNull,
    );
    expect(transactions.opened, 1);
  });
}
