import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:plug_agente/application/rpc/sql_cancel_handler.dart';
import 'package:plug_agente/application/rpc/sql_rpc_handler_support.dart';
import 'package:plug_agente/application/rpc/sql_streaming_coordinator.dart';
import 'package:plug_agente/core/config/feature_flags.dart';
import 'package:plug_agente/domain/errors/failures.dart' as domain;
import 'package:plug_agente/domain/protocol/protocol.dart';
import 'package:plug_agente/domain/repositories/i_sql_in_flight_execution_abort_port.dart';
import 'package:plug_agente/domain/repositories/i_streaming_database_gateway.dart';
import 'package:result_dart/result_dart.dart';

class _MockFeatureFlags extends Mock implements FeatureFlags {}

class _MockStreamingGateway extends Mock implements IStreamingDatabaseGateway {}

class _MockAbortPort extends Mock implements ISqlInFlightExecutionAbortPort {}

SqlRpcMethodHandlerSupport _support() {
  return SqlRpcMethodHandlerSupport(
    invalidParams: (request, detail, {rpcReason, extraFields = const {}}) => RpcResponse.error(
      id: request.id,
      error: RpcError(code: -32602, message: detail),
    ),
    methodNotFound: (request) => RpcResponse.error(
      id: request.id,
      error: const RpcError(code: -32601, message: 'not found'),
    ),
    executionNotFound: (request) => RpcResponse.error(
      id: request.id,
      error: const RpcError(code: -32109, message: 'execution not found'),
    ),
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
    buildMissingClientTokenFailure: () => domain.ConfigurationFailure('missing token'),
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
    effectiveStageTimeout: ({required deadline, required stageBudget}) => stageBudget,
  );
}

void main() {
  late _MockFeatureFlags featureFlags;
  late _MockAbortPort abortPort;

  setUp(() {
    featureFlags = _MockFeatureFlags();
    abortPort = _MockAbortPort();
    when(() => featureFlags.enableSocketCancelMethod).thenReturn(true);
    when(() => featureFlags.enableSocketTimeoutByStage).thenReturn(false);
    when(() => featureFlags.enableClientTokenAuthorization).thenReturn(false);
    when(() => abortPort.abortInFlightExecution(any())).thenAnswer((_) async => const Success(true));
  });

  test('cancels materialized execution via in-flight abort port', () async {
    final coordinator = SqlStreamingCoordinator(gateway: _MockStreamingGateway());
    coordinator.reserveRequestOwner(requestId: 'req-materialized');
    final handler = SqlCancelHandler(
      featureFlags: featureFlags,
      support: _support(),
      sqlStreamingCoordinator: coordinator,
      streamingGateway: _MockStreamingGateway(),
      inFlightAbortPort: abortPort,
    );

    final response = await handler.handleSqlCancel(
      const RpcRequest(jsonrpc: '2.0', id: 1, method: 'sql.cancel', params: {'request_id': 'req-materialized'}),
    );

    expect(response.error, isNull);
    final result = response.result as Map<String, dynamic>?;
    expect(result?['cancelled'], isTrue);
    expect(result?['via_in_flight_abort'], isTrue);
    verify(() => abortPort.abortInFlightExecution('req-materialized')).called(1);
  });

  test('returns execution not found when abort port reports nothing registered', () async {
    when(() => abortPort.abortInFlightExecution(any())).thenAnswer((_) async => const Success(false));
    final coordinator = SqlStreamingCoordinator(gateway: _MockStreamingGateway());
    coordinator.reserveRequestOwner(requestId: 'req-missing');

    final handler = SqlCancelHandler(
      featureFlags: featureFlags,
      support: _support(),
      sqlStreamingCoordinator: coordinator,
      streamingGateway: _MockStreamingGateway(),
      inFlightAbortPort: abortPort,
    );

    final response = await handler.handleSqlCancel(
      const RpcRequest(jsonrpc: '2.0', id: 1, method: 'sql.cancel', params: {'request_id': 'req-missing'}),
    );

    expect(response.error?.code, -32109);
    expect(response.result, isNull);
    verify(() => abortPort.abortInFlightExecution('req-missing')).called(1);
  });

  for (final token in [null, 'other-token']) {
    test('denies materialized cancellation with a ${token == null ? 'missing' : 'different'} credential', () async {
      when(() => featureFlags.enableClientTokenAuthorization).thenReturn(true);
      final coordinator = SqlStreamingCoordinator(gateway: _MockStreamingGateway());
      coordinator.reserveRequestOwner(requestId: 'req-owned', clientToken: 'owner-token');
      final handler = SqlCancelHandler(
        featureFlags: featureFlags,
        support: _support(),
        sqlStreamingCoordinator: coordinator,
        streamingGateway: _MockStreamingGateway(),
        inFlightAbortPort: abortPort,
      );

      final response = await handler.handleSqlCancel(
        RpcRequest(
          jsonrpc: '2.0',
          id: 1,
          method: 'sql.cancel',
          params: {'request_id': 'req-owned', 'client_token': ?token},
        ),
      );

      expect(response.error?.code, RpcErrorCode.unauthorized);
      verifyNever(() => abortPort.abortInFlightExecution(any()));
    });
  }

  test('accepts matching bearer credential for materialized cancellation', () async {
    when(() => featureFlags.enableClientTokenAuthorization).thenReturn(true);
    final coordinator = SqlStreamingCoordinator(gateway: _MockStreamingGateway());
    coordinator.reserveRequestOwner(requestId: 'req-owned', clientToken: 'Bearer owner-token');
    final handler = SqlCancelHandler(
      featureFlags: featureFlags,
      support: _support(),
      sqlStreamingCoordinator: coordinator,
      streamingGateway: _MockStreamingGateway(),
      inFlightAbortPort: abortPort,
    );

    final response = await handler.handleSqlCancel(
      const RpcRequest(
        jsonrpc: '2.0',
        id: 1,
        method: 'sql.cancel',
        params: {'request_id': 'req-owned', 'auth': 'owner-token'},
      ),
    );

    expect(response.error, isNull);
    verify(() => abortPort.abortInFlightExecution('req-owned')).called(1);
  });
}
