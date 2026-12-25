import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:plug_agente/application/rpc/agent_action_remote_authorization_service.dart';
import 'package:plug_agente/application/rpc/agent_action_rpc_audit_operations.dart';
import 'package:plug_agente/application/rpc/agent_action_rpc_execution_operations.dart';
import 'package:plug_agente/application/rpc/agent_action_rpc_method_handler_support.dart';
import 'package:plug_agente/application/rpc/agent_action_rpc_remote_infrastructure.dart';
import 'package:plug_agente/application/use_cases/run_agent_action_locally.dart';
import 'package:plug_agente/application/use_cases/run_agent_action_via_remote_trigger.dart';
import 'package:plug_agente/core/config/feature_flags.dart';
import 'package:plug_agente/core/constants/agent_action_rpc_constants.dart';
import 'package:plug_agente/core/constants/agent_action_trigger_constants.dart';
import 'package:plug_agente/domain/actions/actions.dart';
import 'package:plug_agente/domain/entities/client_token_policy.dart';
import 'package:plug_agente/domain/protocol/protocol.dart';
import 'package:plug_agente/domain/repositories/i_idempotency_store.dart';
import 'package:result_dart/result_dart.dart';
import 'package:uuid/uuid.dart';

class MockFeatureFlags extends Mock implements FeatureFlags {}

class _CacheStore extends Mock implements IIdempotencyStore {}

class _GrantedPolicy extends Fake implements AgentActionRemoteAuthorizationService {
  _GrantedPolicy({this.includeScopes = true});

  final bool includeScopes;

  @override
  Future<({RpcResponse? denied, ClientTokenPolicy? policy})> authorizeIfNeeded({
    required RpcRequest request,
    required String? clientToken,
    required String authorizationSql,
    required String requiredAgentActionScope,
    required String actionIdForAllowlist,
  }) async => (
    denied: null,
    policy: ClientTokenPolicy(
      clientId: 'client',
      allTables: false,
      allViews: false,
      rules: const [],
      payload: {
        'agent_actions': <String, dynamic>{
          if (includeScopes) 'scopes': [requiredAgentActionScope],
          'action_ids': ['saved'],
        },
      },
    ),
  );

  @override
  Future<ClientTokenPolicy?> resolvePolicyForAudit({
    required String? clientToken,
    ClientTokenPolicy? fromAuthorization,
  }) async => fromAuthorization;
}

class MockRunAgentActionViaRemoteTrigger extends Mock implements RunAgentActionViaRemoteTrigger {}

class MockRunAgentActionLocally extends Mock implements RunAgentActionLocally {}

RpcResponse _invalidParams(
  RpcRequest request,
  String detail, {
  String? rpcReason,
  Map<String, dynamic> extraFields = const <String, dynamic>{},
}) {
  const code = RpcErrorCode.invalidParams;
  return RpcResponse.error(
    id: request.id,
    error: RpcError(
      code: code,
      message: RpcErrorCode.getMessage(code),
      data: RpcErrorCode.buildErrorData(
        code: code,
        technicalMessage: detail,
        correlationId: request.id?.toString(),
        reason: rpcReason ?? RpcErrorCode.getReason(code),
        extra: <String, dynamic>{
          'detail': detail,
          'method': request.method,
          ...extraFields,
        },
      ),
    ),
  );
}

RpcResponse _internalError(RpcRequest request, String detail) {
  const code = RpcErrorCode.internalError;
  return RpcResponse.error(
    id: request.id,
    error: RpcError(
      code: code,
      message: RpcErrorCode.getMessage(code),
      data: RpcErrorCode.buildErrorData(
        code: code,
        technicalMessage: detail,
        correlationId: request.id?.toString(),
        extra: <String, dynamic>{'detail': detail},
      ),
    ),
  );
}

