import 'dart:async';

import 'package:checks/checks.dart';
import 'package:flutter_dotenv/flutter_dotenv.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:plug_agente/application/rpc/client_token_get_policy_rate_limiter.dart';
import 'package:plug_agente/application/rpc/rpc_method_dispatcher.dart';
import 'package:plug_agente/application/rpc/rpc_method_handler.dart';
import 'package:plug_agente/application/services/health_service.dart';
import 'package:plug_agente/application/services/query_normalizer_service.dart';
import 'package:plug_agente/application/use_cases/authorize_sql_operation.dart';
import 'package:plug_agente/application/use_cases/get_client_token_policy.dart';
import 'package:plug_agente/core/config/feature_flags.dart';
import 'package:plug_agente/core/constants/authorization_context_constants.dart';
import 'package:plug_agente/core/constants/rpc_sql_budget_constants.dart';
import 'package:plug_agente/core/utils/prepared_sql.dart';
import 'package:plug_agente/domain/entities/bulk_insert_request.dart';
import 'package:plug_agente/domain/entities/client_token_policy.dart';
import 'package:plug_agente/domain/entities/config.dart';
import 'package:plug_agente/domain/entities/query_pagination.dart';
import 'package:plug_agente/domain/entities/query_request.dart';
import 'package:plug_agente/domain/entities/query_response.dart';
import 'package:plug_agente/domain/entities/sql_command.dart';
import 'package:plug_agente/domain/errors/failures.dart' as domain;
import 'package:plug_agente/domain/protocol/protocol.dart';
import 'package:plug_agente/domain/repositories/i_agent_config_repository.dart';
import 'package:plug_agente/domain/repositories/i_database_gateway.dart';
import 'package:plug_agente/domain/repositories/i_idempotency_store.dart';
import 'package:plug_agente/domain/repositories/i_rpc_stream_emitter.dart';
import 'package:plug_agente/domain/repositories/i_sql_in_flight_execution_abort_port.dart';
import 'package:plug_agente/domain/repositories/i_streaming_database_gateway.dart';
import 'package:plug_agente/domain/streaming/streaming_cancel_reason.dart';
import 'package:plug_agente/domain/validation/sql_validator.dart';
import 'package:plug_agente/domain/value_objects/client_permission_set.dart';
import 'package:plug_agente/infrastructure/metrics/metrics_collector.dart';
import 'package:plug_agente/infrastructure/metrics/odbc_native_metrics_service.dart';
import 'package:plug_agente/infrastructure/metrics/rpc_dispatch_metrics_collector.dart';
import 'package:result_dart/result_dart.dart';
import 'package:uuid/uuid.dart';

import '../../helpers/rpc_method_dispatcher_test_support.dart';

class MockDatabaseGateway extends Mock implements IGuardedQueryGateway {}

class MockQueryNormalizerService extends Mock implements QueryNormalizerService {}

class MockAuthorizeSqlOperation extends Mock implements AuthorizeSqlOperation {}

class MockGetClientTokenPolicy extends Mock implements GetClientTokenPolicy {}

class MockFeatureFlags extends Mock implements FeatureFlags {}

class MockIdempotencyStore extends Mock implements IIdempotencyStore {}

class MockStreamingDatabaseGateway extends Mock implements IStreamingDatabaseGateway, IStreamingGatewayDiagnostics {}

class MockAgentConfigRepository extends Mock implements IAgentConfigRepository {}

void _stubAgentConfigRepository(
  MockAgentConfigRepository repository,
  Config config,
) {
  when(() => repository.getCurrentConfig()).thenAnswer((_) async => Success(config));
  when(() => repository.getCurrentConfigMetadata()).thenAnswer((_) async => Success(config));
}

class MockRpcStreamEmitter extends Mock implements IRpcStreamEmitter {}

class MockOdbcNativeMetricsService extends Mock implements OdbcNativeMetricsService {}

class MockSqlInFlightAbortPort extends Mock implements ISqlInFlightExecutionAbortPort {}

class _PendingSqlHandler implements RpcMethodHandler {
  _PendingSqlHandler(this.expectedCalls);

  final int expectedCalls;
  final Completer<void> _allStarted = Completer<void>();
  final Completer<RpcResponse> _completion = Completer<RpcResponse>();
  int _calls = 0;

  @override
  String get method => 'sql.execute';

  Future<void> get allStarted => _allStarted.future;

  void complete() => _completion.complete(RpcResponse.success(id: 'done', result: const <String, dynamic>{}));

  @override
  Future<RpcResponse> handle(RpcRequest request, RpcDispatchContext context) {
    _calls++;
    if (_calls == expectedCalls && !_allStarted.isCompleted) {
      _allStarted.complete();
    }
    return _completion.future;
  }
}

HealthService _testHealthService(IDatabaseGateway gateway) => HealthService(
  metricsCollector: MetricsCollector(),
  gateway: gateway,
);

MockRpcStreamEmitter _stubRpcStreamEmitter() {
  final emitter = MockRpcStreamEmitter();
  when(() => emitter.emitChunk(any())).thenAnswer((_) async => true);
  when(() => emitter.emitComplete(any())).thenAnswer((_) async => StreamCompletion.sent);
  return emitter;
}

Map<String, dynamic> _userAt(int i) => {'id': i, 'name': 'user$i'};

final ClientTokenGetPolicyRateLimiter _testDisabledGetPolicyRateLimiter = ClientTokenGetPolicyRateLimiter(
  maxCallsPerMinute: 0,
);