AgentActionRpcExecutionOperations _buildOperations({
  required FeatureFlags featureFlags,
  RunAgentActionViaRemoteTrigger? remoteRunner,
  RunAgentActionLocally? localRunner,
  List<String?>? cacheReads,
  bool storeAvailable = true,
  AgentActionRemoteAuthorizationService? authorization,
}) {
  final support = AgentActionRpcMethodHandlerSupport(
    invalidParams: _invalidParams,
    internalError: _internalError,
    consumeIdempotentCacheIfAny: (_, key, _) async {
      cacheReads?.add(key);
      return null;
    },
    storeIdempotentSuccessIfApplicable:
        ({required request, required idempotencyKey, required idempotencyFingerprint, required response}) async {},
    runIdempotentExecution:
        ({
          required request,
          required idempotencyKey,
          required idempotencyFingerprint,
          required execute,
          idempotentCachePrefetched = false,
        }) async => execute(),
  );
  final infrastructure = AgentActionRpcRemoteInfrastructure(
    featureFlags: featureFlags,
    idempotencyStore: storeAvailable && cacheReads != null ? _CacheStore() : null,
    agentActionRemoteAuthorization: authorization,
    support: support,
  );
  final audit = AgentActionRpcAuditOperations(
    uuid: const Uuid(),
    featureFlags: featureFlags,
    infrastructure: infrastructure,
  );
  return AgentActionRpcExecutionOperations(
    infrastructure: infrastructure,
    audit: audit,
    runAgentActionLocally: localRunner,
    runAgentActionViaRemoteTrigger: remoteRunner,
  );
}