void main() {
  setUpAll(() {
    registerFallbackValue(StreamingCancelReason.user);
  });

  group('RpcMethodDispatcher', () {
    late MockDatabaseGateway mockGateway;
    late MockQueryNormalizerService mockNormalizer;
    late MockStreamingDatabaseGateway mockStreamingGateway;
    late MockOdbcNativeMetricsService mockOdbcNativeMetricsService;
    late RpcMethodDispatcher dispatcher;

    setUpAll(() {
      registerFallbackValue(
        QueryRequest(
          id: 'test',
          agentId: 'test',
          query: 'SELECT * FROM test',
          timestamp: DateTime.now(),
        ),
      );
      registerFallbackValue(
        QueryResponse(
          id: 'test',
          requestId: 'test',
          agentId: 'test',
          data: const [],
          timestamp: DateTime.now(),
        ),
      );
      registerFallbackValue(
        RpcResponse.success(id: 'test', result: <String, dynamic>{}),
      );
      registerFallbackValue(
        RpcStreamChunk(
          streamId: 's-1',
          requestId: 'req-1',
          chunkIndex: 0,
          rows: const [],
        ),
      );
      registerFallbackValue(
        RpcStreamComplete(
          streamId: 's-1',
          requestId: 'req-1',
          totalRows: 0,
        ),
      );
      registerFallbackValue(Duration.zero);
      registerFallbackValue(const Duration(seconds: 7));
      registerFallbackValue('');
      registerFallbackValue(
        const SqlCommand(
          sql: 'SELECT 1',
        ),
      );
      registerFallbackValue(const SqlExecutionOptions());
      registerFallbackValue(SqlHandlingMode.managed);
      registerFallbackValue(PreparedSql.parse('SELECT 1'));
      registerFallbackValue(
        const BulkInsertRequest(
          table: 'users',
          columns: [
            BulkInsertColumn(name: 'id', type: BulkInsertColumnType.i32),
          ],
          rows: [
            [1],
          ],
        ),
      );
    });

    late MockAuthorizeSqlOperation mockAuthorize;
    late MockGetClientTokenPolicy mockGetClientTokenPolicy;
    late MockFeatureFlags mockFeatureFlags;

    setUp(() {
      mockGateway = MockDatabaseGateway();
      mockNormalizer = MockQueryNormalizerService();
      mockStreamingGateway = MockStreamingDatabaseGateway();
      mockOdbcNativeMetricsService = MockOdbcNativeMetricsService();
      mockAuthorize = MockAuthorizeSqlOperation();
      mockGetClientTokenPolicy = MockGetClientTokenPolicy();
      when(() => mockGetClientTokenPolicy.call(any())).thenAnswer(
        (_) async => const Success(
          ClientTokenPolicy(
            clientId: 'test-client',
            allTables: false,
            allViews: false,
            allPermissions: false,
            rules: [],
          ),
        ),
      );
      mockFeatureFlags = MockFeatureFlags();
      when(
        () => mockFeatureFlags.enableClientTokenAuthorization,
      ).thenReturn(false);
      when(
        () => mockFeatureFlags.enableClientTokenPolicyIntrospection,
      ).thenReturn(true);
      when(() => mockFeatureFlags.enableSocketIdempotency).thenReturn(false);
      when(
        () => mockFeatureFlags.enableSocketStreamingChunks,
      ).thenReturn(false);
      when(
        () => mockFeatureFlags.enableSocketStreamingFromDb,
      ).thenReturn(false);
      when(() => mockFeatureFlags.enableSocketTimeoutByStage).thenReturn(false);
      when(() => mockFeatureFlags.enableSocketCancelMethod).thenReturn(false);
      when(() => mockFeatureFlags.enableDashboardSqlInvestigationFeed).thenReturn(true);
      when(() => mockFeatureFlags.enableAgentActionRemoteAudit).thenReturn(false);
      when(() => mockOdbcNativeMetricsService.collectSnapshot()).thenAnswer(
        (_) async => const Success(<String, dynamic>{
          'engine': <String, dynamic>{'query_count': 2},
        }),
      );
      when(
        () => mockStreamingGateway.executeQueryStream(
          any(),
          any(),
          any(),
          fetchSize: any(named: 'fetchSize'),
          chunkSizeBytes: any(named: 'chunkSizeBytes'),
          executionId: any(named: 'executionId'),
          queryTimeout: any(named: 'queryTimeout'),
          cancellationToken: any(named: 'cancellationToken'),
          cancellationReasonProvider: any(named: 'cancellationReasonProvider'),
        ),
      ).thenAnswer((_) async => const Success(unit));
      when(
        () => mockStreamingGateway.cancelActiveStream(
          executionId: any(named: 'executionId'),
          reason: any(named: 'reason'),
        ),
      ).thenAnswer((_) async => const Success(unit));
      when(mockStreamingGateway.getStreamingDiagnostics).thenReturn(
        const {
          'enabled': true,
          'active_streams': 0,
          'direct_limiter_saturated': false,
        },
      );
      when(() => mockStreamingGateway.activeStreamCount).thenReturn(0);
      when(() => mockNormalizer.normalizeRows(any())).thenAnswer(
        (invocation) => invocation.positionalArguments[0] as List<Map<String, dynamic>>,
      );
      when(() => mockNormalizer.normalize(any())).thenAnswer(
        (invocation) => invocation.positionalArguments[0] as QueryResponse,
      );
      when(
        () => mockNormalizer.normalizeAsync(
          any(),
          sqlHandlingMode: any(named: 'sqlHandlingMode'),
        ),
      ).thenAnswer(
        (invocation) async => invocation.positionalArguments[0] as QueryResponse,
      );
      when(
        () => mockGateway.executeBatch(
          any(),
          any(),
          database: any(named: 'database'),
          options: any(named: 'options'),
          timeout: any(named: 'timeout'),
          sourceRpcRequestId: any(named: 'sourceRpcRequestId'),
        ),
      ).thenAnswer((invocation) async {
        final agentId = invocation.positionalArguments[0] as String;
        final commands = invocation.positionalArguments[1] as List<SqlCommand>;
        expect(agentId, isNotEmpty);
        return Success(
          commands
              .asMap()
              .entries
              .map(
                (entry) => SqlCommandResult.success(
                  index: entry.key,
                  rows: const <Map<String, dynamic>>[],
                  affectedRows: 0,
                ),
              )
              .toList(),
        );
      });
      when(
        () => mockGateway.executeBulkInsert(
          any(),
          database: any(named: 'database'),
          timeout: any(named: 'timeout'),
          sourceRpcRequestId: any(named: 'sourceRpcRequestId'),
        ),
      ).thenAnswer((invocation) async {
        final request = invocation.positionalArguments[0] as BulkInsertRequest;
        return Success(request.rowCount);
      });

      dispatcher = RpcMethodDispatcher(
        streamingConnectionStringCache: rpcTestStreamingConnectionStringCache(),
        databaseGateway: mockGateway,
        healthService: _testHealthService(mockGateway),
        normalizerService: mockNormalizer,
        uuid: const Uuid(),
        authorizeSqlOperation: mockAuthorize,
        getClientTokenPolicy: mockGetClientTokenPolicy,
        getPolicyRateLimiter: _testDisabledGetPolicyRateLimiter,
        featureFlags: mockFeatureFlags,
        streamingGateway: mockStreamingGateway,
        odbcNativeMetricsService: mockOdbcNativeMetricsService,
      );
    });

    test('cancels every active SQL request on disconnect and reports aggregate outcomes', () async {
      final abortPort = MockSqlInFlightAbortPort();
      final pendingHandler = _PendingSqlHandler(2);
      final metrics = MetricsCollector();
      final disconnectDispatcher = RpcMethodDispatcher(
        streamingConnectionStringCache: rpcTestStreamingConnectionStringCache(),
        databaseGateway: mockGateway,
        healthService: _testHealthService(mockGateway),
        normalizerService: mockNormalizer,
        uuid: const Uuid(),
        authorizeSqlOperation: mockAuthorize,
        getClientTokenPolicy: mockGetClientTokenPolicy,
        getPolicyRateLimiter: _testDisabledGetPolicyRateLimiter,
        featureFlags: mockFeatureFlags,
        streamingGateway: mockStreamingGateway,
        odbcNativeMetricsService: mockOdbcNativeMetricsService,
        handlers: <RpcMethodHandler>[pendingHandler],
        inFlightAbortPort: abortPort,
        dispatchMetrics: RpcDispatchMetricsCollector(metrics),
      );
      when(
        () => abortPort.abortInFlightExecution('req-1', armIfMissing: true),
      ).thenAnswer((_) async => const Success(true));
      when(
        () => abortPort.abortInFlightExecution('req-2', armIfMissing: true),
      ).thenAnswer((_) async => Failure(Exception('native abort failed')));

      final first = disconnectDispatcher.dispatch(
        const RpcRequest(jsonrpc: '2.0', method: 'sql.execute', id: 'req-1'),
        'agent-1',
      );
      final second = disconnectDispatcher.dispatch(
        const RpcRequest(jsonrpc: '2.0', method: 'sql.execute', id: 'req-2'),
        'agent-1',
      );
      await pendingHandler.allStarted;

      final cancellation = await disconnectDispatcher.cancelActiveSqlOnDisconnect();

      expect(cancellation.isError(), isTrue);
      verify(() => abortPort.abortInFlightExecution('req-1', armIfMissing: true)).called(1);
      verify(() => abortPort.abortInFlightExecution('req-2', armIfMissing: true)).called(1);
      final snapshot = metrics.getSnapshot();
      expect(snapshot['sql_disconnect_abort_attempt'], 2);
      expect(snapshot['sql_disconnect_abort_requested'], 1);
      expect(snapshot['sql_disconnect_abort_failure'], 1);
      pendingHandler.complete();
      await Future.wait(<Future<RpcResponse>>[first, second]);
    });

    test('should return methodNotFound for unknown method', () async {
      const request = RpcRequest(
        jsonrpc: '2.0',
        method: 'unknown.method',
        id: 'req-1',
      );

      final response = await dispatcher.dispatch(request, 'agent-1');

      expect(response.isError, isTrue);
      expect(response.error!.code, equals(RpcErrorCode.methodNotFound));
      final data = response.error!.data as Map<String, dynamic>;
      expect(data['reason'], equals('method_not_found'));
      expect(data['category'], equals('validation'));
      expect(data['correlation_id'], equals('req-1'));
    });

    test('should return methodNotFound for observer methods until published', () async {
      const methods = [
        'observer.register',
        'observer.unregister',
        'observer.list',
      ];

      for (final method in methods) {
        final request = RpcRequest(
          jsonrpc: '2.0',
          method: method,
          id: method,
        );

        final response = await dispatcher.dispatch(request, 'agent-1');

        expect(response.isError, isTrue);
        expect(response.error!.code, equals(RpcErrorCode.methodNotFound));
        final data = response.error!.data as Map<String, dynamic>;
        expect(data['reason'], equals('method_not_found'));
        expect(data['category'], equals('validation'));
        expect(data['correlation_id'], equals(method));
      }
    });

    test('should return OpenRPC document for rpc.discover when loader is configured', () async {
      final discoverDispatcher = RpcMethodDispatcher(
        streamingConnectionStringCache: rpcTestStreamingConnectionStringCache(),
        databaseGateway: mockGateway,
        healthService: _testHealthService(mockGateway),
        normalizerService: mockNormalizer,
        uuid: const Uuid(),
        authorizeSqlOperation: mockAuthorize,
        getClientTokenPolicy: mockGetClientTokenPolicy,
        getPolicyRateLimiter: _testDisabledGetPolicyRateLimiter,
        featureFlags: mockFeatureFlags,
        streamingGateway: mockStreamingGateway,
        odbcNativeMetricsService: mockOdbcNativeMetricsService,
        loadOpenRpcDocument: () async => <String, dynamic>{
          'openrpc': '1.3.2',
          'info': <String, dynamic>{'title': 'Plug Agente', 'version': '1'},
          'methods': <dynamic>[],
        },
      );

      const request = RpcRequest(
        jsonrpc: '2.0',
        method: 'rpc.discover',
        id: 'disc-1',
      );

      final response = await discoverDispatcher.dispatch(request, 'agent-1');

      expect(response.isError, isFalse);
      expect(response.id, 'disc-1');
      final result = response.result! as Map<String, dynamic>;
      expect(result['openrpc'], '1.3.2');
      expect(result['methods'], isA<List<dynamic>>());
    });

    test('should return methodNotFound for rpc.discover when loader is not configured', () async {
      const request = RpcRequest(
        jsonrpc: '2.0',
        method: 'rpc.discover',
        id: 'disc-missing',
      );

      final response = await dispatcher.dispatch(request, 'agent-1');

      expect(response.isError, isTrue);
      expect(response.error!.code, equals(RpcErrorCode.methodNotFound));
    });

    test('should return structured internalError when OpenRPC document load fails', () async {
      final discoverDispatcher = RpcMethodDispatcher(
        streamingConnectionStringCache: rpcTestStreamingConnectionStringCache(),
        databaseGateway: mockGateway,
        healthService: _testHealthService(mockGateway),
        normalizerService: mockNormalizer,
        uuid: const Uuid(),
        authorizeSqlOperation: mockAuthorize,
        getClientTokenPolicy: mockGetClientTokenPolicy,
        getPolicyRateLimiter: _testDisabledGetPolicyRateLimiter,
        featureFlags: mockFeatureFlags,
        streamingGateway: mockStreamingGateway,
        odbcNativeMetricsService: mockOdbcNativeMetricsService,
        loadOpenRpcDocument: () => Future<Map<String, dynamic>>.error(
          OpenRpcDocumentLoadException(message: 'OpenRPC document unavailable'),
        ),
      );

      const request = RpcRequest(
        jsonrpc: '2.0',
        method: 'rpc.discover',
        id: 'disc-fail',
      );

      final response = await discoverDispatcher.dispatch(request, 'agent-1');

      expect(response.isError, isTrue);
      expect(response.id, 'disc-fail');
      expect(response.error!.code, equals(RpcErrorCode.internalError));
      final data = response.error!.data as Map<String, dynamic>;
      expect(data['failure_code'], 'openrpc_load_failed');
      expect(data['subreason'], 'openrpc_unavailable');
      expect(data['technical_message'], isA<String>());
      expect(data['technical_message'], isNot(contains('OpenRpcDocumentLoadException')));
    });

    test('should allow agent.getProfile without client token when auth is enabled', () async {
      when(
        () => mockFeatureFlags.enableClientTokenAuthorization,
      ).thenReturn(true);

      final mockConfigRepo = MockAgentConfigRepository();
      final config = Config(
        id: 'cfg-profile-auth',
        driverName: 'SQL Server',
        odbcDriverName: 'ODBC Driver 17',
        connectionString: 'DSN=Test',
        username: 'u',
        databaseName: 'db',
        host: 'localhost',
        port: 1433,
        nome: 'Empresa Exemplo',
        nomeFantasia: 'Fantasia Exemplo',
        cnaeCnpjCpf: '529.982.247-25',
        telefone: '(11) 3333-4444',
        celular: '(11) 98888-7777',
        email: 'CONTATO@EXEMPLO.COM',
        endereco: 'Rua Central',
        numeroEndereco: '123',
        bairro: 'Centro',
        cep: '01001-000',
        nomeMunicipio: 'Sao Paulo',
        ufMunicipio: 'sp',
        createdAt: DateTime.now(),
        updatedAt: DateTime.now(),
      );
      _stubAgentConfigRepository(mockConfigRepo, config);

      dispatcher = RpcMethodDispatcher(
        streamingConnectionStringCache: rpcTestStreamingConnectionStringCache(),
        databaseGateway: mockGateway,
        healthService: _testHealthService(mockGateway),
        normalizerService: mockNormalizer,
        uuid: const Uuid(),
        authorizeSqlOperation: mockAuthorize,
        getClientTokenPolicy: mockGetClientTokenPolicy,
        getPolicyRateLimiter: _testDisabledGetPolicyRateLimiter,
        featureFlags: mockFeatureFlags,
        configRepository: mockConfigRepo,
        streamingGateway: mockStreamingGateway,
        odbcNativeMetricsService: mockOdbcNativeMetricsService,
      );

      const request = RpcRequest(
        jsonrpc: '2.0',
        method: 'agent.getProfile',
        id: 'req-profile-auth',
      );

      final response = await dispatcher.dispatch(request, 'agent-1');

      expect(response.isSuccess, isTrue);
      verifyNever(
        () => mockAuthorize(
          token: any(named: 'token'),
          sql: any(named: 'sql'),
          preparedSql: any(named: 'preparedSql'),
          requestId: any(named: 'requestId'),
          method: any(named: 'method'),
        ),
      );
    });

    test(
      'should require client token for agent.getHealth when auth is enabled',
      () async {
        when(
          () => mockFeatureFlags.enableClientTokenAuthorization,
        ).thenReturn(true);

        const request = RpcRequest(
          jsonrpc: '2.0',
          method: 'agent.getHealth',
          id: 'req-health-auth',
        );

        final response = await dispatcher.dispatch(request, 'agent-1');

        expect(response.isError, isTrue);
        expect(
          response.error!.code,
          equals(RpcErrorCode.authenticationFailed),
        );
      },
    );

    test(
      'should return invalidParams when client_token.getPolicy and auth is disabled',
      () async {
        when(
          () => mockFeatureFlags.enableClientTokenAuthorization,
        ).thenReturn(false);

        const request = RpcRequest(
          jsonrpc: '2.0',
          method: 'client_token.getPolicy',
          id: 'req-policy-off',
          params: {'client_token': 't'},
        );

        final response = await dispatcher.dispatch(
          request,
          'agent-1',
          clientToken: 't',
        );

        expect(response.isError, isTrue);
        expect(response.error!.code, equals(RpcErrorCode.invalidParams));
        final data = response.error!.data as Map<String, dynamic>;
        expect(data['reason'], equals('client_token_authorization_disabled'));
      },
    );

    test(
      'should return invalidParams when client_token.getPolicy and introspection is disabled',
      () async {
        when(
          () => mockFeatureFlags.enableClientTokenAuthorization,
        ).thenReturn(true);
        when(
          () => mockFeatureFlags.enableClientTokenPolicyIntrospection,
        ).thenReturn(false);

        const request = RpcRequest(
          jsonrpc: '2.0',
          method: 'client_token.getPolicy',
          id: 'req-intro-off',
          params: {'client_token': 't'},
        );

        final response = await dispatcher.dispatch(
          request,
          'agent-1',
          clientToken: 't',
        );

        expect(response.isError, isTrue);
        expect(response.error!.code, equals(RpcErrorCode.invalidParams));
        final data = response.error!.data as Map<String, dynamic>;
        expect(data['reason'], equals('client_token_introspection_disabled'));
      },
    );

    test(
      'should require client token for client_token.getPolicy when auth is enabled',
      () async {
        when(
          () => mockFeatureFlags.enableClientTokenAuthorization,
        ).thenReturn(true);

        const request = RpcRequest(
          jsonrpc: '2.0',
          method: 'client_token.getPolicy',
          id: 'req-policy-auth',
        );

        final response = await dispatcher.dispatch(request, 'agent-1');

        expect(response.isError, isTrue);
        expect(
          response.error!.code,
          equals(RpcErrorCode.authenticationFailed),
        );
      },
    );

    test('should return policy json for client_token.getPolicy when auth is enabled', () async {
      when(
        () => mockFeatureFlags.enableClientTokenAuthorization,
      ).thenReturn(true);
      when(() => mockGetClientTokenPolicy.call(any())).thenAnswer(
        (_) async => const Success(
          ClientTokenPolicy(
            clientId: 'hub-client',
            allTables: true,
            allViews: false,
            globalPermissions: ClientPermissionSet(
              canRead: true,
              canUpdate: false,
              canDelete: false,
              canDdl: true,
            ),
            rules: [],
            agentId: 'agent-x',
            payload: {
              'env': 'prod',
              'database': 'ERP_MAIN',
              'api_token': 'secret',
            },
          ),
        ),
      );

      const request = RpcRequest(
        jsonrpc: '2.0',
        method: 'client_token.getPolicy',
        id: 'req-policy-ok',
        params: {'client_token': 'opaque'},
      );

      final response = await dispatcher.dispatch(
        request,
        'agent-1',
        clientToken: 'opaque',
      );

      expect(response.isSuccess, isTrue);
      final result = response.result as Map<String, dynamic>;
      expect(result['client_id'], equals('hub-client'));
      expect(result['agent_id'], equals('agent-x'));
      expect(result['all_tables'], isTrue);
      expect(result['all_permissions'], isFalse);
      expect(
        result['global_permissions'],
        equals(<String, dynamic>{
          'read': true,
          'update': false,
          'delete': false,
          'ddl': true,
        }),
      );
      final payload = result['payload'] as Map<String, dynamic>;
      expect(payload['env'], equals('prod'));
      expect(payload['database'], equals('ERP_MAIN'));
      expect(payload['api_token'], equals('[REDACTED]'));
    });

    test('client_token.getPolicy keeps update-only grants explicit', () async {
      when(() => mockFeatureFlags.enableClientTokenAuthorization).thenReturn(true);
      when(() => mockGetClientTokenPolicy.call(any())).thenAnswer(
        (_) async => const Success(
          ClientTokenPolicy(
            clientId: 'hub-client',
            allTables: true,
            allViews: false,
            globalPermissions: ClientPermissionSet(canRead: false, canInsert: false, canUpdate: true, canDelete: false),
            rules: [],
          ),
        ),
      );
      const request = RpcRequest(
        jsonrpc: '2.0',
        method: 'client_token.getPolicy',
        id: 'split-policy',
        params: {'client_token': 'opaque'},
      );
      final response = await dispatcher.dispatch(request, 'agent-1', clientToken: 'opaque');
      final result = response.result! as Map<String, dynamic>;
      expect(result['global_permissions'], {
        'read': false,
        'insert': false,
        'update': true,
        'delete': false,
        'ddl': false,
      });
    });

    test('should rate limit client_token.getPolicy per agent and credential', () async {
      when(
        () => mockFeatureFlags.enableClientTokenAuthorization,
      ).thenReturn(true);
      when(
        () => mockFeatureFlags.enableClientTokenPolicyIntrospection,
      ).thenReturn(true);

      final limitedDispatcher = RpcMethodDispatcher(
        streamingConnectionStringCache: rpcTestStreamingConnectionStringCache(),
        databaseGateway: mockGateway,
        healthService: _testHealthService(mockGateway),
        normalizerService: mockNormalizer,
        uuid: const Uuid(),
        authorizeSqlOperation: mockAuthorize,
        getClientTokenPolicy: mockGetClientTokenPolicy,
        getPolicyRateLimiter: ClientTokenGetPolicyRateLimiter(maxCallsPerMinute: 1),
        featureFlags: mockFeatureFlags,
        streamingGateway: mockStreamingGateway,
        odbcNativeMetricsService: mockOdbcNativeMetricsService,
      );

      const request = RpcRequest(
        jsonrpc: '2.0',
        method: 'client_token.getPolicy',
        id: 'rl-1',
        params: {'client_token': 'same'},
      );

      final first = await limitedDispatcher.dispatch(
        request,
        'agent-1',
        clientToken: 'same',
      );
      expect(first.isSuccess, isTrue);

      final second = await limitedDispatcher.dispatch(
        const RpcRequest(
          jsonrpc: '2.0',
          method: 'client_token.getPolicy',
          id: 'rl-2',
          params: {'client_token': 'same'},
        ),
        'agent-1',
        clientToken: 'same',
      );
      expect(second.isError, isTrue);
      expect(second.error!.code, equals(RpcErrorCode.rateLimited));
      final data = second.error!.data as Map<String, dynamic>;
      expect(data['retry_after_ms'], isA<int>());
      expect(data['retry_after_ms'], greaterThan(0));
      expect(data['reset_at'], isA<String>());
    });

    test('should return normalized profile for agent.getProfile', () async {
      when(
        () => mockFeatureFlags.enableClientTokenAuthorization,
      ).thenReturn(true);
      when(
        () => mockAuthorize(
          token: any(named: 'token'),
          sql: any(named: 'sql'),
          preparedSql: any(named: 'preparedSql'),
          requestId: any(named: 'requestId'),
          method: any(named: 'method'),
        ),
      ).thenAnswer((_) async => const Success(unit));

      final mockConfigRepo = MockAgentConfigRepository();
      final configUpdatedAt = DateTime.utc(2026, 4, 8, 12);
      final config = Config(
        id: 'cfg-1',
        driverName: 'SQL Server',
        odbcDriverName: 'ODBC Driver 17',
        connectionString: 'DSN=Test',
        username: 'u',
        databaseName: 'db',
        host: 'localhost',
        port: 1433,
        nome: 'Empresa Exemplo',
        nomeFantasia: 'Fantasia Exemplo',
        cnaeCnpjCpf: '529.982.247-25',
        telefone: '(11) 3333-4444',
        celular: '(11) 98888-7777',
        email: 'CONTATO@EXEMPLO.COM',
        endereco: 'Rua Central',
        numeroEndereco: '123',
        bairro: 'Centro',
        cep: '01001-000',
        nomeMunicipio: 'Sao Paulo',
        ufMunicipio: 'sp',
        observacao: 'Observacao',
        hubProfileVersion: 7,
        hubProfileUpdatedAt: '2026-04-08T10:20:00.000Z',
        createdAt: DateTime.utc(2026, 4, 8, 9),
        updatedAt: configUpdatedAt,
      );
      _stubAgentConfigRepository(mockConfigRepo, config);

      dispatcher = RpcMethodDispatcher(
        streamingConnectionStringCache: rpcTestStreamingConnectionStringCache(),
        databaseGateway: mockGateway,
        healthService: _testHealthService(mockGateway),
        normalizerService: mockNormalizer,
        uuid: const Uuid(),
        authorizeSqlOperation: mockAuthorize,
        getClientTokenPolicy: mockGetClientTokenPolicy,
        getPolicyRateLimiter: _testDisabledGetPolicyRateLimiter,
        featureFlags: mockFeatureFlags,
        configRepository: mockConfigRepo,
        streamingGateway: mockStreamingGateway,
        odbcNativeMetricsService: mockOdbcNativeMetricsService,
      );

      const request = RpcRequest(
        jsonrpc: '2.0',
        method: 'agent.getProfile',
        id: 'req-profile',
        params: {
          'client_token': 'bearer-xyz',
        },
      );

      final response = await dispatcher.dispatch(
        request,
        'agent-1',
        clientToken: 'bearer-xyz',
      );

      check(response.isSuccess).isTrue;
      final result = response.result as Map<String, dynamic>;
      final profile = result['profile'] as Map<String, dynamic>;
      final address = profile['address'] as Map<String, dynamic>;
      check(result['agent_id']).equals('agent-1');
      check(result['profile_version']).equals(7);
      check(result['updated_at']).equals('2026-04-08T10:20:00.000Z');
      check(result.containsKey('odbc')).isFalse;
      check(profile['document']).equals('52998224725');
      check(profile['document_type']).equals('cpf');
      check(profile['phone']).equals('1133334444');
      check(profile['mobile']).equals('11988887777');
      check(profile['email']).equals('contato@exemplo.com');
      check(address['postal_code']).equals('01001000');
      check(address['state']).equals('SP');
      verify(
        () => mockAuthorize(
          token: any(named: 'token'),
          sql: any(named: 'sql'),
          preparedSql: any(named: 'preparedSql'),
          requestId: any(named: 'requestId'),
          method: any(named: 'method'),
        ),
      ).called(1);
      verifyNever(() => mockOdbcNativeMetricsService.collectSnapshot());
    });

    test('should include cached ODBC diagnostics for agent.getProfile when requested', () async {
      final mockConfigRepo = MockAgentConfigRepository();
      final config = Config(
        id: 'cfg-1',
        driverName: 'SQL Server',
        odbcDriverName: 'ODBC Driver 17',
        connectionString: 'DSN=Test',
        username: 'u',
        databaseName: 'db',
        host: 'localhost',
        port: 1433,
        nome: 'Empresa Exemplo',
        nomeFantasia: 'Fantasia Exemplo',
        cnaeCnpjCpf: '529.982.247-25',
        telefone: '(11) 3333-4444',
        celular: '(11) 98888-7777',
        email: 'CONTATO@EXEMPLO.COM',
        endereco: 'Rua Central',
        numeroEndereco: '123',
        bairro: 'Centro',
        cep: '01001-000',
        nomeMunicipio: 'Sao Paulo',
        ufMunicipio: 'sp',
        createdAt: DateTime.utc(2026, 4, 8, 9),
        updatedAt: DateTime.utc(2026, 4, 8, 12),
      );
      _stubAgentConfigRepository(mockConfigRepo, config);

      dispatcher = RpcMethodDispatcher(
        streamingConnectionStringCache: rpcTestStreamingConnectionStringCache(),
        databaseGateway: mockGateway,
        healthService: _testHealthService(mockGateway),
        normalizerService: mockNormalizer,
        uuid: const Uuid(),
        authorizeSqlOperation: mockAuthorize,
        getClientTokenPolicy: mockGetClientTokenPolicy,
        getPolicyRateLimiter: _testDisabledGetPolicyRateLimiter,
        featureFlags: mockFeatureFlags,
        configRepository: mockConfigRepo,
        streamingGateway: mockStreamingGateway,
        odbcNativeMetricsService: mockOdbcNativeMetricsService,
      );

      const request = RpcRequest(
        jsonrpc: '2.0',
        method: 'agent.getProfile',
        id: 'req-profile-diag',
        params: {'include_diagnostics': true},
      );

      final first = await dispatcher.dispatch(request, 'agent-1');
      final second = await dispatcher.dispatch(request, 'agent-1');

      final firstOdbc = (first.result as Map<String, dynamic>)['odbc'] as Map<String, dynamic>;
      final secondOdbc = (second.result as Map<String, dynamic>)['odbc'] as Map<String, dynamic>;
      check(firstOdbc['available']).equals(true);
      check((firstOdbc['snapshot'] as Map<String, dynamic>)['engine']).isNotNull();
      check(secondOdbc).equals(firstOdbc);
      verify(() => mockOdbcNativeMetricsService.collectSnapshot()).called(1);
    });

    test('should return health snapshot for agent.getHealth when authorized', () async {
      when(
        () => mockFeatureFlags.enableClientTokenAuthorization,
      ).thenReturn(true);
      when(
        () => mockAuthorize(
          token: any(named: 'token'),
          sql: any(named: 'sql'),
          preparedSql: any(named: 'preparedSql'),
          requestId: any(named: 'requestId'),
          method: any(named: 'method'),
        ),
      ).thenAnswer((_) async => const Success(unit));

      const request = RpcRequest(
        jsonrpc: '2.0',
        method: 'agent.getHealth',
        id: 'req-health',
        params: {
          'client_token': 'bearer-xyz',
        },
      );

      final response = await dispatcher.dispatch(
        request,
        'agent-1',
        clientToken: 'bearer-xyz',
      );

      check(response.isSuccess).isTrue;
      final result = response.result as Map<String, dynamic>;
      check(result['status']).equals('healthy');
      check(result['version']).isNotNull();
      check(result['pool']).isNotNull();
      check(result['sql_queue']).isNotNull();
      check(result['queries']).isNotNull();
      check(result['uptime_seconds']).isA<int>();
      verify(
        () => mockAuthorize(
          token: any(named: 'token'),
          sql: any(named: 'sql'),
          preparedSql: any(named: 'preparedSql'),
          requestId: any(named: 'requestId'),
          method: any(named: 'method'),
        ),
      ).called(1);
    });

    group('guarded SQL', () {
      const common = {'database': 'test_db', 'client_token': 'test', 'sql': 'SELECT id FROM fixture'};
      const read = <String, dynamic>{
        ...common,
        'options': {'read_only': true},
      };
      const describe = <String, dynamic>{...common, 'contractVersion': 1};
      const columns = [
        {'name': 'id', 'ordinal': 1, 'native_type': 'int'},
      ];
      var checks = 0;
      var revoke = false;
      var leak = false;
      var page = false;
      late List<QueryRequest> calls;
      setUp(() {
        checks = 0;
        revoke = false;
        leak = false;
        page = false;
        calls = [];
        when(() => mockFeatureFlags.enableSqlReadOnly).thenReturn(true);
        when(() => mockFeatureFlags.enableSqlDescribeQuery).thenReturn(true);
        when(
          () => mockAuthorize(
            token: 'test',
            sql: any(named: 'sql'),
            requestDatabase: 'test_db',
            requestId: 'guard',
            method: 'sql.execute.verified',
            expectedAgentId: 'agent',
          ),
        ).thenAnswer((_) async {
          checks++;
          if (revoke && checks > 1) return Failure(Exception('revoked'));
          return const Success(unit);
        });
        when(
          () => mockGateway.executeQuery(
            any(),
            timeout: any(named: 'timeout'),
            database: 'test_db',
          ),
        ).thenAnswer((invocation) async {
          final query = invocation.positionalArguments.first as QueryRequest;
          calls.add(query);
          return Success(
            QueryResponse(
              id: 'response',
              requestId: query.id,
              agentId: 'agent',
              pagination: page
                  ? QueryPaginationInfo(
                      page: 1,
                      pageSize: 1,
                      returnedRows: 1,
                      hasNextPage: true,
                      hasPreviousPage: false,
                      nextCursor: const QueryPaginationCursor(page: 2, pageSize: 1, offset: 1).toToken(),
                    )
                  : null,
              data: query.protection == QueryProtection.describe && !leak
                  ? const []
                  : const [
                      {'id': 1},
                    ],
              timestamp: DateTime.utc(2026),
              columnMetadata: columns,
            ),
          );
        });
      });
      Future<RpcResponse> dispatch(
        Map<String, dynamic> params, {
        String method = 'sql.execute',
        String? id = 'guard',
        String token = 'test',
        Map<String, dynamic> extensions = const {'sqlReadOnly': 1, 'sqlDescribeQuery': 1},
      }) => dispatcher.dispatch(
        RpcRequest(jsonrpc: '2.0', method: method, id: id, params: params),
        'agent',
        clientToken: token,
        negotiatedExtensions: extensions,
      );
      test('protected continuation authenticates position, parameters, source and token', () async {
        page = true;
        const ext = {'sqlReadOnly': 1, 'sqlGuardedPagination': 1};
        const params = <String, dynamic>{
          'database': 'test_db',
          'client_token': 'test',
          'sql': 'SELECT id FROM app.sales WHERE branch = :branch ORDER BY id',
          'params': {'branch': 3},
        };
        final first = await dispatch({
          ...params,
          'options': {'read_only': true, 'page': 1, 'page_size': 1},
        }, extensions: ext);
        final next = ((first.result! as Map)['pagination'] as Map)['next_cursor'] as String;
        final follow = <String, dynamic>{
          ...params,
          'options': {'read_only': true, 'cursor': next},
        };
        expect((await dispatch(follow, extensions: ext)).error, isNull);
        for (final altered in [
          {
            ...follow,
            'params': {'branch': 4},
          },
          {...follow, 'database': 'another'},
          {...follow, 'sql': 'SELECT id FROM app.other WHERE branch = :branch ORDER BY id'},
          {
            ...follow,
            'options': {'read_only': true, 'cursor': '${next}x'},
          },
          {
            ...follow,
            'options': {
              'read_only': true,
              'cursor': const QueryPaginationCursor(page: 2, pageSize: 1, offset: 1).toToken(),
            },
          },
        ]) {
          expect((await dispatch(altered, extensions: ext)).error, isNotNull);
        }
        expect(
          (await dispatch({...follow, 'client_token': 'other'}, token: 'other', extensions: ext)).error,
          isNotNull,
        );
        expect(calls, hasLength(2));
        expect(checks, 4);
      });
      test(
        'guarded pages use max_rows independently of the page size and cursor when streaming is negotiated',
        () async {
          page = true;
          const extensions = {'sqlReadOnly': 1, 'sqlGuardedPagination': 1, 'streamingResults': true};
          Future<RpcResponse> request({String? cursor, bool bounded = true}) => dispatch({
            ...common,
            'sql': 'SELECT id FROM bi.vendas ORDER BY id',
            'options': {
              'read_only': true,
              if (bounded) 'max_rows': 1,
              if (cursor == null) ...{'page': 1, 'page_size': 1} else 'cursor': cursor,
            },
          }, extensions: extensions);

          expect((await request(bounded: false)).error?.code, -32000);
          expect(calls, isEmpty);
          final first = await request();
          expect(first.error, isNull);
          final cursor = ((first.result! as Map)['pagination'] as Map)['next_cursor'] as String;
          expect((await request(cursor: cursor, bounded: false)).error?.code, -32000);
          expect(calls, hasLength(1));
          expect((await request(cursor: cursor)).error, isNull);
          expect(calls.map((query) => query.materializedRowLimit), [1, 1]);
          expect(calls.map((query) => query.pagination?.page), [1, 2]);
        },
      );
      test('describe accepts negotiated simple filter bindings only', () async {
        const params = <String, dynamic>{
          'database': 'test_db',
          'client_token': 'test',
          'contractVersion': 1,
          'sql': 'SELECT id FROM app.sales WHERE branch = :branch',
          'params': {'branch': 3},
        };
        const extensions = {'sqlDescribeQuery': 1, 'sqlDescribeQueryParams': 1};
        for (final partial in [
          const {'sqlDescribeQuery': 1},
          const {'sqlDescribeQueryParams': 1},
        ]) {
          expect((await dispatch(params, method: 'sql.describeQuery', extensions: partial)).error, isNotNull);
        }
        for (final invalid in [
          {
            ...params,
            'params': {'different': 3},
          },
          {
            ...params,
            'params': {'branch': 3, 'unused': 7},
          },
          {...params, 'sql': 'SELECT :branch AS id FROM app.sales'},
        ]) {
          expect((await dispatch(invalid, method: 'sql.describeQuery', extensions: extensions)).error, isNotNull);
        }
        expect(calls, isEmpty);
        final result = await dispatch(
          params,
          method: 'sql.describeQuery',
          extensions: extensions,
        );
        expect(result.result, {'contractVersion': 1, 'column_metadata': columns});
        expect(calls.single.parameters, {'branch': 3});
      });
      test('description returns metadata only after both authorization checks', () async {
        final result = await dispatch(describe, method: 'sql.describeQuery', extensions: {'sqlDescribeQuery': 1});
        expect(result.result, {'contractVersion': 1, 'column_metadata': columns});
        expect(calls.single.protection, QueryProtection.describe);
        expect(checks, 2);
      });
      test('read-only uses the protected path and a regular materialized response', () async {
        final result = await dispatch(read, extensions: {'sqlReadOnly': 1});
        expect((result.result as Map<String, dynamic>)['rows'], [
          {'id': 1},
        ]);
        final payload = result.result as Map<String, dynamic>;
        expect(payload['truncated'], false);
        expect(payload['row_count'], 1);
        expect(payload.containsKey('affected_rows'), isFalse);
        expect(calls.single.protection, QueryProtection.readOnly);
        expect(checks, 2);
      });
      test('revoked access suppresses results after a single read', () async {
        revoke = true;
        final response = await dispatch(read);
        expect((response.error!.data as Map<String, dynamic>)['retryable'], false);
        expect(response.result, isNull);
        expect(calls, hasLength(1));
        expect(checks, 2);
      });
      test('a description containing rows fails closed', () async {
        leak = true;
        final response = await dispatch(describe, method: 'sql.describeQuery');
        expect((response.error!.data as Map<String, dynamic>)['failure_code'], 'SQL_DESCRIBE_UNAVAILABLE');
        expect(response.result, isNull);
      });
      test('no aliases, notifications, downgrade or unsupported statements', () async {
        for (final result in [
          await dispatch(read, id: null),
          await dispatch({
            ...read,
            'options': {'read_only': true, 'unknown': true},
          }),
          await dispatch({...read, 'sql': 'SELECT id FROM fixture, hidden'}),
          await dispatch(read, token: 'wrong'),
          await dispatch(read, extensions: {'sqlReadOnly': 1.0}),
          await dispatch(read, extensions: {'sqlDescribeQuery': 1}),
          await dispatch({...read, 'auth': 'test'}),
          await dispatch({...read, 'idempotency_key': 'key'}),
          await dispatch({...read, 'sql': 'DELETE FROM fixture'}),
          await dispatch({...read, 'sql': 'SELECT id FROM fixture; COMMIT'}),
          await dispatch({
            ...read,
            'options': {'read_only': false},
          }),
          await dispatch({
            ...read,
            'options': {'read_only': true, 'multi_result': true},
          }),
          await dispatch({
            ...read,
            'options': {'read_only': true, 'prefer_db_streaming': true},
          }),
          await dispatch({
            ...describe,
            'params': {'k': 1},
          }, method: 'sql.describeQuery'),
          await dispatch({...describe, 'options': <String, dynamic>{}}, method: 'sql.describeQuery'),
          await dispatch(describe, method: 'sql.describeQuery', extensions: {'sqlReadOnly': 1}),
          await dispatch({
            'commands': [read],
          }, method: 'sql.executeBatch'),
        ]) {
          expect((result.error!.data as Map<String, dynamic>)['retryable'], false);
        }
        when(() => mockFeatureFlags.enableSqlReadOnly).thenReturn(false);
        expect((await dispatch(read)).isError, isTrue);
        expect(calls, isEmpty);
        expect(checks, 0);
      });
    });

    test('unnegotiated read_only must never execute via legacy gateway', () async {
      when(
        () => mockGateway.executeQuery(
          any(),
          timeout: any(named: 'timeout'),
          database: any(named: 'database'),
        ),
      ).thenAnswer(
        (_) async => Success(
          QueryResponse(id: '1', requestId: '1', agentId: 'agent', data: const [], timestamp: DateTime.utc(2026)),
        ),
      );
      const request = RpcRequest(
        jsonrpc: '2.0',
        method: 'sql.execute',
        id: '1',
        params: {
          'database': 'test_db',
          'client_token': 'test',
          'sql': 'SELECT id FROM fixture',
          'options': {'read_only': true},
        },
      );
      final response = await dispatcher.dispatch(request, 'agent', clientToken: 'test');
      expect(response.isError, isTrue);
      expect((response.error!.data as Map<String, dynamic>)['retryable'], false);
      verifyNever(
        () => mockGateway.executeQuery(
          any(),
          timeout: any(named: 'timeout'),
          database: any(named: 'database'),
        ),
      );
    });

    test('should return invalidParams when sql is missing', () async {
      const request = RpcRequest(
        jsonrpc: '2.0',
        method: 'sql.execute',
        id: 'req-1',
        params: <String, dynamic>{},
      );

      final response = await dispatcher.dispatch(request, 'agent-1');

      expect(response.isError, isTrue);
      expect(response.error!.code, equals(RpcErrorCode.invalidParams));
      final data = response.error!.data as Map<String, dynamic>;
      expect(data['reason'], equals('invalid_params'));
      expect(data['category'], equals('validation'));
      expect(data['technical_message'], equals('sql is required'));
    });

    test('should return invalidParams when params is not an object', () async {
      const request = RpcRequest(
        jsonrpc: '2.0',
        method: 'sql.execute',
        id: 'req-1',
        params: ['invalid'],
      );

      final response = await dispatcher.dispatch(request, 'agent-1');

      expect(response.isError, isTrue);
      expect(response.error!.code, equals(RpcErrorCode.invalidParams));
    });

    test('should validate sql.execute before authorizing', () async {
      when(
        () => mockFeatureFlags.enableClientTokenAuthorization,
      ).thenReturn(true);

      const request = RpcRequest(
        jsonrpc: '2.0',
        method: 'sql.execute',
        id: 'req-validate-first',
        params: {
          'sql': 'SELECT * FROM users WITH (TABLOCKX)',
        },
      );

      final response = await dispatcher.dispatch(
        request,
        'agent-1',
        clientToken: 'opaque-token',
      );

      expect(response.isError, isTrue);
      expect(response.error!.code, equals(RpcErrorCode.sqlValidationFailed));
      verifyNever(
        () => mockAuthorize(
          token: any(named: 'token'),
          sql: any(named: 'sql'),
          preparedSql: any(named: 'preparedSql'),
          requestDatabase: any(named: 'requestDatabase'),
          requestId: any(named: 'requestId'),
          method: any(named: 'method'),
        ),
      );
    });

    test('should execute sql.execute successfully', () async {
      const request = RpcRequest(
        jsonrpc: '2.0',
        method: 'sql.execute',
        id: 'req-1',
        params: {
          'sql': 'SELECT * FROM users',
        },
      );

      final queryResponse = QueryResponse(
        id: 'exec-1',
        requestId: 'req-1',
        agentId: 'agent-1',
        data: [
          {'id': 1, 'name': 'John'},
        ],
        timestamp: DateTime.now(),
      );

      when(
        () => mockGateway.executeQuery(
          any(),
          timeout: any(named: 'timeout'),
          database: any(named: 'database'),
        ),
      ).thenAnswer((_) async => Success(queryResponse));
      when(
        () => mockNormalizer.normalize(any()),
      ).thenAnswer((_) => queryResponse);

      final response = await dispatcher.dispatch(request, 'agent-1');

      expect(response.isSuccess, isTrue);
      expect(response.result, isNotNull);
      final result = response.result as Map<String, dynamic>;
      expect(result['sql_handling_mode'], 'managed');
      expect(result['max_rows_handling'], 'response_truncation');
      expect(result['rows'], isNotNull);
      expect(result['row_count'], equals(1));
    });

    test('should forward request database to authorization for sql.execute', () async {
      when(
        () => mockFeatureFlags.enableClientTokenAuthorization,
      ).thenReturn(true);
      when(
        () => mockAuthorize(
          token: any(named: 'token'),
          sql: any(named: 'sql'),
          preparedSql: any(named: 'preparedSql'),
          requestDatabase: any(named: 'requestDatabase'),
          requestId: any(named: 'requestId'),
          method: any(named: 'method'),
        ),
      ).thenAnswer((_) async => const Success(unit));

      const request = RpcRequest(
        jsonrpc: '2.0',
        method: 'sql.execute',
        id: 'req-db-auth',
        params: {
          'sql': 'SELECT * FROM users',
          'database': ' ERP_MAIN ',
        },
      );

      final queryResponse = QueryResponse(
        id: 'exec-1',
        requestId: 'req-db-auth',
        agentId: 'agent-1',
        data: const [
          {'id': 1},
        ],
        timestamp: DateTime.now(),
      );

      when(
        () => mockGateway.executeQuery(
          any(),
          timeout: any(named: 'timeout'),
          database: any(named: 'database'),
        ),
      ).thenAnswer((_) async => Success(queryResponse));
      when(
        () => mockNormalizer.normalize(any()),
      ).thenAnswer((_) => queryResponse);

      final response = await dispatcher.dispatch(
        request,
        'agent-1',
        clientToken: 'opaque-token',
      );

      expect(response.isSuccess, isTrue);
      verify(
        () => mockAuthorize(
          token: 'opaque-token',
          sql: 'SELECT * FROM users',
          preparedSql: any(named: 'preparedSql'),
          requestDatabase: ' ERP_MAIN ',
          requestId: 'req-db-auth',
          method: 'sql.execute',
        ),
      ).called(1);
    });

    test(
      'should bound sql.execute ODBC timeout when stage budgets flag is disabled',
      () async {
        when(() => mockFeatureFlags.enableSocketTimeoutByStage).thenReturn(false);

        Duration? capturedTimeout;
        when(
          () => mockGateway.executeQuery(
            any(),
            timeout: any(named: 'timeout'),
            database: any(named: 'database'),
          ),
        ).thenAnswer((invocation) async {
          const sym = Symbol('timeout');
          capturedTimeout = invocation.namedArguments.containsKey(sym)
              ? invocation.namedArguments[sym] as Duration?
              : null;
          return Success(
            QueryResponse(
              id: 'exec-bounded',
              requestId: 'req-bounded',
              agentId: 'agent-1',
              data: const [],
              timestamp: DateTime.now(),
            ),
          );
        });
        when(
          () => mockNormalizer.normalize(any()),
        ).thenAnswer((invocation) => invocation.positionalArguments[0] as QueryResponse);

        const request = RpcRequest(
          jsonrpc: '2.0',
          method: 'sql.execute',
          id: 'req-bounded',
          params: {
            'sql': 'SELECT 1',
          },
        );

        final response = await dispatcher.dispatch(request, 'agent-1');

        expect(response.isSuccess, isTrue);
        expect(capturedTimeout, isNotNull);
        expect(capturedTimeout!.inMilliseconds, greaterThan(0));
        expect(
          capturedTimeout!.inMilliseconds,
          lessThanOrEqualTo(RpcSqlBudgetConstants.defaultQueryStageBudget.inMilliseconds),
        );
      },
    );

    test(
      'should cap sql.execute ODBC timeout with options.timeout_ms when stage '
      'budgets are enabled',
      () async {
        when(
          () => mockFeatureFlags.enableSocketTimeoutByStage,
        ).thenReturn(true);

        Duration? capturedTimeout;
        when(
          () => mockGateway.executeQuery(
            any(),
            timeout: any(named: 'timeout'),
            database: any(named: 'database'),
          ),
        ).thenAnswer((invocation) async {
          const sym = Symbol('timeout');
          capturedTimeout = invocation.namedArguments.containsKey(sym)
              ? invocation.namedArguments[sym] as Duration?
              : null;
          return Success(
            QueryResponse(
              id: 'exec-timeout',
              requestId: 'req-timeout',
              agentId: 'agent-1',
              data: const [],
              timestamp: DateTime.now(),
            ),
          );
        });
        when(
          () => mockNormalizer.normalize(any()),
        ).thenAnswer((invocation) => invocation.positionalArguments[0] as QueryResponse);

        const request = RpcRequest(
          jsonrpc: '2.0',
          method: 'sql.execute',
          id: 'req-timeout',
          params: {
            'sql': 'SELECT 1',
            'options': {
              'timeout_ms': 8000,
            },
          },
        );

        final response = await dispatcher.dispatch(request, 'agent-1');

        expect(response.isSuccess, isTrue);
        expect(capturedTimeout, isNotNull);
        expect(capturedTimeout!.inMilliseconds, lessThanOrEqualTo(8000));
      },
    );

    test(
      'should return databaseConnectionFailed when gateway returns ConnectionFailure',
      () async {
        const request = RpcRequest(
          jsonrpc: '2.0',
          method: 'sql.execute',
          id: 'req-db-down',
          params: {
            'sql': 'SELECT 1',
          },
        );

        when(
          () => mockGateway.executeQuery(
            any(),
            timeout: any(named: 'timeout'),
            database: any(named: 'database'),
          ),
        ).thenAnswer(
          (_) async => Failure(
            domain.ConnectionFailure.withContext(
              message: 'Falha ao conectar no banco de dados',
              context: const {
                'connectionFailed': true,
                'reason': 'database_connection_failed',
              },
            ),
          ),
        );

        final response = await dispatcher.dispatch(request, 'agent-1');

        expect(response.isError, isTrue);
        expect(response.error!.code, equals(RpcErrorCode.databaseConnectionFailed));
        final data = response.error!.data as Map<String, dynamic>;
        expect(data['reason'], equals('database_connection_failed'));
        expect(data.containsKey('odbc_reason'), isFalse);
        expect(data['category'], equals('database'));
        expect(data['retryable'], isTrue);
      },
    );

    test('should return multi-result payload for sql.execute', () async {
      const request = RpcRequest(
        jsonrpc: '2.0',
        method: 'sql.execute',
        id: 'req-1',
        params: {
          'sql': 'SELECT 1; SELECT 2;',
          'options': {'multi_result': true},
        },
      );

      final queryResponse = QueryResponse(
        id: 'exec-1',
        requestId: 'req-1',
        agentId: 'agent-1',
        data: const [
          {'first_value': 1},
        ],
        timestamp: DateTime.now(),
        columnMetadata: const [
          {'name': 'first_value'},
        ],
        resultSets: const [
          QueryResultSet(
            index: 0,
            rows: [
              {'first_value': 1},
            ],
            rowCount: 1,
            columnMetadata: [
              {'name': 'first_value'},
            ],
          ),
          QueryResultSet(
            index: 1,
            rows: [
              {'second_value': 2},
            ],
            rowCount: 1,
            columnMetadata: [
              {'name': 'second_value'},
            ],
          ),
        ],
        items: const [
          QueryResponseItem.resultSet(
            index: 0,
            resultSet: QueryResultSet(
              index: 0,
              rows: [
                {'first_value': 1},
              ],
              rowCount: 1,
              columnMetadata: [
                {'name': 'first_value'},
              ],
            ),
          ),
          QueryResponseItem.rowCount(
            index: 1,
            rowCount: 3,
          ),
          QueryResponseItem.resultSet(
            index: 2,
            resultSet: QueryResultSet(
              index: 1,
              rows: [
                {'second_value': 2},
              ],
              rowCount: 1,
              columnMetadata: [
                {'name': 'second_value'},
              ],
            ),
          ),
        ],
      );

      when(
        () => mockGateway.executeQuery(
          any(),
          timeout: any(named: 'timeout'),
          database: any(named: 'database'),
        ),
      ).thenAnswer((_) async => Success(queryResponse));
      when(
        () => mockNormalizer.normalize(any()),
      ).thenAnswer((_) => queryResponse);

      final response = await dispatcher.dispatch(request, 'agent-1');

      expect(response.isSuccess, isTrue);
      final result = response.result as Map<String, dynamic>;
      expect(result['sql_handling_mode'], 'managed');
      expect(result['multi_result'], isTrue);
      expect(result['result_set_count'], 2);
      expect(result['item_count'], 3);
      expect(result['result_sets'] as List<dynamic>, hasLength(2));
      expect(result['items'] as List<dynamic>, hasLength(3));
    });

    test(
      'should include multi_result envelope keys when result sets are empty',
      () async {
        const request = RpcRequest(
          jsonrpc: '2.0',
          method: 'sql.execute',
          id: 'req-1',
          params: {
            'sql': 'SELECT 1 WHERE 1=0; SELECT 2 WHERE 1=0;',
            'options': {'multi_result': true},
          },
        );

        final queryResponse = QueryResponse(
          id: 'exec-1',
          requestId: 'req-1',
          agentId: 'agent-1',
          data: const <Map<String, dynamic>>[],
          timestamp: DateTime.now(),
        );

        when(
          () => mockGateway.executeQuery(
            any(),
            timeout: any(named: 'timeout'),
            database: any(named: 'database'),
          ),
        ).thenAnswer((_) async => Success(queryResponse));
        when(
          () => mockNormalizer.normalize(any()),
        ).thenAnswer((_) => queryResponse);

        final response = await dispatcher.dispatch(request, 'agent-1');

        expect(response.isSuccess, isTrue);
        final result = response.result as Map<String, dynamic>;
        expect(result['multi_result'], isTrue);
        expect(result['result_set_count'], 0);
        expect(result['item_count'], 0);
        expect(result['result_sets'], isA<List<dynamic>>());
        expect(result['items'], isA<List<dynamic>>());
        expect(result['result_sets'] as List<dynamic>, isEmpty);
        expect(result['items'] as List<dynamic>, isEmpty);
      },
    );

    test(
      'should truncate each result_set when multi_result respects max_rows',
      () async {
        const request = RpcRequest(
          jsonrpc: '2.0',
          method: 'sql.execute',
          id: 'req-1',
          params: {
            'sql': 'SELECT 1; SELECT 2;',
            'options': {'multi_result': true, 'max_rows': 1},
          },
        );

        const rs0 = QueryResultSet(
          index: 0,
          rows: [
            {'a': 0},
            {'a': 1},
            {'a': 2},
          ],
          rowCount: 3,
        );
        const rs1 = QueryResultSet(
          index: 1,
          rows: [
            {'b': 0},
            {'b': 1},
          ],
          rowCount: 2,
        );

        final queryResponse = QueryResponse(
          id: 'exec-1',
          requestId: 'req-1',
          agentId: 'agent-1',
          data: rs0.rows,
          timestamp: DateTime.now(),
          resultSets: [rs0, rs1],
          items: const [
            QueryResponseItem.resultSet(index: 0, resultSet: rs0),
            QueryResponseItem.resultSet(index: 1, resultSet: rs1),
          ],
        );

        when(
          () => mockGateway.executeQuery(
            any(),
            timeout: any(named: 'timeout'),
            database: any(named: 'database'),
          ),
        ).thenAnswer((_) async => Success(queryResponse));
        when(() => mockNormalizer.normalize(any())).thenAnswer(
          (invocation) => invocation.positionalArguments[0] as QueryResponse,
        );

        final response = await dispatcher.dispatch(
          request,
          'agent-1',
          limits: const TransportLimits(),
        );

        expect(response.isSuccess, isTrue);
        final result = response.result as Map<String, dynamic>;
        final sets = result['result_sets'] as List<dynamic>;
        expect((sets[0] as Map<String, dynamic>)['rows'], hasLength(1));
        expect((sets[1] as Map<String, dynamic>)['rows'], hasLength(1));
        expect(result['truncated'], isTrue);
      },
    );

    test(
      'should reject multi_result execution when named parameters are used',
      () async {
        const request = RpcRequest(
          jsonrpc: '2.0',
          method: 'sql.execute',
          id: 'req-1',
          params: {
            'sql': 'SELECT * FROM users WHERE id = :id; SELECT 2;',
            'params': {'id': 1},
            'options': {'multi_result': true},
          },
        );

        final response = await dispatcher.dispatch(request, 'agent-1');

        expect(response.isError, isTrue);
        expect(response.error!.code, RpcErrorCode.invalidParams);
        verifyNever(
          () => mockGateway.executeQuery(
            any(),
            timeout: any(named: 'timeout'),
            database: any(named: 'database'),
          ),
        );
      },
    );

    test(
      'should pass pagination to gateway and return pagination metadata',
      () async {
        const request = RpcRequest(
          jsonrpc: '2.0',
          method: 'sql.execute',
          id: 'req-1',
          params: {
            'sql': 'SELECT * FROM users ORDER BY id',
            'options': {'page': 2, 'page_size': 25},
          },
        );

        final queryResponse = QueryResponse(
          id: 'exec-1',
          requestId: 'req-1',
          agentId: 'agent-1',
          data: const [
            {'id': 26},
          ],
          timestamp: DateTime.now(),
          pagination: const QueryPaginationInfo(
            page: 2,
            pageSize: 25,
            returnedRows: 1,
            hasNextPage: true,
            hasPreviousPage: true,
          ),
        );

        when(
          () => mockGateway.executeQuery(
            any(),
            timeout: any(named: 'timeout'),
            database: any(named: 'database'),
          ),
        ).thenAnswer((_) async => Success(queryResponse));
        when(
          () => mockNormalizer.normalize(any()),
        ).thenAnswer((_) => queryResponse);

        final response = await dispatcher.dispatch(
          request,
          'agent-1',
          limits: const TransportLimits(maxRows: 100),
        );

        expect(response.isSuccess, isTrue);
        final captured =
            verify(
                  () => mockGateway.executeQuery(
                    captureAny(),
                    timeout: any(named: 'timeout'),
                    database: any(named: 'database'),
                  ),
                ).captured.single
                as QueryRequest;
        expect(captured.pagination, isNotNull);
        expect(captured.pagination!.page, 2);
        expect(captured.pagination!.pageSize, 25);

        final result = response.result as Map<String, dynamic>;
        expect(result['sql_handling_mode'], 'managed');
        expect(result['pagination'], isA<Map<String, dynamic>>());
        expect((result['pagination'] as Map<String, dynamic>)['page'], 2);
      },
    );

    test('should allow offset pagination without explicit order by', () async {
      const request = RpcRequest(
        jsonrpc: '2.0',
        method: 'sql.execute',
        id: 'req-1',
        params: {
          'sql': 'SELECT * FROM users',
          'options': {'page': 1, 'page_size': 25},
        },
      );

      final queryResponse = QueryResponse(
        id: 'exec-1',
        requestId: 'req-1',
        agentId: 'agent-1',
        data: const [
          {'id': 1},
        ],
        timestamp: DateTime.now(),
        pagination: const QueryPaginationInfo(
          page: 1,
          pageSize: 25,
          returnedRows: 1,
          hasNextPage: true,
          hasPreviousPage: false,
        ),
      );
      when(
        () => mockGateway.executeQuery(
          any(),
          timeout: any(named: 'timeout'),
          database: any(named: 'database'),
        ),
      ).thenAnswer((_) async => Success(queryResponse));
      when(
        () => mockNormalizer.normalize(any()),
      ).thenAnswer((_) => queryResponse);

      final response = await dispatcher.dispatch(request, 'agent-1');

      expect(response.isSuccess, isTrue);
      final captured =
          verify(
                () => mockGateway.executeQuery(
                  captureAny(),
                  timeout: any(named: 'timeout'),
                  database: any(named: 'database'),
                ),
              ).captured.single
              as QueryRequest;
      expect(captured.pagination, isNotNull);
      expect(captured.pagination!.orderBy, isEmpty);
    });

    test('should reject cursor pagination without explicit order by', () async {
      final response = await dispatcher.dispatch(
        const RpcRequest(
          jsonrpc: '2.0',
          method: 'sql.execute',
          id: 'req-1',
          params: {
            'sql': 'SELECT * FROM users',
            'options': {'cursor': 'YWJj'},
          },
        ),
        'agent-1',
      );

      expect(response.isError, isTrue);
      expect(response.error!.code, RpcErrorCode.invalidParams);
      final data = response.error!.data as Map<String, dynamic>;
      expect(
        data['technical_message'],
        'Paginated queries must declare an explicit ORDER BY clause',
      );
      verifyNever(
        () => mockGateway.executeQuery(
          any(),
          timeout: any(named: 'timeout'),
          database: any(named: 'database'),
        ),
      );
    });

    test(
      'should pass execution_mode preserve to gateway without managed pagination',
      () async {
        const request = RpcRequest(
          jsonrpc: '2.0',
          method: 'sql.execute',
          id: 'req-1',
          params: {
            'sql': 'SELECT * FROM users LIMIT 10',
            'options': {'execution_mode': 'preserve'},
          },
        );

        final queryResponse = QueryResponse(
          id: 'exec-1',
          requestId: 'req-1',
          agentId: 'agent-1',
          data: const [
            {'id': 1},
          ],
          timestamp: DateTime.now(),
        );

        when(
          () => mockGateway.executeQuery(
            any(),
            timeout: any(named: 'timeout'),
            database: any(named: 'database'),
          ),
        ).thenAnswer((_) async => Success(queryResponse));
        when(
          () => mockNormalizer.normalize(any()),
        ).thenAnswer((_) => queryResponse);

        final response = await dispatcher.dispatch(request, 'agent-1');

        expect(response.isSuccess, isTrue);
        final result = response.result as Map<String, dynamic>;
        expect(result['sql_handling_mode'], 'preserve');
        expect(result['max_rows_handling'], 'response_truncation');
        final captured =
            verify(
                  () => mockGateway.executeQuery(
                    captureAny(),
                    timeout: any(named: 'timeout'),
                    database: any(named: 'database'),
                  ),
                ).captured.single
                as QueryRequest;
        expect(captured.preserveSql, isTrue);
        expect(captured.sqlHandlingMode, SqlHandlingMode.preserve);
        expect(captured.pagination, isNull);
      },
    );

    test(
      'should reject execution_mode preserve combined with pagination options',
      () async {
        const request = RpcRequest(
          jsonrpc: '2.0',
          method: 'sql.execute',
          id: 'req-1',
          params: {
            'sql': 'SELECT * FROM users ORDER BY id',
            'options': {
              'execution_mode': 'preserve',
              'page': 1,
              'page_size': 25,
            },
          },
        );

        final response = await dispatcher.dispatch(request, 'agent-1');

        expect(response.isError, isTrue);
        expect(response.error!.code, RpcErrorCode.invalidParams);
        final data = response.error!.data as Map<String, dynamic>;
        expect(
          data['technical_message'],
          'execution_mode "preserve" cannot be combined with page, page_size, or cursor',
        );
        verifyNever(
          () => mockGateway.executeQuery(
            any(),
            timeout: any(named: 'timeout'),
            database: any(named: 'database'),
          ),
        );
      },
    );

    test('should accept deprecated preserve_sql alias', () async {
      const request = RpcRequest(
        jsonrpc: '2.0',
        method: 'sql.execute',
        id: 'req-1',
        params: {
          'sql': 'SELECT * FROM users LIMIT 10',
          'options': {'preserve_sql': true},
        },
      );

      final queryResponse = QueryResponse(
        id: 'exec-1',
        requestId: 'req-1',
        agentId: 'agent-1',
        data: const [
          {'id': 1},
        ],
        timestamp: DateTime.now(),
      );

      when(
        () => mockGateway.executeQuery(
          any(),
          timeout: any(named: 'timeout'),
          database: any(named: 'database'),
        ),
      ).thenAnswer((_) async => Success(queryResponse));
      when(
        () => mockNormalizer.normalize(any()),
      ).thenAnswer((_) => queryResponse);

      final response = await dispatcher.dispatch(request, 'agent-1');

      expect(response.isSuccess, isTrue);
      final captured =
          verify(
                () => mockGateway.executeQuery(
                  captureAny(),
                  timeout: any(named: 'timeout'),
                  database: any(named: 'database'),
                ),
              ).captured.single
              as QueryRequest;
      expect(captured.sqlHandlingMode, SqlHandlingMode.preserve);
    });

    test(
      'should decode cursor pagination and return next cursor metadata',
      () async {
        final paginationPlan = SqlValidator.validatePaginationQuery(
          'SELECT * FROM users ORDER BY id',
        ).getOrNull()!;
        final cursor = QueryPaginationCursor(
          page: 3,
          pageSize: 25,
          queryHash: paginationPlan.queryFingerprint,
          orderBy: paginationPlan.orderBy,
          lastRowValues: [50],
        ).toToken();
        final queryResponse = QueryResponse(
          id: 'exec-1',
          requestId: 'req-1',
          agentId: 'agent-1',
          data: const [
            {'id': 51},
          ],
          timestamp: DateTime.now(),
          pagination: const QueryPaginationInfo(
            page: 3,
            pageSize: 25,
            returnedRows: 1,
            hasNextPage: true,
            hasPreviousPage: true,
            currentCursor: 'cursor-current',
            nextCursor: 'cursor-next',
          ),
        );

        when(
          () => mockGateway.executeQuery(
            any(),
            timeout: any(named: 'timeout'),
            database: any(named: 'database'),
          ),
        ).thenAnswer((_) async => Success(queryResponse));
        when(
          () => mockNormalizer.normalize(any()),
        ).thenAnswer((_) => queryResponse);

        final response = await dispatcher.dispatch(
          RpcRequest(
            jsonrpc: '2.0',
            method: 'sql.execute',
            id: 'req-1',
            params: {
              'sql': 'SELECT * FROM users ORDER BY id',
              'options': {'cursor': cursor},
            },
          ),
          'agent-1',
        );

        expect(response.isSuccess, isTrue);
        final captured =
            verify(
                  () => mockGateway.executeQuery(
                    captureAny(),
                    timeout: any(named: 'timeout'),
                    database: any(named: 'database'),
                  ),
                ).captured.single
                as QueryRequest;
        expect(captured.pagination, isNotNull);
        expect(captured.pagination!.cursor, cursor);
        expect(captured.pagination!.usesStableCursor, isTrue);
        expect(captured.pagination!.lastRowValues, [50]);
        final result = response.result as Map<String, dynamic>;
        expect(
          (result['pagination'] as Map<String, dynamic>)['next_cursor'],
          'cursor-next',
        );
      },
    );

    test(
      'should stream from DB when enableSocketStreamingFromDb and SELECT without params',
      () async {
        when(
          () => mockFeatureFlags.enableSocketStreamingChunks,
        ).thenReturn(true);
        when(
          () => mockFeatureFlags.enableSocketStreamingFromDb,
        ).thenReturn(true);

        final mockConfigRepo = MockAgentConfigRepository();
        final config = Config(
          id: 'cfg-1',
          driverName: 'SQL Server',
          odbcDriverName: 'ODBC Driver 17',
          connectionString: 'DSN=Test',
          username: 'u',
          databaseName: 'db',
          host: 'localhost',
          port: 1433,
          createdAt: DateTime.now(),
          updatedAt: DateTime.now(),
        );
        _stubAgentConfigRepository(mockConfigRepo, config);

        when(
          () => mockStreamingGateway.executeQueryStream(
            any(),
            any(),
            any(),
            fetchSize: any(named: 'fetchSize'),
            chunkSizeBytes: any(named: 'chunkSizeBytes'),
            executionId: any(named: 'executionId'),
            queryTimeout: any(named: 'queryTimeout'),
            cancellationToken: any(named: 'cancellationToken'),
            cancellationReasonProvider: any(named: 'cancellationReasonProvider'),
          ),
        ).thenAnswer((invocation) async {
          final onChunk = invocation.positionalArguments[2] as Future<void> Function(List<Map<String, dynamic>>);
          await onChunk([
            {'id': 1, 'name': 'a'},
            {'id': 2, 'name': 'b'},
          ]);
          await onChunk([
            {'id': 3, 'name': 'c'},
          ]);
          return const Success(unit);
        });
        final metrics = MetricsCollector();

        dispatcher = RpcMethodDispatcher(
          streamingConnectionStringCache: rpcTestStreamingConnectionStringCache(),
          databaseGateway: mockGateway,
          healthService: _testHealthService(mockGateway),
          normalizerService: mockNormalizer,
          uuid: const Uuid(),
          authorizeSqlOperation: mockAuthorize,
          getClientTokenPolicy: mockGetClientTokenPolicy,
          getPolicyRateLimiter: _testDisabledGetPolicyRateLimiter,
          featureFlags: mockFeatureFlags,
          configRepository: mockConfigRepo,
          dispatchMetrics: RpcDispatchMetricsCollector(metrics),
          streamingGateway: mockStreamingGateway,
        );

        const request = RpcRequest(
          jsonrpc: '2.0',
          method: 'sql.execute',
          id: 'req-1',
          params: {'sql': 'SELECT * FROM users'},
        );

        final mockEmitter = MockRpcStreamEmitter();
        when(() => mockEmitter.emitChunk(any())).thenAnswer((_) async => true);
        when(() => mockEmitter.emitComplete(any())).thenAnswer((_) async => StreamCompletion.sent);
        final response = await dispatcher.dispatch(
          request,
          'agent-1',
          streamEmitter: mockEmitter,
        );

        expect(response.isSuccess, isTrue);
        final result = response.result as Map<String, dynamic>;
        expect(result['stream_id'], isNotNull);
        expect(result['rows'], isEmpty);
        expect(result['row_count'], equals(0));

        verify(() => mockEmitter.emitChunk(any())).called(2);
        verify(() => mockEmitter.emitComplete(any())).called(1);
        verifyNever(
          () => mockGateway.executeQuery(
            any(),
            timeout: any(named: 'timeout'),
            database: any(named: 'database'),
          ),
        );
      },
    );

    test(
      'should materialize explicitly bounded sql.execute when DB streaming is enabled',
      () async {
        when(
          () => mockFeatureFlags.enableSocketStreamingChunks,
        ).thenReturn(true);
        when(
          () => mockFeatureFlags.enableSocketStreamingFromDb,
        ).thenReturn(true);

        final mockConfigRepo = MockAgentConfigRepository();
        final config = Config(
          id: 'cfg-bounded-query',
          driverName: 'SQL Server',
          odbcDriverName: 'ODBC Driver 17',
          connectionString: 'DSN=Test',
          username: 'u',
          databaseName: 'db',
          host: 'localhost',
          port: 1433,
          createdAt: DateTime.now(),
          updatedAt: DateTime.now(),
        );
        _stubAgentConfigRepository(mockConfigRepo, config);
        when(
          () => mockGateway.executeQuery(
            any(),
            timeout: any(named: 'timeout'),
            database: any(named: 'database'),
          ),
        ).thenAnswer(
          (_) async => Success(
            QueryResponse(
              id: 'exec-bounded-query',
              requestId: 'req-codcliente-001',
              agentId: 'agent-1',
              data: const [
                {'CodCliente': 1},
              ],
              timestamp: DateTime.now(),
            ),
          ),
        );

        dispatcher = RpcMethodDispatcher(
          streamingConnectionStringCache: rpcTestStreamingConnectionStringCache(),
          databaseGateway: mockGateway,
          healthService: _testHealthService(mockGateway),
          normalizerService: mockNormalizer,
          uuid: const Uuid(),
          authorizeSqlOperation: mockAuthorize,
          getClientTokenPolicy: mockGetClientTokenPolicy,
          getPolicyRateLimiter: _testDisabledGetPolicyRateLimiter,
          featureFlags: mockFeatureFlags,
          configRepository: mockConfigRepo,
          streamingGateway: mockStreamingGateway,
        );

        const request = RpcRequest(
          jsonrpc: '2.0',
          method: 'sql.execute',
          id: 'req-codcliente-001',
          params: {
            'sql': 'SELECT TOP 1 * FROM Cliente ORDER BY CodCliente',
            'options': {
              'timeout_ms': 20000,
              'max_rows': 1,
            },
          },
        );

        final response = await dispatcher.dispatch(
          request,
          'agent-1',
          streamEmitter: _stubRpcStreamEmitter(),
        );

        expect(response.isSuccess, isTrue);
        final result = response.result as Map<String, dynamic>;
        expect(result['rows'], [
          {'CodCliente': 1},
        ]);
        expect(result['row_count'], 1);
        expect(result['effective_max_rows'], 1);
        verify(
          () => mockGateway.executeQuery(
            any(),
            timeout: any(named: 'timeout'),
            database: any(named: 'database'),
          ),
        ).called(1);
        verifyNever(
          () => mockStreamingGateway.executeQueryStream(
            any(),
            any(),
            any(),
            fetchSize: any(named: 'fetchSize'),
            chunkSizeBytes: any(named: 'chunkSizeBytes'),
            executionId: any(named: 'executionId'),
            queryTimeout: any(named: 'queryTimeout'),
            cancellationToken: any(named: 'cancellationToken'),
            cancellationReasonProvider: any(named: 'cancellationReasonProvider'),
          ),
        );
      },
    );

    test(
      'should cap DB streaming timeout with options.timeout_ms',
      () async {
        when(
          () => mockFeatureFlags.enableSocketStreamingChunks,
        ).thenReturn(true);
        when(
          () => mockFeatureFlags.enableSocketStreamingFromDb,
        ).thenReturn(true);

        final mockConfigRepo = MockAgentConfigRepository();
        final config = Config(
          id: 'cfg-1',
          driverName: 'SQL Server',
          odbcDriverName: 'ODBC Driver 17',
          connectionString: 'DSN=Test',
          username: 'u',
          databaseName: 'db',
          host: 'localhost',
          port: 1433,
          createdAt: DateTime.now(),
          updatedAt: DateTime.now(),
        );
        _stubAgentConfigRepository(mockConfigRepo, config);

        Duration? capturedTimeout;
        when(
          () => mockStreamingGateway.executeQueryStream(
            any(),
            any(),
            any(),
            fetchSize: any(named: 'fetchSize'),
            chunkSizeBytes: any(named: 'chunkSizeBytes'),
            executionId: any(named: 'executionId'),
            queryTimeout: any(named: 'queryTimeout'),
            cancellationToken: any(named: 'cancellationToken'),
            cancellationReasonProvider: any(named: 'cancellationReasonProvider'),
          ),
        ).thenAnswer((invocation) async {
          const timeoutSymbol = Symbol('queryTimeout');
          capturedTimeout = invocation.namedArguments[timeoutSymbol] as Duration?;
          return const Success(unit);
        });

        dispatcher = RpcMethodDispatcher(
          streamingConnectionStringCache: rpcTestStreamingConnectionStringCache(),
          databaseGateway: mockGateway,
          healthService: _testHealthService(mockGateway),
          normalizerService: mockNormalizer,
          uuid: const Uuid(),
          authorizeSqlOperation: mockAuthorize,
          getClientTokenPolicy: mockGetClientTokenPolicy,
          getPolicyRateLimiter: _testDisabledGetPolicyRateLimiter,
          featureFlags: mockFeatureFlags,
          configRepository: mockConfigRepo,
          streamingGateway: mockStreamingGateway,
        );

        const request = RpcRequest(
          jsonrpc: '2.0',
          method: 'sql.execute',
          id: 'req-stream-timeout',
          params: {
            'sql': 'SELECT * FROM users',
            'options': {'timeout_ms': 5000},
          },
        );

        final mockEmitter = MockRpcStreamEmitter();
        when(() => mockEmitter.emitChunk(any())).thenAnswer((_) async => true);
        when(() => mockEmitter.emitComplete(any())).thenAnswer((_) async => StreamCompletion.sent);

        final response = await dispatcher.dispatch(
          request,
          'agent-1',
          streamEmitter: mockEmitter,
        );

        expect(response.isSuccess, isTrue);
        expect(capturedTimeout, isNotNull);
        expect(capturedTimeout!.inMilliseconds, lessThanOrEqualTo(5000));
      },
    );

    test(
      'should use DB streaming for explicit prefer_db_streaming when chunk streaming is disabled',
      () async {
        when(() => mockFeatureFlags.enableSocketStreamingChunks).thenReturn(false);
        when(() => mockFeatureFlags.enableSocketStreamingFromDb).thenReturn(true);

        final mockConfigRepo = MockAgentConfigRepository();
        final config = Config(
          id: 'cfg-explicit-stream',
          driverName: 'SQL Server',
          odbcDriverName: 'ODBC Driver 17',
          connectionString: 'DSN=Test',
          username: 'u',
          databaseName: 'db',
          host: 'localhost',
          port: 1433,
          createdAt: DateTime.now(),
          updatedAt: DateTime.now(),
        );
        _stubAgentConfigRepository(mockConfigRepo, config);
        when(
          () => mockStreamingGateway.executeQueryStream(
            any(),
            any(),
            any(),
            fetchSize: any(named: 'fetchSize'),
            chunkSizeBytes: any(named: 'chunkSizeBytes'),
            executionId: any(named: 'executionId'),
            queryTimeout: any(named: 'queryTimeout'),
            cancellationToken: any(named: 'cancellationToken'),
            cancellationReasonProvider: any(named: 'cancellationReasonProvider'),
          ),
        ).thenAnswer((invocation) async {
          final onChunk = invocation.positionalArguments[2] as Future<void> Function(List<Map<String, dynamic>>);
          await onChunk([
            {'id': 1},
          ]);
          return const Success(unit);
        });
        final metrics = MetricsCollector();

        dispatcher = RpcMethodDispatcher(
          streamingConnectionStringCache: rpcTestStreamingConnectionStringCache(),
          databaseGateway: mockGateway,
          healthService: _testHealthService(mockGateway),
          normalizerService: mockNormalizer,
          uuid: const Uuid(),
          authorizeSqlOperation: mockAuthorize,
          getClientTokenPolicy: mockGetClientTokenPolicy,
          getPolicyRateLimiter: _testDisabledGetPolicyRateLimiter,
          featureFlags: mockFeatureFlags,
          configRepository: mockConfigRepo,
          dispatchMetrics: RpcDispatchMetricsCollector(metrics),
          streamingGateway: mockStreamingGateway,
        );

        const request = RpcRequest(
          jsonrpc: '2.0',
          method: 'sql.execute',
          id: 'req-explicit-db-stream',
          params: {
            'sql': 'SELECT * FROM users',
            'options': {'prefer_db_streaming': true, 'max_rows': 10},
          },
        );
        final emitter = _stubRpcStreamEmitter();

        final response = await dispatcher.dispatch(
          request,
          'agent-1',
          negotiatedExtensions: const {'streamingResults': true},
          streamEmitter: emitter,
        );

        expect(response.isSuccess, isTrue);
        final result = response.result as Map<String, dynamic>;
        expect(result['effective_max_rows'], 10);
        expect(metrics.getSnapshot()['rpc_sql_execute_prefer_db_streaming_response'], 1);
        verify(
          () => mockStreamingGateway.executeQueryStream(
            any(),
            any(),
            any(),
            fetchSize: any(named: 'fetchSize'),
            chunkSizeBytes: any(named: 'chunkSizeBytes'),
            executionId: any(named: 'executionId'),
            queryTimeout: any(named: 'queryTimeout'),
            cancellationToken: any(named: 'cancellationToken'),
            cancellationReasonProvider: any(named: 'cancellationReasonProvider'),
          ),
        ).called(1);
        verifyNever(
          () => mockGateway.executeQuery(
            any(),
            timeout: any(named: 'timeout'),
            database: any(named: 'database'),
          ),
        );
      },
    );

    test(
      'should fall back to materialized execution when preferred DB streaming direct limiter is saturated',
      () async {
        when(() => mockFeatureFlags.enableSocketStreamingChunks).thenReturn(false);
        when(() => mockFeatureFlags.enableSocketStreamingFromDb).thenReturn(true);
        when(mockStreamingGateway.getStreamingDiagnostics).thenReturn(
          const {
            'enabled': true,
            'active_streams': 1,
            'direct_limiter_saturated': true,
          },
        );
        final mockConfigRepo = MockAgentConfigRepository();
        final metrics = MetricsCollector();
        when(
          () => mockGateway.executeQuery(
            any(),
            timeout: any(named: 'timeout'),
            database: any(named: 'database'),
          ),
        ).thenAnswer(
          (_) async => Success(
            QueryResponse(
              id: 'exec-materialized',
              requestId: 'req-prefer-saturated',
              agentId: 'agent-1',
              data: const [
                {'id': 1},
              ],
              timestamp: DateTime.now(),
            ),
          ),
        );
        when(() => mockNormalizer.normalize(any())).thenAnswer(
          (invocation) => invocation.positionalArguments[0] as QueryResponse,
        );

        dispatcher = RpcMethodDispatcher(
          streamingConnectionStringCache: rpcTestStreamingConnectionStringCache(),
          databaseGateway: mockGateway,
          healthService: _testHealthService(mockGateway),
          normalizerService: mockNormalizer,
          uuid: const Uuid(),
          authorizeSqlOperation: mockAuthorize,
          getClientTokenPolicy: mockGetClientTokenPolicy,
          getPolicyRateLimiter: _testDisabledGetPolicyRateLimiter,
          featureFlags: mockFeatureFlags,
          configRepository: mockConfigRepo,
          dispatchMetrics: RpcDispatchMetricsCollector(metrics),
          streamingGateway: mockStreamingGateway,
        );

        const request = RpcRequest(
          jsonrpc: '2.0',
          method: 'sql.execute',
          id: 'req-prefer-saturated',
          params: {
            'sql': 'SELECT * FROM users',
            'options': {
              'prefer_db_streaming': true,
              'max_rows': 100,
            },
          },
        );

        final response = await dispatcher.dispatch(
          request,
          'agent-1',
          negotiatedExtensions: const {'streamingResults': true},
          streamEmitter: _stubRpcStreamEmitter(),
        );

        expect(response.isSuccess, isTrue);
        expect(
          metrics.getSnapshot()['rpc_sql_execute_db_streaming_skip_reasons'],
          containsPair('direct_limiter_saturated_prefer_fallback', 1),
        );
        verifyNever(
          () => mockStreamingGateway.executeQueryStream(
            any(),
            any(),
            any(),
            fetchSize: any(named: 'fetchSize'),
            chunkSizeBytes: any(named: 'chunkSizeBytes'),
            executionId: any(named: 'executionId'),
            queryTimeout: any(named: 'queryTimeout'),
            cancellationToken: any(named: 'cancellationToken'),
            cancellationReasonProvider: any(named: 'cancellationReasonProvider'),
          ),
        );
        verify(
          () => mockGateway.executeQuery(
            any(),
            timeout: any(named: 'timeout'),
            database: any(named: 'database'),
          ),
        ).called(1);
      },
    );

    test(
      'should use DB streaming for allowlisted table when chunk streaming is disabled',
      () async {
        dotenv.loadFromString(envString: 'DB_STREAMING_AUTO_TABLE_ALLOWLIST=public.users');
        addTearDown(dotenv.clean);
        when(() => mockFeatureFlags.enableSocketStreamingChunks).thenReturn(false);
        when(() => mockFeatureFlags.enableSocketStreamingFromDb).thenReturn(true);

        final mockConfigRepo = MockAgentConfigRepository();
        final config = Config(
          id: 'cfg-allowlist-stream',
          driverName: 'SQL Server',
          odbcDriverName: 'ODBC Driver 17',
          connectionString: 'DSN=Test',
          username: 'u',
          databaseName: 'db',
          host: 'localhost',
          port: 1433,
          createdAt: DateTime.now(),
          updatedAt: DateTime.now(),
        );
        _stubAgentConfigRepository(mockConfigRepo, config);
        final metrics = MetricsCollector();

        dispatcher = RpcMethodDispatcher(
          streamingConnectionStringCache: rpcTestStreamingConnectionStringCache(),
          databaseGateway: mockGateway,
          healthService: _testHealthService(mockGateway),
          normalizerService: mockNormalizer,
          uuid: const Uuid(),
          authorizeSqlOperation: mockAuthorize,
          getClientTokenPolicy: mockGetClientTokenPolicy,
          getPolicyRateLimiter: _testDisabledGetPolicyRateLimiter,
          featureFlags: mockFeatureFlags,
          configRepository: mockConfigRepo,
          dispatchMetrics: RpcDispatchMetricsCollector(metrics),
          streamingGateway: mockStreamingGateway,
        );

        const request = RpcRequest(
          jsonrpc: '2.0',
          method: 'sql.execute',
          id: 'req-allowlist-db-stream',
          params: {
            'sql': 'SELECT * FROM public.users',
            'options': {
              // Above streaming row threshold but below materialized cap so allowlist
              // auto-policy applies instead of auto-prefer DB streaming.
              'max_rows': 1000,
            },
          },
        );

        final response = await dispatcher.dispatch(
          request,
          'agent-1',
          negotiatedExtensions: const {'streamingResults': true},
          streamEmitter: _stubRpcStreamEmitter(),
        );

        expect(response.isSuccess, isTrue);
        final snapshot = metrics.getSnapshot();
        expect(snapshot['rpc_sql_execute_streaming_from_db_response'], 1);
        expect(snapshot['rpc_sql_execute_auto_streaming_from_db_response'], 1);
        expect(snapshot['rpc_sql_execute_allowlist_db_streaming_response'], 1);
        verify(
          () => mockStreamingGateway.executeQueryStream(
            any(),
            any(),
            any(),
            fetchSize: any(named: 'fetchSize'),
            chunkSizeBytes: any(named: 'chunkSizeBytes'),
            executionId: any(named: 'executionId'),
            queryTimeout: any(named: 'queryTimeout'),
            cancellationToken: any(named: 'cancellationToken'),
            cancellationReasonProvider: any(named: 'cancellationReasonProvider'),
          ),
        ).called(1);
        verifyNever(
          () => mockGateway.executeQuery(
            any(),
            timeout: any(named: 'timeout'),
            database: any(named: 'database'),
          ),
        );
      },
    );

    test(
      'should reparse DB streaming allowlist when env value changes inside cache ttl',
      () async {
        dotenv.loadFromString(envString: 'DB_STREAMING_AUTO_TABLE_ALLOWLIST=orders');
        addTearDown(dotenv.clean);
        when(() => mockFeatureFlags.enableSocketStreamingChunks).thenReturn(false);
        when(() => mockFeatureFlags.enableSocketStreamingFromDb).thenReturn(true);

        final mockConfigRepo = MockAgentConfigRepository();
        final config = Config(
          id: 'cfg-allowlist-cache',
          driverName: 'SQL Server',
          odbcDriverName: 'ODBC Driver 17',
          connectionString: 'DSN=Test',
          username: 'u',
          databaseName: 'db',
          host: 'localhost',
          port: 1433,
          createdAt: DateTime.now(),
          updatedAt: DateTime.now(),
        );
        _stubAgentConfigRepository(mockConfigRepo, config);
        final metrics = MetricsCollector();

        dispatcher = RpcMethodDispatcher(
          streamingConnectionStringCache: rpcTestStreamingConnectionStringCache(),
          databaseGateway: mockGateway,
          healthService: _testHealthService(mockGateway),
          normalizerService: mockNormalizer,
          uuid: const Uuid(),
          authorizeSqlOperation: mockAuthorize,
          getClientTokenPolicy: mockGetClientTokenPolicy,
          getPolicyRateLimiter: _testDisabledGetPolicyRateLimiter,
          featureFlags: mockFeatureFlags,
          configRepository: mockConfigRepo,
          dispatchMetrics: RpcDispatchMetricsCollector(metrics),
          streamingGateway: mockStreamingGateway,
        );

        const firstRequest = RpcRequest(
          jsonrpc: '2.0',
          method: 'sql.execute',
          id: 'req-allowlist-cache-1',
          params: {
            'sql': 'SELECT * FROM orders',
            'options': {'max_rows': 1000},
          },
        );
        final firstResponse = await dispatcher.dispatch(
          firstRequest,
          'agent-1',
          negotiatedExtensions: const {'streamingResults': true},
          streamEmitter: _stubRpcStreamEmitter(),
        );
        dotenv.loadFromString(envString: 'DB_STREAMING_AUTO_TABLE_ALLOWLIST=*');

        const secondRequest = RpcRequest(
          jsonrpc: '2.0',
          method: 'sql.execute',
          id: 'req-allowlist-cache-2',
          params: {
            'sql': 'SELECT * FROM invoices',
            'options': {'max_rows': 1000},
          },
        );
        final secondResponse = await dispatcher.dispatch(
          secondRequest,
          'agent-1',
          negotiatedExtensions: const {'streamingResults': true},
          streamEmitter: _stubRpcStreamEmitter(),
        );

        expect(firstResponse.isSuccess, isTrue);
        expect(secondResponse.isSuccess, isTrue);
        expect(metrics.getSnapshot()['rpc_sql_execute_allowlist_db_streaming_response'], 2);
        verify(
          () => mockStreamingGateway.executeQueryStream(
            any(),
            any(),
            any(),
            fetchSize: any(named: 'fetchSize'),
            chunkSizeBytes: any(named: 'chunkSizeBytes'),
            executionId: any(named: 'executionId'),
            queryTimeout: any(named: 'queryTimeout'),
            cancellationToken: any(named: 'cancellationToken'),
            cancellationReasonProvider: any(named: 'cancellationReasonProvider'),
          ),
        ).called(2);
      },
    );

    test(
      'should not auto stream complex allowlisted join without explicit preference',
      () async {
        dotenv.loadFromString(envString: 'DB_STREAMING_AUTO_TABLE_ALLOWLIST=users');
        addTearDown(dotenv.clean);
        when(() => mockFeatureFlags.enableSocketStreamingChunks).thenReturn(false);
        when(() => mockFeatureFlags.enableSocketStreamingFromDb).thenReturn(true);
        when(
          () => mockGateway.executeQuery(
            any(),
            timeout: any(named: 'timeout'),
            database: any(named: 'database'),
          ),
        ).thenAnswer(
          (_) async => Success(
            QueryResponse(
              id: 'exec-join-materialized',
              requestId: 'req-join-allowlist',
              agentId: 'agent-1',
              data: const [
                {'id': 1},
              ],
              timestamp: DateTime.now(),
            ),
          ),
        );
        when(() => mockNormalizer.normalize(any())).thenAnswer(
          (invocation) => invocation.positionalArguments[0] as QueryResponse,
        );

        dispatcher = RpcMethodDispatcher(
          streamingConnectionStringCache: rpcTestStreamingConnectionStringCache(),
          databaseGateway: mockGateway,
          healthService: _testHealthService(mockGateway),
          normalizerService: mockNormalizer,
          uuid: const Uuid(),
          authorizeSqlOperation: mockAuthorize,
          getClientTokenPolicy: mockGetClientTokenPolicy,
          getPolicyRateLimiter: _testDisabledGetPolicyRateLimiter,
          featureFlags: mockFeatureFlags,
          dispatchMetrics: RpcDispatchMetricsCollector(MetricsCollector()),
          streamingGateway: mockStreamingGateway,
        );

        const request = RpcRequest(
          jsonrpc: '2.0',
          method: 'sql.execute',
          id: 'req-join-allowlist',
          params: {
            'sql': 'SELECT users.id FROM users JOIN orders ON orders.user_id = users.id',
            'options': {'max_rows': 100},
          },
        );

        final response = await dispatcher.dispatch(
          request,
          'agent-1',
          negotiatedExtensions: const {'streamingResults': true},
          streamEmitter: _stubRpcStreamEmitter(),
        );

        expect(response.isSuccess, isTrue);
        verifyNever(
          () => mockStreamingGateway.executeQueryStream(
            any(),
            any(),
            any(),
            fetchSize: any(named: 'fetchSize'),
            chunkSizeBytes: any(named: 'chunkSizeBytes'),
            executionId: any(named: 'executionId'),
            queryTimeout: any(named: 'queryTimeout'),
            cancellationToken: any(named: 'cancellationToken'),
            cancellationReasonProvider: any(named: 'cancellationReasonProvider'),
          ),
        );
        verify(
          () => mockGateway.executeQuery(
            any(),
            timeout: any(named: 'timeout'),
            database: any(named: 'database'),
          ),
        ).called(1);
      },
    );

    test(
      'should skip DB streaming when negotiated extensions do not support streaming chunks',
      () async {
        when(
          () => mockFeatureFlags.enableSocketStreamingChunks,
        ).thenReturn(true);
        when(
          () => mockFeatureFlags.enableSocketStreamingFromDb,
        ).thenReturn(true);

        final queryResponse = QueryResponse(
          id: 'exec-1',
          requestId: 'req-1',
          agentId: 'agent-1',
          data: const [
            {'id': 1},
          ],
          timestamp: DateTime.now(),
        );
        when(
          () => mockGateway.executeQuery(
            any(),
            timeout: any(named: 'timeout'),
            database: any(named: 'database'),
          ),
        ).thenAnswer((_) async => Success(queryResponse));
        when(() => mockNormalizer.normalize(any())).thenAnswer(
          (invocation) => invocation.positionalArguments[0] as QueryResponse,
        );

        const request = RpcRequest(
          jsonrpc: '2.0',
          method: 'sql.execute',
          id: 'req-stream-negotiation',
          params: {'sql': 'SELECT * FROM users'},
        );

        final response = await dispatcher.dispatch(
          request,
          'agent-1',
          negotiatedExtensions: const {'streamingResults': false},
          streamEmitter: _stubRpcStreamEmitter(),
        );

        expect(response.isSuccess, isTrue);
        verifyNever(
          () => mockStreamingGateway.executeQueryStream(
            any(),
            any(),
            any(),
            fetchSize: any(named: 'fetchSize'),
            chunkSizeBytes: any(named: 'chunkSizeBytes'),
            executionId: any(named: 'executionId'),
            queryTimeout: any(named: 'queryTimeout'),
            cancellationToken: any(named: 'cancellationToken'),
            cancellationReasonProvider: any(named: 'cancellationReasonProvider'),
          ),
        );
        verify(
          () => mockGateway.executeQuery(
            any(),
            timeout: any(named: 'timeout'),
            database: any(named: 'database'),
          ),
        ).called(1);
      },
    );

    test(
      'should return resultTooLarge when DB streaming emitter rejects chunks',
      () async {
        when(
          () => mockFeatureFlags.enableSocketStreamingChunks,
        ).thenReturn(true);
        when(
          () => mockFeatureFlags.enableSocketStreamingFromDb,
        ).thenReturn(true);

        final mockConfigRepo = MockAgentConfigRepository();
        final config = Config(
          id: 'cfg-1',
          driverName: 'SQL Server',
          odbcDriverName: 'ODBC Driver 17',
          connectionString: 'DSN=Test',
          username: 'u',
          databaseName: 'db',
          host: 'localhost',
          port: 1433,
          createdAt: DateTime.now(),
          updatedAt: DateTime.now(),
        );
        _stubAgentConfigRepository(mockConfigRepo, config);

        when(
          () => mockStreamingGateway.executeQueryStream(
            any(),
            any(),
            any(),
            fetchSize: any(named: 'fetchSize'),
            chunkSizeBytes: any(named: 'chunkSizeBytes'),
            executionId: any(named: 'executionId'),
            queryTimeout: any(named: 'queryTimeout'),
            cancellationToken: any(named: 'cancellationToken'),
            cancellationReasonProvider: any(named: 'cancellationReasonProvider'),
          ),
        ).thenAnswer((invocation) async {
          final onChunk = invocation.positionalArguments[2] as Future<void> Function(List<Map<String, dynamic>>);
          await onChunk([
            {'id': 1, 'name': 'a'},
          ]);
          return const Success(unit);
        });

        dispatcher = RpcMethodDispatcher(
          streamingConnectionStringCache: rpcTestStreamingConnectionStringCache(),
          databaseGateway: mockGateway,
          healthService: _testHealthService(mockGateway),
          normalizerService: mockNormalizer,
          uuid: const Uuid(),
          authorizeSqlOperation: mockAuthorize,
          getClientTokenPolicy: mockGetClientTokenPolicy,
          getPolicyRateLimiter: _testDisabledGetPolicyRateLimiter,
          featureFlags: mockFeatureFlags,
          configRepository: mockConfigRepo,
          streamingGateway: mockStreamingGateway,
        );

        const request = RpcRequest(
          jsonrpc: '2.0',
          method: 'sql.execute',
          id: 'req-stream-overflow',
          params: {'sql': 'SELECT * FROM users'},
        );

        final mockEmitter = MockRpcStreamEmitter();
        when(() => mockEmitter.emitChunk(any())).thenAnswer((_) async => false);
        when(() => mockEmitter.emitComplete(any())).thenAnswer((_) async => StreamCompletion.sent);

        final response = await dispatcher.dispatch(
          request,
          'agent-1',
          streamEmitter: mockEmitter,
        );

        expect(response.isError, isTrue);
        expect(response.error!.code, RpcErrorCode.resultTooLarge);
        verify(
          () => mockStreamingGateway.cancelActiveStream(
            executionId: any(named: 'executionId'),
            reason: StreamingCancelReason.backpressureOverflow,
          ),
        ).called(1);
      },
    );

    test(
      'should skip DB streaming path when paginated request is provided',
      () async {
        when(
          () => mockFeatureFlags.enableSocketStreamingChunks,
        ).thenReturn(true);
        when(
          () => mockFeatureFlags.enableSocketStreamingFromDb,
        ).thenReturn(true);

        final mockConfigRepo = MockAgentConfigRepository();
        final config = Config(
          id: 'cfg-1',
          driverName: 'SQL Server',
          odbcDriverName: 'ODBC Driver 17',
          connectionString: 'DSN=Test',
          username: 'u',
          databaseName: 'db',
          host: 'localhost',
          port: 1433,
          createdAt: DateTime.now(),
          updatedAt: DateTime.now(),
        );
        _stubAgentConfigRepository(mockConfigRepo, config);

        dispatcher = RpcMethodDispatcher(
          streamingConnectionStringCache: rpcTestStreamingConnectionStringCache(),
          databaseGateway: mockGateway,
          healthService: _testHealthService(mockGateway),
          normalizerService: mockNormalizer,
          uuid: const Uuid(),
          authorizeSqlOperation: mockAuthorize,
          getClientTokenPolicy: mockGetClientTokenPolicy,
          getPolicyRateLimiter: _testDisabledGetPolicyRateLimiter,
          featureFlags: mockFeatureFlags,
          configRepository: mockConfigRepo,
          streamingGateway: mockStreamingGateway,
        );

        final queryResponse = QueryResponse(
          id: 'exec-1',
          requestId: 'req-1',
          agentId: 'agent-1',
          data: const [
            {'id': 1},
          ],
          timestamp: DateTime.now(),
          pagination: const QueryPaginationInfo(
            page: 1,
            pageSize: 50,
            returnedRows: 1,
            hasNextPage: false,
            hasPreviousPage: false,
          ),
        );
        when(
          () => mockGateway.executeQuery(
            any(),
            timeout: any(named: 'timeout'),
            database: any(named: 'database'),
          ),
        ).thenAnswer((_) async => Success(queryResponse));
        when(
          () => mockNormalizer.normalize(any()),
        ).thenAnswer((_) => queryResponse);

        const request = RpcRequest(
          jsonrpc: '2.0',
          method: 'sql.execute',
          id: 'req-1',
          params: {
            'sql': 'SELECT * FROM users ORDER BY id',
            'options': {'page': 1, 'page_size': 50},
          },
        );

        final response = await dispatcher.dispatch(
          request,
          'agent-1',
          streamEmitter: _stubRpcStreamEmitter(),
        );

        expect(response.isSuccess, isTrue);
        verifyNever(
          () => mockStreamingGateway.executeQueryStream(
            any(),
            any(),
            any(),
            fetchSize: any(named: 'fetchSize'),
            chunkSizeBytes: any(named: 'chunkSizeBytes'),
            executionId: any(named: 'executionId'),
            queryTimeout: any(named: 'queryTimeout'),
            cancellationToken: any(named: 'cancellationToken'),
            cancellationReasonProvider: any(named: 'cancellationReasonProvider'),
          ),
        );
        verify(
          () => mockGateway.executeQuery(
            any(),
            timeout: any(named: 'timeout'),
            database: any(named: 'database'),
          ),
        ).called(1);
      },
    );

    test(
      'should emit chunks when streaming enabled and result is large',
      () async {
        when(
          () => mockFeatureFlags.enableSocketStreamingChunks,
        ).thenReturn(true);

        const request = RpcRequest(
          jsonrpc: '2.0',
          method: 'sql.execute',
          id: 'req-1',
          params: {'sql': 'SELECT * FROM large_table'},
        );

        final largeData = List.generate(600, _userAt);
        final queryResponse = QueryResponse(
          id: 'exec-1',
          requestId: 'req-1',
          agentId: 'agent-1',
          data: largeData,
          timestamp: DateTime.now(),
        );

        when(
          () => mockGateway.executeQuery(
            any(),
            timeout: any(named: 'timeout'),
            database: any(named: 'database'),
          ),
        ).thenAnswer((_) async => Success(queryResponse));
        when(
          () => mockNormalizer.normalize(any()),
        ).thenAnswer((_) => queryResponse);

        final mockEmitter = MockRpcStreamEmitter();
        when(() => mockEmitter.emitChunk(any())).thenAnswer((_) async => true);
        when(() => mockEmitter.emitComplete(any())).thenAnswer((_) async => StreamCompletion.sent);
        final response = await dispatcher.dispatch(
          request,
          'agent-1',
          streamEmitter: mockEmitter,
        );

        expect(response.isSuccess, isTrue);
        final result = response.result as Map<String, dynamic>;
        expect(result['stream_id'], isNotNull);
        expect(result['rows'], isEmpty);
        expect(result['row_count'], equals(0));
        expect(result.containsKey('affected_rows'), isFalse);

        verify(() => mockEmitter.emitChunk(any())).called(greaterThan(1));
        verify(() => mockEmitter.emitComplete(any())).called(1);
      },
    );

    test('should return sqlValidationFailed when SQL validation rejects statement', () async {
      const request = RpcRequest(
        jsonrpc: '2.0',
        method: 'sql.execute',
        id: 'req-1',
        params: {
          'sql': 'EXEC dbo.usp_do_work',
        },
      );

      final response = await dispatcher.dispatch(request, 'agent-1');

      expect(response.isError, isTrue);
      expect(response.error!.code, equals(RpcErrorCode.sqlValidationFailed));
    });

    test('should execute sql.executeBatch successfully', () async {
      const request = RpcRequest(
        jsonrpc: '2.0',
        method: 'sql.executeBatch',
        id: 'req-1',
        params: {
          'commands': [
            {'sql': 'SELECT * FROM users WHERE id = 1'},
            {'sql': 'SELECT COUNT(*) FROM users'},
          ],
        },
      );

      final queryResponse1 = QueryResponse(
        id: 'exec-1',
        requestId: 'req-1',
        agentId: 'agent-1',
        data: [
          {'id': 1, 'name': 'John'},
        ],
        timestamp: DateTime.now(),
      );

      when(
        () => mockGateway.executeQuery(
          any(),
          timeout: any(named: 'timeout'),
          database: any(named: 'database'),
        ),
      ).thenAnswer((_) async => Success(queryResponse1));
      when(() => mockNormalizer.normalize(any())).thenAnswer(
        (invocation) => invocation.positionalArguments[0] as QueryResponse,
      );

      final response = await dispatcher.dispatch(request, 'agent-1');

      expect(response.isSuccess, isTrue);
      final result = response.result as Map<String, dynamic>;
      expect(result['items'], hasLength(2));
      expect(result['total_commands'], equals(2));
    });

    test('should execute sql.bulkInsert successfully', () async {
      const request = RpcRequest(
        jsonrpc: '2.0',
        method: 'sql.bulkInsert',
        id: 'bulk-1',
        params: {
          'table': 'users',
          'columns': [
            {'name': 'id', 'type': 'i32'},
            {'name': 'name', 'type': 'text', 'max_len': 100},
          ],
          'rows': [
            [1, 'Ada'],
            [2, 'Linus'],
          ],
        },
      );

      final response = await dispatcher.dispatch(request, 'agent-1');

      expect(response.isSuccess, isTrue);
      final result = response.result as Map<String, dynamic>;
      expect(result['inserted_rows'], equals(2));
      expect(result['row_count'], equals(2));
      expect(result['table'], equals('users'));
      final captured =
          verify(
                () => mockGateway.executeBulkInsert(
                  captureAny(),
                  database: any(named: 'database'),
                  timeout: any(named: 'timeout'),
                  sourceRpcRequestId: any(named: 'sourceRpcRequestId'),
                ),
              ).captured.single
              as BulkInsertRequest;
      expect(captured.columns, hasLength(2));
      expect(captured.rows, hasLength(2));
    });

    test('should authorize sql.bulkInsert using INSERT preview', () async {
      when(
        () => mockFeatureFlags.enableClientTokenAuthorization,
      ).thenReturn(true);
      when(
        () => mockAuthorize(
          token: any(named: 'token'),
          sql: any(named: 'sql'),
          preparedSql: any(named: 'preparedSql'),
          requestDatabase: any(named: 'requestDatabase'),
          requestId: any(named: 'requestId'),
          method: any(named: 'method'),
        ),
      ).thenAnswer((_) async => const Success(unit));

      const request = RpcRequest(
        jsonrpc: '2.0',
        method: 'sql.bulkInsert',
        id: 'bulk-auth',
        params: {
          'database': 'erp_main',
          'table': 'sales.orders',
          'columns': [
            {'name': 'id', 'type': 'i32'},
          ],
          'rows': [
            [1],
          ],
        },
      );

      final response = await dispatcher.dispatch(
        request,
        'agent-1',
        clientToken: 'token',
      );

      expect(response.isSuccess, isTrue);
      final captured =
          verify(
                () => mockAuthorize(
                  token: 'token',
                  sql: captureAny(named: 'sql'),
                  requestDatabase: 'erp_main',
                  requestId: 'bulk-auth',
                  method: 'sql.bulkInsert',
                ),
              ).captured.single
              as String;
      expect(captured, equals('INSERT INTO sales.orders (id) VALUES (...)'));
    });

    test('should forward request database to authorization for sql.executeBatch', () async {
      when(
        () => mockFeatureFlags.enableClientTokenAuthorization,
      ).thenReturn(true);
      when(
        () => mockAuthorize(
          token: any(named: 'token'),
          sql: any(named: 'sql'),
          preparedSql: any(named: 'preparedSql'),
          requestDatabase: any(named: 'requestDatabase'),
          requestId: any(named: 'requestId'),
          method: any(named: 'method'),
        ),
      ).thenAnswer((_) async => const Success(unit));

      const request = RpcRequest(
        jsonrpc: '2.0',
        method: 'sql.executeBatch',
        id: 'req-batch-db-auth',
        params: {
          'database': 'erp_main',
          'commands': [
            {'sql': 'SELECT * FROM users WHERE id = 1'},
            {'sql': 'SELECT COUNT(*) FROM users'},
          ],
        },
      );

      final queryResponse = QueryResponse(
        id: 'exec-1',
        requestId: 'req-batch-db-auth',
        agentId: 'agent-1',
        data: const [
          {'id': 1, 'name': 'John'},
        ],
        timestamp: DateTime.now(),
      );

      when(
        () => mockGateway.executeQuery(
          any(),
          timeout: any(named: 'timeout'),
          database: any(named: 'database'),
        ),
      ).thenAnswer((_) async => Success(queryResponse));
      when(() => mockNormalizer.normalize(any())).thenAnswer(
        (invocation) => invocation.positionalArguments[0] as QueryResponse,
      );

      final response = await dispatcher.dispatch(
        request,
        'agent-1',
        clientToken: 'opaque-token',
      );

      expect(response.isSuccess, isTrue);
      verify(
        () => mockAuthorize(
          token: 'opaque-token',
          sql: 'SELECT * FROM users WHERE id = 1',
          requestDatabase: 'erp_main',
          requestId: 'req-batch-db-auth',
          method: 'sql.executeBatch',
        ),
      ).called(1);
      verify(
        () => mockAuthorize(
          token: 'opaque-token',
          sql: 'SELECT COUNT(*) FROM users',
          requestDatabase: 'erp_main',
          requestId: 'req-batch-db-auth',
          method: 'sql.executeBatch',
        ),
      ).called(1);
    });

    test(
      'should cap sql.executeBatch ODBC timeout with options.timeout_ms when '
      'stage budgets are enabled',
      () async {
        when(
          () => mockFeatureFlags.enableSocketTimeoutByStage,
        ).thenReturn(true);

        final captured = <Duration?>[];
        when(
          () => mockGateway.executeBatch(
            any(),
            any(),
            database: any(named: 'database'),
            options: any(named: 'options'),
            timeout: any(named: 'timeout'),
            sourceRpcRequestId: any(named: 'sourceRpcRequestId'),
          ),
        ).thenAnswer((invocation) async {
          const sym = Symbol('timeout');
          captured.add(
            invocation.namedArguments.containsKey(sym) ? invocation.namedArguments[sym] as Duration? : null,
          );
          await Future<void>.delayed(const Duration(milliseconds: 5));
          return Success(
            <SqlCommandResult>[
              SqlCommandResult.success(index: 0, rows: const <Map<String, dynamic>>[]),
              SqlCommandResult.success(index: 1, rows: const <Map<String, dynamic>>[]),
            ],
          );
        });

        const request = RpcRequest(
          jsonrpc: '2.0',
          method: 'sql.executeBatch',
          id: 'req-1',
          params: {
            'commands': [
              {'sql': 'SELECT 1'},
              {'sql': 'SELECT 2'},
            ],
            'options': {
              'timeout_ms': 8000,
              'transaction': false,
            },
          },
        );

        final response = await dispatcher.dispatch(request, 'agent-1');

        expect(response.isSuccess, isTrue);
        expect(captured, hasLength(1));
        expect(captured[0], isNotNull);
        final first = captured[0]!;
        expect(first.inMilliseconds, lessThanOrEqualTo(8000));
      },
    );

    test('should cap read-only batch parallelism to pool policy before gateway', () async {
      SqlExecutionOptions? capturedOptions;
      when(
        () => mockGateway.executeBatch(
          any(),
          any(),
          database: any(named: 'database'),
          options: any(named: 'options'),
          timeout: any(named: 'timeout'),
          sourceRpcRequestId: any(named: 'sourceRpcRequestId'),
        ),
      ).thenAnswer((invocation) async {
        capturedOptions = invocation.namedArguments[#options] as SqlExecutionOptions;
        return Success(
          <SqlCommandResult>[
            SqlCommandResult.success(index: 0, rows: const <Map<String, dynamic>>[]),
            SqlCommandResult.success(index: 1, rows: const <Map<String, dynamic>>[]),
          ],
        );
      });

      const request = RpcRequest(
        jsonrpc: '2.0',
        method: 'sql.executeBatch',
        id: 'req-parallel-batch',
        params: {
          'commands': [
            {'sql': 'SELECT 1'},
            {'sql': 'SELECT 2'},
          ],
          'options': {
            'max_parallel_read_only_batch_items': 3,
          },
        },
      );

      final response = await dispatcher.dispatch(request, 'agent-1');

      expect(response.isSuccess, isTrue);
      expect(capturedOptions, isNotNull);
      expect(capturedOptions!.maxParallelReadOnlyBatchItems, 3);
    });

    test(
      'should deduplicate batch authorization checks for equivalent SQL commands',
      () async {
        when(
          () => mockFeatureFlags.enableClientTokenAuthorization,
        ).thenReturn(true);
        when(
          () => mockAuthorize(
            token: any(named: 'token'),
            sql: any(named: 'sql'),
            preparedSql: any(named: 'preparedSql'),
            requestId: any(named: 'requestId'),
            method: any(named: 'method'),
          ),
        ).thenAnswer((_) async => const Success(unit));

        const request = RpcRequest(
          jsonrpc: '2.0',
          method: 'sql.executeBatch',
          id: 'req-1',
          params: {
            'commands': [
              {'sql': 'SELECT * FROM users WHERE id = 1'},
              {'sql': ' SELECT  *  FROM users WHERE id = 1 '},
            ],
          },
        );

        final queryResponse = QueryResponse(
          id: 'exec-1',
          requestId: 'req-1',
          agentId: 'agent-1',
          data: const [
            {'id': 1, 'name': 'John'},
          ],
          timestamp: DateTime.now(),
        );

        when(
          () => mockGateway.executeQuery(
            any(),
            timeout: any(named: 'timeout'),
            database: any(named: 'database'),
          ),
        ).thenAnswer((_) async => Success(queryResponse));
        when(() => mockNormalizer.normalize(any())).thenAnswer(
          (invocation) => invocation.positionalArguments[0] as QueryResponse,
        );

        final response = await dispatcher.dispatch(
          request,
          'agent-1',
          clientToken: 'token-abc',
        );

        check(response.isSuccess).isTrue;
        verify(
          () => mockAuthorize(
            token: any(named: 'token'),
            sql: any(named: 'sql'),
            preparedSql: any(named: 'preparedSql'),
            requestId: any(named: 'requestId'),
            method: any(named: 'method'),
          ),
        ).called(1);
      },
    );

    test(
      'should execute sql.executeBatch following optional execution_order',
      () async {
        const request = RpcRequest(
          jsonrpc: '2.0',
          method: 'sql.executeBatch',
          id: 'req-1',
          params: {
            'commands': [
              {'sql': 'SELECT * FROM users WHERE id = 2', 'execution_order': 2},
              {'sql': 'SELECT * FROM users WHERE id = 1', 'execution_order': 1},
              {'sql': 'SELECT * FROM users WHERE id = 3'},
            ],
          },
        );

        final response = await dispatcher.dispatch(request, 'agent-1');

        check(response.isSuccess).isTrue;
        final captured = verify(
          () => mockGateway.executeBatch(
            any(),
            captureAny(),
            database: any(named: 'database'),
            options: any(named: 'options'),
            timeout: any(named: 'timeout'),
            sourceRpcRequestId: any(named: 'sourceRpcRequestId'),
          ),
        ).captured.cast<List<SqlCommand>>().single;
        check(
          captured.map((command) => command.sql).join('|'),
        ).equals(
          'SELECT * FROM users WHERE id = 1|SELECT * FROM users '
          'WHERE id = 2|SELECT * FROM users WHERE id = 3',
        );

        final result = response.result as Map<String, dynamic>;
        final items = (result['items'] as List<dynamic>).cast<Map<String, dynamic>>();
        check(items.map((item) => item['index']).join(',')).equals('0,1,2');
      },
    );

    test(
      'should execute explicit execution_order commands before unordered ones',
      () async {
        const request = RpcRequest(
          jsonrpc: '2.0',
          method: 'sql.executeBatch',
          id: 'req-1',
          params: {
            'commands': [
              {
                'sql': 'SELECT * FROM users WHERE id = 10',
                'execution_order': 10,
              },
              {'sql': 'SELECT * FROM users WHERE id = 20'},
              {'sql': 'SELECT * FROM users WHERE id = 1', 'execution_order': 1},
            ],
          },
        );

        final response = await dispatcher.dispatch(request, 'agent-1');

        check(response.isSuccess).isTrue;
        final captured = verify(
          () => mockGateway.executeBatch(
            any(),
            captureAny(),
            database: any(named: 'database'),
            options: any(named: 'options'),
            timeout: any(named: 'timeout'),
            sourceRpcRequestId: any(named: 'sourceRpcRequestId'),
          ),
        ).captured.cast<List<SqlCommand>>().single;
        check(captured.map((command) => command.sql).join('|')).equals(
          [
            'SELECT * FROM users WHERE id = 1',
            'SELECT * FROM users WHERE id = 10',
            'SELECT * FROM users WHERE id = 20',
          ].join('|'),
        );
      },
    );

    test(
      'should return invalidParams when batch execution_order is invalid',
      () async {
        const request = RpcRequest(
          jsonrpc: '2.0',
          method: 'sql.executeBatch',
          id: 'req-1',
          params: {
            'commands': [
              {'sql': 'SELECT 1', 'execution_order': -1},
            ],
          },
        );

        final response = await dispatcher.dispatch(request, 'agent-1');

        check(response.isError).isTrue;
        check(response.error!.code).equals(RpcErrorCode.invalidParams);
        verifyNever(
          () => mockGateway.executeQuery(
            any(),
            timeout: any(named: 'timeout'),
            database: any(named: 'database'),
          ),
        );
      },
    );

    test('should return invalidParams when batch commands is empty', () async {
      const request = RpcRequest(
        jsonrpc: '2.0',
        method: 'sql.executeBatch',
        id: 'req-1',
        params: {
          'commands': <dynamic>[],
        },
      );

      final response = await dispatcher.dispatch(request, 'agent-1');

      expect(response.isError, isTrue);
      expect(response.error!.code, equals(RpcErrorCode.invalidParams));
    });

    test(
      'should map transactional batch failure to transactionFailed',
      () async {
        const request = RpcRequest(
          jsonrpc: '2.0',
          method: 'sql.executeBatch',
          id: 'req-1',
          params: {
            'commands': [
              {'sql': 'UPDATE users SET active = 1'},
              {'sql': 'UPDATE users SET active = 0'},
            ],
            'options': {'transaction': true},
          },
        );

        when(
          () => mockGateway.executeBatch(
            any(),
            any(),
            database: any(named: 'database'),
            options: any(named: 'options'),
            timeout: any(named: 'timeout'),
            sourceRpcRequestId: any(named: 'sourceRpcRequestId'),
          ),
        ).thenAnswer(
          (_) async => Failure(
            domain.QueryExecutionFailure.withContext(
              message: 'Transaction aborted',
              context: {'reason': 'transaction_failed'},
            ),
          ),
        );

        final response = await dispatcher.dispatch(request, 'agent-1');

        check(response.isError).isTrue;
        check(response.error!.code).equals(RpcErrorCode.transactionFailed);
      },
    );

    test(
      'should return unauthorized when auth enabled and token denies',
      () async {
        when(
          () => mockFeatureFlags.enableClientTokenAuthorization,
        ).thenReturn(true);
        when(
          () => mockAuthorize(
            token: any(named: 'token'),
            sql: any(named: 'sql'),
            preparedSql: any(named: 'preparedSql'),
            requestId: any(named: 'requestId'),
            method: any(named: 'method'),
          ),
        ).thenAnswer(
          (_) async => Failure(
            domain.ConfigurationFailure.withContext(
              message: 'Authorization denied for delete on dbo.users',
              context: {
                'authorization': true,
                'reason': 'missing_permission',
                'client_id': 'client-acme',
                'operation': 'delete',
                'resource': 'dbo.users',
                'user_message': 'Seu cliente nao possui permissao.',
              },
            ),
          ),
        );

        const request = RpcRequest(
          jsonrpc: '2.0',
          method: 'sql.execute',
          id: 'req-1',
          params: {
            'sql': 'DELETE FROM dbo.users WHERE id = 1',
            'client_token': 'bearer-xyz',
          },
        );

        final response = await dispatcher.dispatch(
          request,
          'agent-1',
          clientToken: 'bearer-xyz',
        );

        expect(response.isError, isTrue);
        expect(response.error!.code, equals(RpcErrorCode.unauthorized));
        final data = response.error!.data as Map<String, dynamic>;
        expect(data['reason'], equals(AuthorizationContextConstants.unauthorizedReason));
        expect(data['odbc_reason'], equals('missing_permission'));
        expect(data['category'], equals('auth'));
        expect(data['client_id'], equals('client-acme'));
        verifyNever(
          () => mockGateway.executeQuery(
            any(),
            timeout: any(named: 'timeout'),
            database: any(named: 'database'),
          ),
        );
      },
    );

    test(
      'should authorize each sql.execute statement when multi_result splits '
      'scripts',
      () async {
        when(
          () => mockFeatureFlags.enableClientTokenAuthorization,
        ).thenReturn(true);

        final capturedSql = <String>[];
        when(
          () => mockAuthorize(
            token: any(named: 'token'),
            sql: any(named: 'sql'),
            preparedSql: any(named: 'preparedSql'),
            requestId: any(named: 'requestId'),
            method: any(named: 'method'),
          ),
        ).thenAnswer((inv) async {
          capturedSql.add(inv.namedArguments[#sql]! as String);
          return const Success(unit);
        });

        final queryResponse = QueryResponse(
          id: 'exec-1',
          requestId: 'req-1',
          agentId: 'agent-1',
          data: const <Map<String, dynamic>>[],
          timestamp: DateTime.now(),
        );

        when(
          () => mockGateway.executeQuery(
            any(),
            timeout: any(named: 'timeout'),
            database: any(named: 'database'),
          ),
        ).thenAnswer((_) async => Success(queryResponse));
        when(
          () => mockNormalizer.normalize(any()),
        ).thenAnswer((_) => queryResponse);

        const request = RpcRequest(
          jsonrpc: '2.0',
          method: 'sql.execute',
          id: 'req-multi-auth',
          params: {
            'sql': "SELECT 1 AS x; SELECT 'a;b' AS y FROM dbo.t",
            'client_token': 'bearer-split',
            'options': {'multi_result': true},
          },
        );

        final response = await dispatcher.dispatch(
          request,
          'agent-1',
          clientToken: 'bearer-split',
        );

        expect(response.isSuccess, isTrue);
        expect(capturedSql, [
          'SELECT 1 AS x',
          "SELECT 'a;b' AS y FROM dbo.t",
        ]);
        verify(
          () => mockGateway.executeQuery(
            any(),
            timeout: any(named: 'timeout'),
            database: any(named: 'database'),
          ),
        ).called(1);
      },
    );

    test(
      'should deny sql.execute multi_result when a later statement fails auth',
      () async {
        when(
          () => mockFeatureFlags.enableClientTokenAuthorization,
        ).thenReturn(true);

        when(
          () => mockAuthorize(
            token: any(named: 'token'),
            sql: any(named: 'sql'),
            preparedSql: any(named: 'preparedSql'),
            requestId: any(named: 'requestId'),
            method: any(named: 'method'),
          ),
        ).thenAnswer((inv) async {
          final s = inv.namedArguments[#sql]! as String;
          if (s.contains('dbo.denied')) {
            return Failure(
              domain.ConfigurationFailure.withContext(
                message: 'Authorization denied for read on dbo.denied',
                context: {
                  'authorization': true,
                  'reason': 'missing_permission',
                  'client_id': 'client-acme',
                  'operation': 'read',
                  'resource': 'dbo.denied',
                  'user_message': 'Seu cliente nao possui permissao.',
                },
              ),
            );
          }
          return const Success(unit);
        });

        const request = RpcRequest(
          jsonrpc: '2.0',
          method: 'sql.execute',
          id: 'req-multi-deny',
          params: {
            'sql': 'SELECT * FROM dbo.allowed WHERE id = 1; SELECT * FROM dbo.denied',
            'client_token': 'bearer-deny',
            'options': {'multi_result': true},
          },
        );

        final response = await dispatcher.dispatch(
          request,
          'agent-1',
          clientToken: 'bearer-deny',
        );

        expect(response.isError, isTrue);
        expect(response.error!.code, equals(RpcErrorCode.unauthorized));
        verifyNever(
          () => mockGateway.executeQuery(
            any(),
            timeout: any(named: 'timeout'),
            database: any(named: 'database'),
          ),
        );
      },
    );

    test('should return unauthorized on authorization stage timeout', () async {
      when(
        () => mockFeatureFlags.enableClientTokenAuthorization,
      ).thenReturn(true);
      when(() => mockFeatureFlags.enableSocketTimeoutByStage).thenReturn(true);
      when(
        () => mockAuthorize(
          token: any(named: 'token'),
          sql: any(named: 'sql'),
          preparedSql: any(named: 'preparedSql'),
          requestId: any(named: 'requestId'),
          method: any(named: 'method'),
        ),
      ).thenAnswer(
        (_) => Future<Result<void>>.delayed(
          const Duration(milliseconds: 60),
          () => const Success(unit),
        ),
      );

      dispatcher = RpcMethodDispatcher(
        streamingConnectionStringCache: rpcTestStreamingConnectionStringCache(),
        databaseGateway: mockGateway,
        healthService: _testHealthService(mockGateway),
        normalizerService: mockNormalizer,
        uuid: const Uuid(),
        authorizeSqlOperation: mockAuthorize,
        getClientTokenPolicy: mockGetClientTokenPolicy,
        getPolicyRateLimiter: _testDisabledGetPolicyRateLimiter,
        featureFlags: mockFeatureFlags,
        streamingGateway: mockStreamingGateway,
        sqlExecuteTotalBudget: const Duration(milliseconds: 80),
        authorizationStageBudget: const Duration(milliseconds: 10),
      );

      const request = RpcRequest(
        jsonrpc: '2.0',
        method: 'sql.execute',
        id: 'req-timeout',
        params: {
          'sql': 'SELECT * FROM dbo.users',
          'client_token': 'bearer-timeout',
        },
      );

      final response = await dispatcher.dispatch(
        request,
        'agent-1',
        clientToken: 'bearer-timeout',
      );

      expect(response.isError, isTrue);
      expect(response.error!.code, equals(RpcErrorCode.unauthorized));
      final data = response.error!.data as Map<String, dynamic>;
      expect(data['reason'], equals(AuthorizationContextConstants.unauthorizedReason));
      expect(data['odbc_reason'], equals('authorization_timeout'));
      verifyNever(
        () => mockGateway.executeQuery(
          any(),
          timeout: any(named: 'timeout'),
          database: any(named: 'database'),
        ),
      );
    });

    test('should include instance in error data', () async {
      const request = RpcRequest(
        jsonrpc: '2.0',
        method: 'sql.execute',
        id: 'req-1',
        params: {
          'sql': 'SELECT * FROM users',
        },
      );

      when(
        () => mockGateway.executeQuery(
          any(),
          timeout: any(named: 'timeout'),
          database: any(named: 'database'),
        ),
      ).thenAnswer(
        (_) async => Failure(domain.QueryExecutionFailure('Query failed')),
      );

      final response = await dispatcher.dispatch(request, 'agent-1');

      expect(response.isError, isTrue);
      final data = response.error!.data as Map<String, dynamic>;
      expect(data['instance'], equals('req-1'));
    });

    test(
      'should return cached response when idempotency key repeats',
      () async {
        final mockStore = MockIdempotencyStore();
        when(() => mockFeatureFlags.enableSocketIdempotency).thenReturn(true);

        dispatcher = RpcMethodDispatcher(
          streamingConnectionStringCache: rpcTestStreamingConnectionStringCache(),
          databaseGateway: mockGateway,
          healthService: _testHealthService(mockGateway),
          normalizerService: mockNormalizer,
          uuid: const Uuid(),
          authorizeSqlOperation: mockAuthorize,
          getClientTokenPolicy: mockGetClientTokenPolicy,
          getPolicyRateLimiter: _testDisabledGetPolicyRateLimiter,
          featureFlags: mockFeatureFlags,
          idempotencyStore: mockStore,
          streamingGateway: mockStreamingGateway,
        );

        const request = RpcRequest(
          jsonrpc: '2.0',
          method: 'sql.execute',
          id: 'req-1',
          params: <String, dynamic>{
            'sql': 'SELECT 1',
            'idempotency_key': 'key-abc',
          },
        );

        final queryResponse = QueryResponse(
          id: 'exec-1',
          requestId: 'req-1',
          agentId: 'agent-1',
          data: const [
            {'x': 1},
          ],
          timestamp: DateTime.now(),
        );

        when(
          () => mockGateway.executeQuery(
            any(),
            timeout: any(named: 'timeout'),
            database: any(named: 'database'),
          ),
        ).thenAnswer((_) async => Success(queryResponse));
        when(
          () => mockNormalizer.normalize(any()),
        ).thenAnswer((_) => queryResponse);

        when(() => mockStore.getRecord(any())).thenAnswer((_) async => null);
        when(
          () => mockStore.set(
            any(),
            any(),
            any(),
            requestFingerprint: any(named: 'requestFingerprint'),
          ),
        ).thenAnswer((_) async {});

        final first = await dispatcher.dispatch(request, 'agent-1');

        expect(first.isSuccess, isTrue);
        verify(
          () => mockStore.set(
            'sql.execute:key-abc',
            any(),
            any(),
            requestFingerprint: any(named: 'requestFingerprint'),
          ),
        ).called(1);

        when(
          () => mockStore.getRecord(any()),
        ).thenAnswer(
          (_) async => IdempotencyRecord(
            response: first,
            requestFingerprint: null,
          ),
        );

        final second = await dispatcher.dispatch(request, 'agent-1');

        expect(second.isSuccess, isTrue);
        expect(second.result, equals(first.result));
      },
    );

    test(
      'should cache successful DB streaming sql.execute responses for idempotency key',
      () async {
        final mockStore = MockIdempotencyStore();
        final mockConfigRepo = MockAgentConfigRepository();
        when(() => mockFeatureFlags.enableSocketIdempotency).thenReturn(true);
        when(() => mockFeatureFlags.enableSocketStreamingFromDb).thenReturn(true);
        when(() => mockFeatureFlags.enableSocketStreamingChunks).thenReturn(false);

        final config = Config(
          id: 'cfg-stream-idem',
          driverName: 'SQL Server',
          odbcDriverName: 'ODBC Driver 17',
          connectionString: 'DSN=Test',
          username: 'u',
          databaseName: 'db',
          host: 'localhost',
          port: 1433,
          createdAt: DateTime.now(),
          updatedAt: DateTime.now(),
        );
        _stubAgentConfigRepository(mockConfigRepo, config);
        when(
          () => mockStreamingGateway.executeQueryStream(
            any(),
            any(),
            any(),
            fetchSize: any(named: 'fetchSize'),
            chunkSizeBytes: any(named: 'chunkSizeBytes'),
            executionId: any(named: 'executionId'),
            queryTimeout: any(named: 'queryTimeout'),
            cancellationToken: any(named: 'cancellationToken'),
            cancellationReasonProvider: any(named: 'cancellationReasonProvider'),
          ),
        ).thenAnswer((invocation) async {
          final onChunk = invocation.positionalArguments[2] as Future<void> Function(List<Map<String, dynamic>>);
          await onChunk([
            {'id': 1},
          ]);
          return const Success(unit);
        });

        dispatcher = RpcMethodDispatcher(
          streamingConnectionStringCache: rpcTestStreamingConnectionStringCache(),
          databaseGateway: mockGateway,
          healthService: _testHealthService(mockGateway),
          normalizerService: mockNormalizer,
          uuid: const Uuid(),
          authorizeSqlOperation: mockAuthorize,
          getClientTokenPolicy: mockGetClientTokenPolicy,
          getPolicyRateLimiter: _testDisabledGetPolicyRateLimiter,
          featureFlags: mockFeatureFlags,
          idempotencyStore: mockStore,
          configRepository: mockConfigRepo,
          streamingGateway: mockStreamingGateway,
        );

        const request = RpcRequest(
          jsonrpc: '2.0',
          method: 'sql.execute',
          id: 'req-stream-idem-1',
          params: <String, dynamic>{
            'sql': 'SELECT * FROM users',
            'idempotency_key': 'stream-key-abc',
            'options': {'prefer_db_streaming': true},
          },
        );

        when(() => mockStore.getRecord(any())).thenAnswer((_) async => null);
        when(
          () => mockStore.set(
            any(),
            any(),
            any(),
            requestFingerprint: any(named: 'requestFingerprint'),
          ),
        ).thenAnswer((_) async {});

        final first = await dispatcher.dispatch(
          request,
          'agent-1',
          negotiatedExtensions: const {'streamingResults': true},
          streamEmitter: _stubRpcStreamEmitter(),
        );

        expect(first.isSuccess, isTrue);
        verify(
          () => mockStore.set(
            'sql.execute:stream-key-abc',
            any(),
            any(),
            requestFingerprint: any(named: 'requestFingerprint'),
          ),
        ).called(1);

        when(
          () => mockStore.getRecord(any()),
        ).thenAnswer(
          (_) async => IdempotencyRecord(
            response: first,
            requestFingerprint: null,
          ),
        );

        final second = await dispatcher.dispatch(
          request,
          'agent-1',
          negotiatedExtensions: const {'streamingResults': true},
          streamEmitter: _stubRpcStreamEmitter(),
        );

        expect(second.isSuccess, isTrue);
        expect(second.result, equals(first.result));
        verify(
          () => mockStreamingGateway.executeQueryStream(
            any(),
            any(),
            any(),
            fetchSize: any(named: 'fetchSize'),
            chunkSizeBytes: any(named: 'chunkSizeBytes'),
            executionId: any(named: 'executionId'),
            queryTimeout: any(named: 'queryTimeout'),
            cancellationToken: any(named: 'cancellationToken'),
            cancellationReasonProvider: any(named: 'cancellationReasonProvider'),
          ),
        ).called(1);
      },
    );

    test(
      'should reject idempotency key reuse with different payload fingerprint',
      () async {
        final mockStore = MockIdempotencyStore();
        var mismatchCount = 0;
        when(() => mockFeatureFlags.enableSocketIdempotency).thenReturn(true);

        dispatcher = RpcMethodDispatcher(
          streamingConnectionStringCache: rpcTestStreamingConnectionStringCache(),
          databaseGateway: mockGateway,
          healthService: _testHealthService(mockGateway),
          normalizerService: mockNormalizer,
          uuid: const Uuid(),
          authorizeSqlOperation: mockAuthorize,
          getClientTokenPolicy: mockGetClientTokenPolicy,
          getPolicyRateLimiter: _testDisabledGetPolicyRateLimiter,
          featureFlags: mockFeatureFlags,
          idempotencyStore: mockStore,
          onIdempotencyFingerprintMismatch: () => mismatchCount++,
          streamingGateway: mockStreamingGateway,
        );

        const request = RpcRequest(
          jsonrpc: '2.0',
          method: 'sql.execute',
          id: 'req-1',
          params: <String, dynamic>{
            'sql': 'SELECT 2',
            'idempotency_key': 'key-abc',
          },
        );

        when(
          () => mockStore.getRecord(any()),
        ).thenAnswer(
          (_) async => IdempotencyRecord(
            response: RpcResponse.success(
              id: 'req-1',
              result: const <String, dynamic>{'x': 1},
            ),
            requestFingerprint: 'different-fingerprint',
          ),
        );

        final response = await dispatcher.dispatch(request, 'agent-1');

        check(response.isError).isTrue;
        check(response.error!.code).equals(RpcErrorCode.invalidParams);
        check(mismatchCount).equals(1);
        verifyNever(
          () => mockGateway.executeQuery(
            any(),
            timeout: any(named: 'timeout'),
            database: any(named: 'database'),
          ),
        );
      },
    );

    test(
      'should return cached response when sql.executeBatch idempotency key repeats',
      () async {
        final mockStore = MockIdempotencyStore();
        when(() => mockFeatureFlags.enableSocketIdempotency).thenReturn(true);

        dispatcher = RpcMethodDispatcher(
          streamingConnectionStringCache: rpcTestStreamingConnectionStringCache(),
          databaseGateway: mockGateway,
          healthService: _testHealthService(mockGateway),
          normalizerService: mockNormalizer,
          uuid: const Uuid(),
          authorizeSqlOperation: mockAuthorize,
          getClientTokenPolicy: mockGetClientTokenPolicy,
          getPolicyRateLimiter: _testDisabledGetPolicyRateLimiter,
          featureFlags: mockFeatureFlags,
          idempotencyStore: mockStore,
          streamingGateway: mockStreamingGateway,
        );

        const request = RpcRequest(
          jsonrpc: '2.0',
          method: 'sql.executeBatch',
          id: 'req-batch-idem-1',
          params: <String, dynamic>{
            'commands': [
              {'sql': 'SELECT 1'},
              {'sql': 'SELECT 2'},
            ],
            'idempotency_key': 'batch-key-abc',
          },
        );

        when(() => mockStore.getRecord(any())).thenAnswer((_) async => null);
        when(
          () => mockStore.set(
            any(),
            any(),
            any(),
            requestFingerprint: any(named: 'requestFingerprint'),
          ),
        ).thenAnswer((_) async {});

        final first = await dispatcher.dispatch(request, 'agent-1');

        expect(first.isSuccess, isTrue);
        verify(
          () => mockStore.set(
            'sql.executeBatch:batch-key-abc',
            any(),
            any(),
            requestFingerprint: any(named: 'requestFingerprint'),
          ),
        ).called(1);

        when(
          () => mockStore.getRecord(any()),
        ).thenAnswer(
          (_) async => IdempotencyRecord(
            response: first,
            requestFingerprint: null,
          ),
        );

        final second = await dispatcher.dispatch(request, 'agent-1');

        expect(second.isSuccess, isTrue);
        expect(second.result, equals(first.result));
        verify(
          () => mockGateway.executeBatch(
            any(),
            any(),
            database: any(named: 'database'),
            options: any(named: 'options'),
            timeout: any(named: 'timeout'),
            sourceRpcRequestId: any(named: 'sourceRpcRequestId'),
          ),
        ).called(1);
      },
    );

    test(
      'should reject sql.executeBatch idempotency key reuse with different payload fingerprint',
      () async {
        final mockStore = MockIdempotencyStore();
        var mismatchCount = 0;
        when(() => mockFeatureFlags.enableSocketIdempotency).thenReturn(true);

        dispatcher = RpcMethodDispatcher(
          streamingConnectionStringCache: rpcTestStreamingConnectionStringCache(),
          databaseGateway: mockGateway,
          healthService: _testHealthService(mockGateway),
          normalizerService: mockNormalizer,
          uuid: const Uuid(),
          authorizeSqlOperation: mockAuthorize,
          getClientTokenPolicy: mockGetClientTokenPolicy,
          getPolicyRateLimiter: _testDisabledGetPolicyRateLimiter,
          featureFlags: mockFeatureFlags,
          idempotencyStore: mockStore,
          onIdempotencyFingerprintMismatch: () => mismatchCount++,
          streamingGateway: mockStreamingGateway,
        );

        const request = RpcRequest(
          jsonrpc: '2.0',
          method: 'sql.executeBatch',
          id: 'req-batch-idem-2',
          params: <String, dynamic>{
            'commands': [
              {'sql': 'SELECT 99'},
            ],
            'idempotency_key': 'batch-key-abc',
          },
        );

        when(
          () => mockStore.getRecord(any()),
        ).thenAnswer(
          (_) async => IdempotencyRecord(
            response: RpcResponse.success(
              id: 'req-batch-idem-2',
              result: const <String, dynamic>{'total_commands': 1},
            ),
            requestFingerprint: 'different-fingerprint',
          ),
        );

        final response = await dispatcher.dispatch(request, 'agent-1');

        check(response.isError).isTrue;
        check(response.error!.code).equals(RpcErrorCode.invalidParams);
        check(mismatchCount).equals(1);
        verifyNever(
          () => mockGateway.executeBatch(
            any(),
            any(),
            database: any(named: 'database'),
            options: any(named: 'options'),
            timeout: any(named: 'timeout'),
            sourceRpcRequestId: any(named: 'sourceRpcRequestId'),
          ),
        );
      },
    );

    test(
      'should return cached response when sql.bulkInsert idempotency key repeats',
      () async {
        final mockStore = MockIdempotencyStore();
        when(() => mockFeatureFlags.enableSocketIdempotency).thenReturn(true);

        dispatcher = RpcMethodDispatcher(
          streamingConnectionStringCache: rpcTestStreamingConnectionStringCache(),
          databaseGateway: mockGateway,
          healthService: _testHealthService(mockGateway),
          normalizerService: mockNormalizer,
          uuid: const Uuid(),
          authorizeSqlOperation: mockAuthorize,
          getClientTokenPolicy: mockGetClientTokenPolicy,
          getPolicyRateLimiter: _testDisabledGetPolicyRateLimiter,
          featureFlags: mockFeatureFlags,
          idempotencyStore: mockStore,
          streamingGateway: mockStreamingGateway,
        );

        const request = RpcRequest(
          jsonrpc: '2.0',
          method: 'sql.bulkInsert',
          id: 'bulk-idem-1',
          params: <String, dynamic>{
            'table': 'users',
            'columns': [
              {'name': 'id', 'type': 'i32'},
            ],
            'rows': [
              [1],
              [2],
            ],
            'idempotency_key': 'bulk-key-abc',
          },
        );

        when(() => mockStore.getRecord(any())).thenAnswer((_) async => null);
        when(
          () => mockStore.set(
            any(),
            any(),
            any(),
            requestFingerprint: any(named: 'requestFingerprint'),
          ),
        ).thenAnswer((_) async {});

        final first = await dispatcher.dispatch(request, 'agent-1');

        expect(first.isSuccess, isTrue);
        verify(
          () => mockStore.set(
            'sql.bulkInsert:bulk-key-abc',
            any(),
            any(),
            requestFingerprint: any(named: 'requestFingerprint'),
          ),
        ).called(1);

        when(
          () => mockStore.getRecord(any()),
        ).thenAnswer(
          (_) async => IdempotencyRecord(
            response: first,
            requestFingerprint: null,
          ),
        );

        final second = await dispatcher.dispatch(request, 'agent-1');

        expect(second.isSuccess, isTrue);
        expect(second.result, equals(first.result));
        verify(
          () => mockGateway.executeBulkInsert(
            any(),
            database: any(named: 'database'),
            timeout: any(named: 'timeout'),
            sourceRpcRequestId: any(named: 'sourceRpcRequestId'),
          ),
        ).called(1);
      },
    );

    test(
      'should reject sql.bulkInsert idempotency key reuse with different payload fingerprint',
      () async {
        final mockStore = MockIdempotencyStore();
        var mismatchCount = 0;
        when(() => mockFeatureFlags.enableSocketIdempotency).thenReturn(true);

        dispatcher = RpcMethodDispatcher(
          streamingConnectionStringCache: rpcTestStreamingConnectionStringCache(),
          databaseGateway: mockGateway,
          healthService: _testHealthService(mockGateway),
          normalizerService: mockNormalizer,
          uuid: const Uuid(),
          authorizeSqlOperation: mockAuthorize,
          getClientTokenPolicy: mockGetClientTokenPolicy,
          getPolicyRateLimiter: _testDisabledGetPolicyRateLimiter,
          featureFlags: mockFeatureFlags,
          idempotencyStore: mockStore,
          onIdempotencyFingerprintMismatch: () => mismatchCount++,
          streamingGateway: mockStreamingGateway,
        );

        const request = RpcRequest(
          jsonrpc: '2.0',
          method: 'sql.bulkInsert',
          id: 'bulk-idem-2',
          params: <String, dynamic>{
            'table': 'users',
            'columns': [
              {'name': 'id', 'type': 'i32'},
            ],
            'rows': [
              [99],
            ],
            'idempotency_key': 'bulk-key-abc',
          },
        );

        when(
          () => mockStore.getRecord(any()),
        ).thenAnswer(
          (_) async => IdempotencyRecord(
            response: RpcResponse.success(
              id: 'bulk-idem-2',
              result: const <String, dynamic>{'inserted_rows': 1},
            ),
            requestFingerprint: 'different-fingerprint',
          ),
        );

        final response = await dispatcher.dispatch(request, 'agent-1');

        check(response.isError).isTrue;
        check(response.error!.code).equals(RpcErrorCode.invalidParams);
        check(mismatchCount).equals(1);
        verifyNever(
          () => mockGateway.executeBulkInsert(
            any(),
            database: any(named: 'database'),
            timeout: any(named: 'timeout'),
            sourceRpcRequestId: any(named: 'sourceRpcRequestId'),
          ),
        );
      },
    );

    test('should ignore idempotency cache for notifications', () async {
      final mockStore = MockIdempotencyStore();
      when(() => mockFeatureFlags.enableSocketIdempotency).thenReturn(true);

      dispatcher = RpcMethodDispatcher(
        streamingConnectionStringCache: rpcTestStreamingConnectionStringCache(),
        databaseGateway: mockGateway,
        healthService: _testHealthService(mockGateway),
        normalizerService: mockNormalizer,
        uuid: const Uuid(),
        authorizeSqlOperation: mockAuthorize,
        getClientTokenPolicy: mockGetClientTokenPolicy,
        getPolicyRateLimiter: _testDisabledGetPolicyRateLimiter,
        featureFlags: mockFeatureFlags,
        idempotencyStore: mockStore,
        streamingGateway: mockStreamingGateway,
      );

      const request = RpcRequest(
        jsonrpc: '2.0',
        method: 'sql.execute',
        id: null,
        params: <String, dynamic>{
          'sql': 'SELECT 1',
          'idempotency_key': 'key-abc',
        },
      );

      final queryResponse = QueryResponse(
        id: 'exec-1',
        requestId: 'req-1',
        agentId: 'agent-1',
        data: const [
          {'x': 1},
        ],
        timestamp: DateTime.now(),
      );

      when(
        () => mockGateway.executeQuery(
          any(),
          timeout: any(named: 'timeout'),
          database: any(named: 'database'),
        ),
      ).thenAnswer((_) async => Success(queryResponse));
      when(
        () => mockNormalizer.normalize(any()),
      ).thenAnswer((_) => queryResponse);

      final response = await dispatcher.dispatch(request, 'agent-1');

      expect(response.isSuccess, isTrue);
      verifyNever(() => mockStore.getRecord(any()));
      verifyNever(
        () => mockStore.set(
          any(),
          any(),
          any(),
          requestFingerprint: any(named: 'requestFingerprint'),
        ),
      );
    });

    test('should cap rows using negotiated maxRows', () async {
      const request = RpcRequest(
        jsonrpc: '2.0',
        method: 'sql.execute',
        id: 'req-1',
        params: {
          'sql': 'SELECT * FROM users',
          'options': {'max_rows': 10},
        },
      );

      final queryResponse = QueryResponse(
        id: 'exec-1',
        requestId: 'req-1',
        agentId: 'agent-1',
        data: List.generate(20, _userAt),
        timestamp: DateTime.now(),
      );

      when(
        () => mockGateway.executeQuery(
          any(),
          timeout: any(named: 'timeout'),
          database: any(named: 'database'),
        ),
      ).thenAnswer((_) async => Success(queryResponse));
      when(
        () => mockNormalizer.normalize(any()),
      ).thenAnswer((_) => queryResponse);

      final response = await dispatcher.dispatch(
        request,
        'agent-1',
        limits: const TransportLimits(maxRows: 5),
      );

      expect(response.isSuccess, isTrue);
      final result = response.result as Map<String, dynamic>;
      expect((result['rows'] as List<dynamic>).length, 5);
      expect(result['truncated'], isTrue);
      expect(result['effective_max_rows'], 5);
    });

    group('sql.cancel', () {
      test('should return methodNotFound when flag is disabled', () async {
        when(() => mockFeatureFlags.enableSocketCancelMethod).thenReturn(false);

        const request = RpcRequest(
          jsonrpc: '2.0',
          method: 'sql.cancel',
          id: 'req-cancel',
          params: {'request_id': 'req-1'},
        );

        final response = await dispatcher.dispatch(request, 'agent-1');

        expect(response.isError, isTrue);
        expect(response.error!.code, equals(RpcErrorCode.methodNotFound));
        verifyNever(() => mockStreamingGateway.hasActiveStream);
      });

      test('should return executionNotFound when no active stream', () async {
        when(() => mockFeatureFlags.enableSocketCancelMethod).thenReturn(true);
        when(() => mockStreamingGateway.hasActiveStream).thenReturn(false);

        const request = RpcRequest(
          jsonrpc: '2.0',
          method: 'sql.cancel',
          id: 'req-cancel',
          params: {'request_id': 'req-1'},
        );

        final response = await dispatcher.dispatch(request, 'agent-1');

        expect(response.isError, isTrue);
        expect(response.error!.code, equals(RpcErrorCode.executionNotFound));
        final data = response.error!.data as Map<String, dynamic>;
        expect(data['reason'], equals('execution_not_found'));
      });

      test(
        'should return invalidParams when neither execution_id nor request_id',
        () async {
          when(
            () => mockFeatureFlags.enableSocketCancelMethod,
          ).thenReturn(true);

          const request = RpcRequest(
            jsonrpc: '2.0',
            method: 'sql.cancel',
            id: 'req-cancel',
            params: <String, dynamic>{},
          );

          final response = await dispatcher.dispatch(request, 'agent-1');

          expect(response.isError, isTrue);
          expect(response.error!.code, equals(RpcErrorCode.invalidParams));
        },
      );

      test(
        'should cancel and return success when active stream exists',
        () async {
          when(
            () => mockFeatureFlags.enableSocketStreamingChunks,
          ).thenReturn(true);
          when(
            () => mockFeatureFlags.enableSocketStreamingFromDb,
          ).thenReturn(true);
          when(
            () => mockFeatureFlags.enableSocketCancelMethod,
          ).thenReturn(true);
          when(() => mockStreamingGateway.hasActiveStream).thenReturn(true);
          when(
            () => mockStreamingGateway.cancelActiveStream(
              executionId: any(named: 'executionId'),
              reason: any(named: 'reason'),
            ),
          ).thenAnswer((_) async => const Success(unit));

          final mockConfigRepo = MockAgentConfigRepository();
          final config = Config(
            id: 'cfg-1',
            driverName: 'SQL Server',
            odbcDriverName: 'ODBC Driver 17',
            connectionString: 'DSN=Test',
            username: 'u',
            databaseName: 'db',
            host: 'localhost',
            port: 1433,
            createdAt: DateTime.now(),
            updatedAt: DateTime.now(),
          );
          _stubAgentConfigRepository(mockConfigRepo, config);

          final completer = Completer<Result<void>>();
          when(
            () => mockStreamingGateway.executeQueryStream(
              any(),
              any(),
              any(),
              fetchSize: any(named: 'fetchSize'),
              chunkSizeBytes: any(named: 'chunkSizeBytes'),
              executionId: any(named: 'executionId'),
              queryTimeout: any(named: 'queryTimeout'),
              cancellationToken: any(named: 'cancellationToken'),
              cancellationReasonProvider: any(named: 'cancellationReasonProvider'),
            ),
          ).thenAnswer((_) => completer.future);

          dispatcher = RpcMethodDispatcher(
            streamingConnectionStringCache: rpcTestStreamingConnectionStringCache(),
            databaseGateway: mockGateway,
            healthService: _testHealthService(mockGateway),
            normalizerService: mockNormalizer,
            uuid: const Uuid(),
            authorizeSqlOperation: mockAuthorize,
            getClientTokenPolicy: mockGetClientTokenPolicy,
            getPolicyRateLimiter: _testDisabledGetPolicyRateLimiter,
            featureFlags: mockFeatureFlags,
            configRepository: mockConfigRepo,
            streamingGateway: mockStreamingGateway,
          );

          final dispatchFuture = dispatcher.dispatch(
            const RpcRequest(
              jsonrpc: '2.0',
              method: 'sql.execute',
              id: 'req-1',
              params: {'sql': 'SELECT * FROM users'},
            ),
            'agent-1',
            streamEmitter: _stubRpcStreamEmitter(),
          );

          await Future<void>.delayed(Duration.zero);

          final response = await dispatcher.dispatch(
            const RpcRequest(
              jsonrpc: '2.0',
              method: 'sql.cancel',
              id: 'req-cancel',
              params: {
                'request_id': 'req-1',
              },
            ),
            'agent-1',
          );

          expect(response.isSuccess, isTrue);
          final result = response.result as Map<String, dynamic>;
          expect(result['cancelled'], isTrue);
          expect(result['request_id'], equals('req-1'));
          verify(
            () => mockStreamingGateway.cancelActiveStream(
              executionId: any(named: 'executionId'),
            ),
          ).called(1);

          completer.complete(const Success(unit));
          await dispatchFuture;
        },
      );

      test(
        'should return executionNotFound when ids do not match active stream',
        () async {
          when(
            () => mockFeatureFlags.enableSocketStreamingChunks,
          ).thenReturn(true);
          when(
            () => mockFeatureFlags.enableSocketStreamingFromDb,
          ).thenReturn(true);
          when(
            () => mockFeatureFlags.enableSocketCancelMethod,
          ).thenReturn(true);
          when(() => mockStreamingGateway.hasActiveStream).thenReturn(true);

          final mockConfigRepo = MockAgentConfigRepository();
          final config = Config(
            id: 'cfg-1',
            driverName: 'SQL Server',
            odbcDriverName: 'ODBC Driver 17',
            connectionString: 'DSN=Test',
            username: 'u',
            databaseName: 'db',
            host: 'localhost',
            port: 1433,
            createdAt: DateTime.now(),
            updatedAt: DateTime.now(),
          );
          _stubAgentConfigRepository(mockConfigRepo, config);

          final completer = Completer<Result<void>>();
          when(
            () => mockStreamingGateway.executeQueryStream(
              any(),
              any(),
              any(),
              fetchSize: any(named: 'fetchSize'),
              chunkSizeBytes: any(named: 'chunkSizeBytes'),
              executionId: any(named: 'executionId'),
              queryTimeout: any(named: 'queryTimeout'),
              cancellationToken: any(named: 'cancellationToken'),
              cancellationReasonProvider: any(named: 'cancellationReasonProvider'),
            ),
          ).thenAnswer((_) => completer.future);

          dispatcher = RpcMethodDispatcher(
            streamingConnectionStringCache: rpcTestStreamingConnectionStringCache(),
            databaseGateway: mockGateway,
            healthService: _testHealthService(mockGateway),
            normalizerService: mockNormalizer,
            uuid: const Uuid(),
            authorizeSqlOperation: mockAuthorize,
            getClientTokenPolicy: mockGetClientTokenPolicy,
            getPolicyRateLimiter: _testDisabledGetPolicyRateLimiter,
            featureFlags: mockFeatureFlags,
            configRepository: mockConfigRepo,
            streamingGateway: mockStreamingGateway,
          );

          final dispatchFuture = dispatcher.dispatch(
            const RpcRequest(
              jsonrpc: '2.0',
              method: 'sql.execute',
              id: 'req-stream',
              params: {'sql': 'SELECT * FROM users'},
            ),
            'agent-1',
            streamEmitter: _stubRpcStreamEmitter(),
          );

          await Future<void>.delayed(Duration.zero);

          final cancelResponse = await dispatcher.dispatch(
            const RpcRequest(
              jsonrpc: '2.0',
              method: 'sql.cancel',
              id: 'req-cancel',
              params: {'request_id': 'another-request'},
            ),
            'agent-1',
          );

          expect(cancelResponse.isError, isTrue);
          expect(
            cancelResponse.error!.code,
            equals(RpcErrorCode.executionNotFound),
          );
          verifyNever(() => mockStreamingGateway.cancelActiveStream());

          completer.complete(const Success(unit));
          await dispatchFuture;
        },
      );

      test(
        'should return invalidParams when cancel clientToken does not match stream owner',
        () async {
          when(
            () => mockFeatureFlags.enableClientTokenAuthorization,
          ).thenReturn(true);
          when(
            () => mockFeatureFlags.enableSocketStreamingChunks,
          ).thenReturn(true);
          when(
            () => mockFeatureFlags.enableSocketStreamingFromDb,
          ).thenReturn(true);
          when(
            () => mockFeatureFlags.enableSocketCancelMethod,
          ).thenReturn(true);
          when(() => mockStreamingGateway.hasActiveStream).thenReturn(true);
          when(
            () => mockAuthorize(
              token: any(named: 'token'),
              sql: any(named: 'sql'),
              preparedSql: any(named: 'preparedSql'),
              requestDatabase: any(named: 'requestDatabase'),
              requestId: any(named: 'requestId'),
              method: any(named: 'method'),
            ),
          ).thenAnswer((_) async => const Success(unit));

          final mockConfigRepo = MockAgentConfigRepository();
          final config = Config(
            id: 'cfg-1',
            driverName: 'SQL Server',
            odbcDriverName: 'ODBC Driver 17',
            connectionString: 'DSN=Test',
            username: 'u',
            databaseName: 'db',
            host: 'localhost',
            port: 1433,
            createdAt: DateTime.now(),
            updatedAt: DateTime.now(),
          );
          _stubAgentConfigRepository(mockConfigRepo, config);

          final completer = Completer<Result<void>>();
          when(
            () => mockStreamingGateway.executeQueryStream(
              any(),
              any(),
              any(),
              fetchSize: any(named: 'fetchSize'),
              chunkSizeBytes: any(named: 'chunkSizeBytes'),
              executionId: any(named: 'executionId'),
              queryTimeout: any(named: 'queryTimeout'),
              cancellationToken: any(named: 'cancellationToken'),
              cancellationReasonProvider: any(named: 'cancellationReasonProvider'),
            ),
          ).thenAnswer((_) => completer.future);

          dispatcher = RpcMethodDispatcher(
            streamingConnectionStringCache: rpcTestStreamingConnectionStringCache(),
            databaseGateway: mockGateway,
            healthService: _testHealthService(mockGateway),
            normalizerService: mockNormalizer,
            uuid: const Uuid(),
            authorizeSqlOperation: mockAuthorize,
            getClientTokenPolicy: mockGetClientTokenPolicy,
            getPolicyRateLimiter: _testDisabledGetPolicyRateLimiter,
            featureFlags: mockFeatureFlags,
            configRepository: mockConfigRepo,
            streamingGateway: mockStreamingGateway,
          );

          final dispatchFuture = dispatcher.dispatch(
            const RpcRequest(
              jsonrpc: '2.0',
              method: 'sql.execute',
              id: 'req-owned-stream',
              params: {'sql': 'SELECT * FROM users'},
            ),
            'agent-1',
            clientToken: 'owner-token',
            streamEmitter: _stubRpcStreamEmitter(),
          );

          await Future<void>.delayed(Duration.zero);

          final cancelResponse = await dispatcher.dispatch(
            const RpcRequest(
              jsonrpc: '2.0',
              method: 'sql.cancel',
              id: 'req-cancel-mismatch',
              params: {
                'request_id': 'req-owned-stream',
                'client_token': 'other-token',
              },
            ),
            'agent-1',
            clientToken: 'other-token',
          );

          expect(cancelResponse.isError, isTrue);
          expect(cancelResponse.error!.code, equals(RpcErrorCode.unauthorized));
          final data = cancelResponse.error!.data as Map<String, dynamic>;
          expect(data['reason'], equals('unauthorized'));
          expect(data['subreason'], equals('cancel_token_mismatch'));
          verifyNever(() => mockStreamingGateway.cancelActiveStream());

          completer.complete(const Success(unit));
          await dispatchFuture;
        },
      );
    });

    test(
      'cancelActiveStreamOnDisconnect should cancel gateway when active stream exists',
      () async {
        when(() => mockStreamingGateway.hasActiveStream).thenReturn(true);
        when(
          () => mockStreamingGateway.cancelActiveStream(
            reason: any(named: 'reason'),
          ),
        ).thenAnswer((_) async => const Success(unit));

        await dispatcher.cancelActiveStreamOnDisconnect();

        verify(
          () => mockStreamingGateway.cancelActiveStream(
            reason: StreamingCancelReason.socketDisconnect,
          ),
        ).called(1);
      },
    );

    test(
      'cancelActiveStreamOnDisconnect should do nothing when no active stream',
      () async {
        when(() => mockStreamingGateway.hasActiveStream).thenReturn(false);

        await dispatcher.cancelActiveStreamOnDisconnect();

        verifyNever(() => mockStreamingGateway.cancelActiveStream());
      },
    );
  });

  group('agent.getProfile additional scenarios', () {
    late MockFeatureFlags mockFeatureFlags;
    late MockDatabaseGateway mockGateway;
    late MockQueryNormalizerService mockNormalizer;
    late MockAuthorizeSqlOperation mockAuthorize;
    late MockGetClientTokenPolicy mockGetClientTokenPolicy;
    late MockStreamingDatabaseGateway mockStreamingGateway;
    late RpcMethodDispatcher dispatcher;

    setUp(() {
      mockGateway = MockDatabaseGateway();
      mockNormalizer = MockQueryNormalizerService();
      mockStreamingGateway = MockStreamingDatabaseGateway();
      mockAuthorize = MockAuthorizeSqlOperation();
      mockGetClientTokenPolicy = MockGetClientTokenPolicy();
      when(() => mockGetClientTokenPolicy.call(any())).thenAnswer(
        (_) async => const Success(
          ClientTokenPolicy(
            clientId: 'test-client',
            allTables: false,
            allViews: false,
            allPermissions: false,
            rules: [],
          ),
        ),
      );
      mockFeatureFlags = MockFeatureFlags();
      when(
        () => mockFeatureFlags.enableClientTokenAuthorization,
      ).thenReturn(false);
      when(
        () => mockFeatureFlags.enableClientTokenPolicyIntrospection,
      ).thenReturn(true);
      when(() => mockFeatureFlags.enableSocketIdempotency).thenReturn(false);
      when(
        () => mockFeatureFlags.enableSocketStreamingChunks,
      ).thenReturn(false);
      when(
        () => mockFeatureFlags.enableSocketStreamingFromDb,
      ).thenReturn(false);
      when(() => mockFeatureFlags.enableSocketTimeoutByStage).thenReturn(false);
      when(() => mockFeatureFlags.enableSocketCancelMethod).thenReturn(false);
      when(() => mockFeatureFlags.enableDashboardSqlInvestigationFeed).thenReturn(true);
      when(() => mockFeatureFlags.enableAgentActionRemoteAudit).thenReturn(false);

      dispatcher = RpcMethodDispatcher(
        streamingConnectionStringCache: rpcTestStreamingConnectionStringCache(),
        databaseGateway: mockGateway,
        healthService: _testHealthService(mockGateway),
        normalizerService: mockNormalizer,
        uuid: const Uuid(),
        authorizeSqlOperation: mockAuthorize,
        getClientTokenPolicy: mockGetClientTokenPolicy,
        getPolicyRateLimiter: _testDisabledGetPolicyRateLimiter,
        featureFlags: mockFeatureFlags,
        streamingGateway: mockStreamingGateway,
      );
    });

    test(
      'should return internalError when configRepository is not injected',
      () async {
        const request = RpcRequest(
          jsonrpc: '2.0',
          method: 'agent.getProfile',
          id: 'req-no-repo',
        );

        final response = await dispatcher.dispatch(request, 'agent-1');

        expect(response.isError, isTrue);
        expect(response.error!.code, equals(RpcErrorCode.internalError));
        final data = response.error!.data as Map<String, dynamic>;
        expect(data['reason'], equals('internal_error'));
      },
    );

    test(
      'should return internalError (not invalidParams) when repository is null',
      () async {
        const request = RpcRequest(
          jsonrpc: '2.0',
          method: 'agent.getProfile',
          id: 'req-no-repo-2',
        );

        final response = await dispatcher.dispatch(request, 'agent-1');

        expect(response.error!.code, isNot(equals(RpcErrorCode.invalidParams)));
        expect(response.error!.code, equals(RpcErrorCode.internalError));
      },
    );
  });
}