void main() {
  setUpAll(() {
    registerFallbackValue(
      const AgentActionExecutionRequest(
        actionId: 'action-1',
        source: AgentActionRequestSource.remoteHub,
        idempotencyKey: 'idem-1',
      ),
    );
  });

  group('AgentActionRpcExecutionOperations', () {
    late MockFeatureFlags featureFlags;

    setUp(() {
      featureFlags = MockFeatureFlags();
      when(() => featureFlags.enableAgentActions).thenReturn(true);
      when(() => featureFlags.enableRemoteAgentActions).thenReturn(true);
      when(() => featureFlags.enableAgentActionsMaintenanceMode).thenReturn(false);
      when(() => featureFlags.enableSocketIdempotency).thenReturn(false);
      when(() => featureFlags.enableSocketTimeoutByStage).thenReturn(false);
      when(() => featureFlags.enableAgentActionRemoteAudit).thenReturn(false);
    });

    Future<RpcResponse> sendAction({
      required String method,
      required String? credential,
      bool withDigest = true,
      bool includeScopes = true,
      List<String?>? cacheReads,
      List<String>? queuedIds,
    }) {
      final remote = MockRunAgentActionViaRemoteTrigger();
      final local = MockRunAgentActionLocally();
      final digest = withDigest ? 'a' * 64 : null;
      when(
        () => remote(
          actionId: 'saved',
          idempotencyKey: 'key',
          expectedDefinitionHash: digest,
          triggerId: any(named: 'triggerId'),
          requestedBy: any(named: 'requestedBy'),
          traceId: any(named: 'traceId'),
        ),
      ).thenAnswer((_) async {
        final execution = AgentActionExecution(
          id: 'queued',
          actionId: 'saved',
          actionType: AgentActionType.commandLine,
          status: AgentActionExecutionStatus.queued,
          requestedAt: DateTime.utc(2026),
          source: AgentActionRequestSource.remoteHub,
        );
        queuedIds?.add(execution.id);
        return Success(execution);
      });
      when(() => local.validateRemoteRun(any())).thenAnswer(
        (_) async =>
            const Success(AgentActionValidateRunSummary(actionId: 'saved', actionType: AgentActionType.commandLine)),
      );
      final run = method == 'agent.action.run';
      final operations = _buildOperations(
        featureFlags: featureFlags,
        remoteRunner: run ? remote : null,
        localRunner: local,
        authorization: _GrantedPolicy(includeScopes: includeScopes),
        cacheReads: cacheReads,
      );
      final request = RpcRequest(
        jsonrpc: '2.0',
        id: 1,
        method: method,
        params: <String, dynamic>{
          'action_id': 'saved',
          'idempotency_key': 'key',
          'expected_definition_hash': ?digest,
        },
      );
      return run
          ? operations.handleAgentActionRun(request, 'agent', credential)
          : operations.handleAgentActionValidateRun(request, 'agent', credential);
    }

    for (final method in ['agent.action.run', 'agent.action.validateRun']) {
      test('[fault injection] $method rejects a grant without a credential or operation scope', () async {
        final allowed = await sendAction(method: method, credential: 'credential');
        expect(allowed.isSuccess, isTrue);
        for (final rejected in [
          await sendAction(method: method, credential: null),
          await sendAction(method: method, credential: 'credential', includeScopes: false),
        ]) {
          expect(rejected.error?.code, RpcErrorCode.invalidParams);
          expect((rejected.error!.data as Map)['detail'], 'Guarded action requires Client authorization.');
        }
      });
    }

    test('only unguarded runs with caching enabled consult an available response store', () async {
      final reads = <String?>[];
      for (final (guarded, enabled) in [(true, true), (false, false), (false, true)]) {
        when(() => featureFlags.enableSocketIdempotency).thenReturn(enabled);
        final response = await sendAction(
          method: 'agent.action.run',
          credential: 'credential',
          withDigest: guarded,
          cacheReads: reads,
        );
        expect(response.isSuccess, isTrue);
        expect(reads, enabled && !guarded ? ['key'] : isEmpty);
      }
    });

    test('I/O requests never enter legacy run or validation paths', () async {
      final remote = MockRunAgentActionViaRemoteTrigger();
      final local = MockRunAgentActionLocally();
      final operations = _buildOperations(featureFlags: featureFlags, remoteRunner: remote, localRunner: local);
      for (final method in ['agent.action.run', 'agent.action.validateRun']) {
        final request = RpcRequest(
          jsonrpc: '2.0',
          id: 1,
          method: method,
          params: <String, dynamic>{
            'action_id': 'saved',
            'idempotency_key': 'key',
            'io': <String, dynamic>{'version': 1, 'mode': 'faithful', 'close_input': true},
          },
        );
        final response = method == 'agent.action.run'
            ? await operations.handleAgentActionRun(request, 'agent', 'credential')
            : await operations.handleAgentActionValidateRun(request, 'agent', 'credential');
        expect(response.isSuccess, isFalse);
        expect((response.error?.data as Map<String, dynamic>?)?['reason'], 'CAPABILITY_UNAVAILABLE');
      }
      verifyZeroInteractions(remote);
      verifyZeroInteractions(local);
    });

    test('run rejects invalid guards and missing Client authority before accepting an authorized retry', () async {
      when(() => featureFlags.enableClientTokenAuthorization).thenReturn(false);
      final remote = MockRunAgentActionViaRemoteTrigger();
      when(
        () => remote(
          actionId: 'saved',
          idempotencyKey: 'key',
          expectedDefinitionHash: any(named: 'expectedDefinitionHash'),
          triggerId: any(named: 'triggerId'),
          requestedBy: any(named: 'requestedBy'),
          traceId: any(named: 'traceId'),
        ),
      ).thenAnswer((_) async => Failure(ActionValidationFailure.withContext(message: 'Unexpected dispatch')));
      final operations = _buildOperations(featureFlags: featureFlags, remoteRunner: remote);
      final authorityErrors = <(int?, Object?)>[];
      for (final (digest, credential, detail) in [
        ('invalid', null, 'Invalid action definition guard'),
        ('a' * 64, null, 'Guarded action requires Client authorization.'),
        ('a' * 64, 'credential', 'Guarded action requires Client authorization.'),
      ]) {
        final response = await operations.handleAgentActionRun(
          RpcRequest(
            jsonrpc: '2.0',
            id: 1,
            method: 'agent.action.run',
            params: <String, dynamic>{
              'action_id': 'saved',
              'idempotency_key': 'key',
              'expected_definition_hash': digest,
            },
          ),
          'agent',
          credential,
        );
        final code = response.error?.code;
        final description = (response.error!.data as Map<String, dynamic>)['detail'];
        expect(code, RpcErrorCode.invalidParams);
        expect(description, detail);
        if (digest != 'invalid') authorityErrors.add((code, description));
      }
      verifyZeroInteractions(remote);
      final queuedIds = <String>[];
      final authorized = await sendAction(method: 'agent.action.run', credential: 'credential', queuedIds: queuedIds);
      final success = authorized.isSuccess;
      final executionId = (authorized.result as Map)['execution_id'];
      expect(success, isTrue);
      expect(executionId, 'queued');
      expect(authorityErrors[0], authorityErrors[1]);
      expect(success, queuedIds.isNotEmpty);
      expect(queuedIds, [executionId]);
    });

    test('handleAgentActionRun returns internal error when remote runner is not configured', () async {
      final operations = _buildOperations(featureFlags: featureFlags);

      final response = await operations.handleAgentActionRun(
        const RpcRequest(
          jsonrpc: '2.0',
          method: AgentActionRpcConstants.agentActionRunRpcMethodName,
          id: 1,
          params: <String, dynamic>{'action_id': 'action-1'},
        ),
        'agent-1',
        null,
      );

      expect(response.isSuccess, isFalse);
      expect(response.error?.code, RpcErrorCode.internalError);
      expect(
        (response.error?.data as Map<String, dynamic>?)?['detail'],
        contains('Remote agent action trigger dispatch is not configured'),
      );
    });

    test('handleAgentActionRun rejects missing action_id', () async {
      final remoteRunner = MockRunAgentActionViaRemoteTrigger();
      final operations = _buildOperations(
        featureFlags: featureFlags,
        remoteRunner: remoteRunner,
      );

      final response = await operations.handleAgentActionRun(
        const RpcRequest(
          jsonrpc: '2.0',
          method: AgentActionRpcConstants.agentActionRunRpcMethodName,
          id: 2,
          params: <String, dynamic>{},
        ),
        'agent-1',
        null,
      );

      expect(response.isSuccess, isFalse);
      expect(response.error?.code, RpcErrorCode.invalidParams);
      verifyNever(
        () => remoteRunner(
          actionId: any(named: 'actionId'),
          idempotencyKey: any(named: 'idempotencyKey'),
          triggerId: any(named: 'triggerId'),
          requestedBy: any(named: 'requestedBy'),
          traceId: any(named: 'traceId'),
        ),
      );
    });

    test('a missing key reaches remote validation without consulting the optional response cache', () async {
      when(() => featureFlags.enableSocketIdempotency).thenReturn(true);
      final remote = MockRunAgentActionViaRemoteTrigger();
      when(
        () => remote(
          actionId: 'saved',
          idempotencyKey: '',
          requestedBy: any(named: 'requestedBy'),
          traceId: any(named: 'traceId'),
        ),
      ).thenAnswer(
        (_) async => Failure(
          ActionValidationFailure.withContext(
            message: 'Remote agent action run requires an idempotency key.',
            code: AgentActionFailureCode.remoteIdempotencyRequired,
          ),
        ),
      );
      final cacheReads = <String?>[];
      final operations = _buildOperations(featureFlags: featureFlags, remoteRunner: remote, cacheReads: cacheReads);
      final response = await operations.handleAgentActionRun(
        const RpcRequest(
          jsonrpc: '2.0',
          method: 'agent.action.run',
          id: 19,
          params: <String, dynamic>{'action_id': 'saved'},
        ),
        'agent',
        null,
      );
      expect(response.error?.code, RpcErrorCode.invalidParams);
      expect(cacheReads, isEmpty);
      verifyNever(() => featureFlags.enableSocketIdempotency);
    });

    test('handleAgentActionRun returns sanitized execution without an optional cache store', () async {
      when(() => featureFlags.enableSocketIdempotency).thenReturn(true);
      final remoteRunner = MockRunAgentActionViaRemoteTrigger();
      final execution = AgentActionExecution(
        id: 'exec-ops-1',
        actionId: 'action-1',
        actionType: AgentActionType.commandLine,
        status: AgentActionExecutionStatus.queued,
        requestedAt: DateTime.utc(2026, 6, 11),
        source: AgentActionRequestSource.remoteHub,
        idempotencyKey: 'idem-ops',
        requestedBy: 'hub',
        traceId: 'trace-ops',
        redactionApplied: true,
      );
      when(
        () => remoteRunner(
          actionId: any(named: 'actionId'),
          idempotencyKey: any(named: 'idempotencyKey'),
          triggerId: any(named: 'triggerId'),
          requestedBy: any(named: 'requestedBy'),
          traceId: any(named: 'traceId'),
        ),
      ).thenAnswer((_) async => Success(execution));

      final reads = <String?>[];
      final operations = _buildOperations(
        featureFlags: featureFlags,
        remoteRunner: remoteRunner,
        cacheReads: reads,
        storeAvailable: false,
      );

      final response = await operations.handleAgentActionRun(
        const RpcRequest(
          jsonrpc: '2.0',
          method: AgentActionRpcConstants.agentActionRunRpcMethodName,
          id: 3,
          params: <String, dynamic>{
            'action_id': 'action-1',
            'idempotency_key': 'idem-ops',
          },
          meta: RpcProtocolMeta(traceId: 'trace-ops', requestId: 'hub-req'),
        ),
        'agent-1',
        null,
      );

      expect(reads, isEmpty);
      expect(response.isSuccess, isTrue);
      final result = response.result! as Map<String, dynamic>;
      expect(result['execution_id'], 'exec-ops-1');
      expect(result.containsKey('stdout_text'), isFalse);
    });

    test('handleAgentActionValidateRun rejects when no enabled remote trigger exists', () async {
      final remoteRunner = MockRunAgentActionViaRemoteTrigger();
      final localRunner = MockRunAgentActionLocally();
      when(
        () => remoteRunner.resolveEnabledRemoteTriggerId(
          actionId: any(named: 'actionId'),
          triggerId: any(named: 'triggerId'),
        ),
      ).thenAnswer(
        (_) async => Failure(
          ActionValidationFailure.withContext(
            message: 'Remote agent action run requires an enabled remote trigger.',
            code: AgentActionFailureCode.remoteTriggerRequired,
            context: const {
              'reason': AgentActionTriggerConstants.remoteTriggerRequiredReason,
            },
          ),
        ),
      );

      final operations = _buildOperations(
        featureFlags: featureFlags,
        remoteRunner: remoteRunner,
        localRunner: localRunner,
      );

      final response = await operations.handleAgentActionValidateRun(
        const RpcRequest(
          jsonrpc: '2.0',
          method: AgentActionRpcConstants.agentActionValidateRunRpcMethodName,
          id: 4,
          params: <String, dynamic>{
            'action_id': 'action-1',
            'idempotency_key': 'idem-ops',
          },
        ),
        'agent-1',
        null,
      );

      expect(response.isSuccess, isFalse);
      expect(response.error?.code, RpcErrorCode.invalidParams);
      expect(
        (response.error?.data as Map<String, dynamic>?)?['reason'],
        AgentActionTriggerConstants.remoteTriggerRequiredReason,
      );
      verifyNever(() => localRunner.validateRemoteRun(any()));
    });

    test('handleAgentActionValidateRun calls validateRemoteRun after remote trigger admission', () async {
      final remoteRunner = MockRunAgentActionViaRemoteTrigger();
      final localRunner = MockRunAgentActionLocally();
      when(
        () => remoteRunner.resolveEnabledRemoteTriggerId(
          actionId: any(named: 'actionId'),
          triggerId: any(named: 'triggerId'),
        ),
      ).thenAnswer((_) async => const Success('remote-1'));
      when(() => localRunner.validateRemoteRun(any())).thenAnswer(
        (_) async => const Success(
          AgentActionValidateRunSummary(
            actionId: 'action-1',
            actionType: AgentActionType.commandLine,
          ),
        ),
      );

      final operations = _buildOperations(
        featureFlags: featureFlags,
        remoteRunner: remoteRunner,
        localRunner: localRunner,
      );

      final response = await operations.handleAgentActionValidateRun(
        const RpcRequest(
          jsonrpc: '2.0',
          method: AgentActionRpcConstants.agentActionValidateRunRpcMethodName,
          id: 5,
          params: <String, dynamic>{
            'action_id': 'action-1',
            'idempotency_key': 'idem-ops',
          },
        ),
        'agent-1',
        null,
      );

      expect(response.isSuccess, isTrue);
      final result = response.result! as Map<String, dynamic>;
      expect(result['valid'], isTrue);
      expect(result['action_id'], 'action-1');
      verify(() => localRunner.validateRemoteRun(any())).called(1);
    });
  });
}
