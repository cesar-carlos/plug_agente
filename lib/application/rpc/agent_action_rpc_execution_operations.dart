import 'package:plug_agente/application/mappers/failure_to_rpc_error_mapper.dart';
import 'package:plug_agente/application/rpc/agent_action_execution_rpc_mapper.dart';
import 'package:plug_agente/application/rpc/agent_action_get_execution_output_options.dart';
import 'package:plug_agente/application/rpc/agent_action_rpc_audit_operations.dart';
import 'package:plug_agente/application/rpc/agent_action_rpc_remote_infrastructure.dart';
import 'package:plug_agente/application/use_cases/cancel_agent_action_execution.dart';
import 'package:plug_agente/application/use_cases/get_agent_action_definition.dart';
import 'package:plug_agente/application/use_cases/get_agent_action_execution.dart';
import 'package:plug_agente/application/use_cases/run_agent_action_locally.dart';
import 'package:plug_agente/application/use_cases/run_agent_action_via_remote_trigger.dart';
import 'package:plug_agente/application/use_cases/slice_agent_action_captured_output.dart';
import 'package:plug_agente/core/constants/agent_action_captured_output_constants.dart';
import 'package:plug_agente/core/constants/agent_action_rpc_constants.dart';
import 'package:plug_agente/domain/actions/actions.dart';
import 'package:plug_agente/domain/entities/client_token_policy.dart';
import 'package:plug_agente/domain/entities/client_token_runtime_restrictions.dart';
import 'package:plug_agente/domain/errors/failures.dart' as domain;
import 'package:plug_agente/domain/protocol/protocol.dart';
import 'package:result_dart/result_dart.dart';

class AgentActionRpcExecutionOperations {
  AgentActionRpcExecutionOperations({
    required AgentActionRpcRemoteInfrastructure infrastructure,
    required AgentActionRpcAuditOperations audit,
    RunAgentActionLocally? runAgentActionLocally,
    RunAgentActionViaRemoteTrigger? runAgentActionViaRemoteTrigger,
    CancelAgentActionExecution? cancelAgentActionExecution,
    GetAgentActionExecution? getAgentActionExecution,
    SliceAgentActionCapturedOutput? sliceAgentActionCapturedOutput,
    GetAgentActionDefinition? getAgentActionDefinition,
  }) : _infrastructure = infrastructure,
       _audit = audit,
       _runAgentActionLocally = runAgentActionLocally,
       _runAgentActionViaRemoteTrigger = runAgentActionViaRemoteTrigger,
       _cancelAgentActionExecution = cancelAgentActionExecution,
       _getAgentActionExecution = getAgentActionExecution,
       _sliceAgentActionCapturedOutput = sliceAgentActionCapturedOutput,
       _getAgentActionDefinition = getAgentActionDefinition;

  final AgentActionRpcRemoteInfrastructure _infrastructure;
  final AgentActionRpcAuditOperations _audit;
  final RunAgentActionLocally? _runAgentActionLocally;
  final RunAgentActionViaRemoteTrigger? _runAgentActionViaRemoteTrigger;
  final CancelAgentActionExecution? _cancelAgentActionExecution;
  final GetAgentActionExecution? _getAgentActionExecution;
  final SliceAgentActionCapturedOutput? _sliceAgentActionCapturedOutput;
  final GetAgentActionDefinition? _getAgentActionDefinition;

  bool _hasGuardedAuthority(ClientTokenPolicy? policy, String actionId) {
    if (policy == null || policy.clientId.trim().isEmpty) return false;
    final restrictions = ClientTokenRuntimeRestrictions.fromPayload(policy.payload);
    return restrictions.hasAgentActionOperationScope && restrictions.actionIds.contains(actionId);
  }

  Future<RpcResponse> handleAgentActionRun(
    RpcRequest request,
    String agentId,
    String? clientToken,
  ) async {
    if (request.params is Map<String, dynamic> && (request.params as Map<String, dynamic>).containsKey('io')) {
      return _infrastructure.support.invalidParams(
        request,
        'Faithful I/O run admission is not available on this dispatcher.',
        rpcReason: 'CAPABILITY_UNAVAILABLE',
      );
    }
    final hadCredential = clientToken != null && clientToken.trim().isNotEmpty;
    final runner = _runAgentActionViaRemoteTrigger;
    var actionId = '';
    ClientTokenPolicy? tokenPolicyForAudit;
    late final RpcResponse response;
    if (runner == null) {
      response = _infrastructure.support.internalError(
        request,
        'Remote agent action trigger dispatch is not configured on this dispatcher.',
      );
    } else if (_infrastructure.agentActionRpcGateResponse(request) case final RpcResponse gated) {
      actionId = _infrastructure.trimmedAgentActionRpcStringParam(request, 'action_id') ?? '';
      await _audit.appendAgentActionRemoteAuditReceived(
        request: request,
        rpcMethod: AgentActionRpcConstants.agentActionRunRpcMethodName,
        credentialPresent: hadCredential,
        actionId: actionId.isEmpty ? null : actionId,
      );
      response = gated;
    } else {
      actionId = _infrastructure.trimmedAgentActionRpcStringParam(request, 'action_id') ?? '';
      await _audit.appendAgentActionRemoteAuditReceived(
        request: request,
        rpcMethod: AgentActionRpcConstants.agentActionRunRpcMethodName,
        credentialPresent: hadCredential,
        actionId: actionId.isEmpty ? null : actionId,
      );
      if (request.isNotification) {
        response = _infrastructure.support.invalidParams(
          request,
          '${request.method} requires a JSON-RPC id',
          rpcReason: AgentActionRpcConstants.remoteAgentActionNotificationNotAllowedRpcReason,
        );
      } else if (request.params is! Map<String, dynamic>) {
        response = _infrastructure.support.invalidParams(request, 'params must be an object');
      } else if (!AgentActionRpcConstants.validDefinitionGuard(request.params as Map<String, dynamic>)) {
        response = _infrastructure.support.invalidParams(request, 'Invalid action definition guard');
      } else if (actionId.isEmpty) {
        response = _infrastructure.support.invalidParams(request, 'params.action_id is required');
      } else {
        final params = request.params as Map<String, dynamic>;
        final idempotencyKey = (params['idempotency_key'] as String?)?.trim() ?? '';
        final auth = await _infrastructure.authorizeAgentActionClientTokenIfNeeded(
          request: request,
          clientToken: clientToken,
          authorizationSql: AgentActionRpcConstants.clientTokenAuthorizationSqlAgentActionRun,
          requiredAgentActionScope: AgentActionRpcConstants.agentActionsRunScope,
          actionIdForAllowlist: actionId,
        );
        tokenPolicyForAudit = auth.policy;
        if (auth.denied != null) {
          response = auth.denied!;
        } else if (params.containsKey(AgentActionRpcConstants.expectedHash) &&
            (!hadCredential || !_hasGuardedAuthority(auth.policy, actionId))) {
          response = _infrastructure.support.invalidParams(request, 'Guarded action requires Client authorization.');
        } else {
          final traceId = _infrastructure.resolvedRemoteAgentActionTraceId(request);
          final requestedBy = _infrastructure.resolvedRemoteAgentActionRequestedBy(request);
          String? idempotencyKeyForCache;
          var idempotencyFingerprint = '';
          RpcResponse? idempotentEarly;
          if (!params.containsKey(AgentActionRpcConstants.expectedHash) &&
              idempotencyKey.isNotEmpty &&
              _infrastructure.featureFlags.enableSocketIdempotency &&
              _infrastructure.idempotencyStore != null) {
            idempotencyKeyForCache = idempotencyKey;
            idempotencyFingerprint = await _infrastructure.resolveAgentActionRpcIdempotencyFingerprint(
              request,
              params,
            );
            idempotentEarly = await _infrastructure.support.consumeIdempotentCacheIfAny(
              request,
              idempotencyKeyForCache,
              idempotencyFingerprint,
            );
          }
          if (idempotentEarly != null) {
            response = idempotentEarly;
          } else {
            final rateLimited = _infrastructure.tryApplyAgentActionRemoteRateLimit(
              request: request,
              agentId: agentId,
              method: request.method,
              scopeActionId: actionId,
              clientToken: clientToken,
            );
            if (rateLimited != null) {
              response = rateLimited;
            } else {
              final triggerId = _infrastructure.trimmedAgentActionRpcStringParam(
                request,
                AgentActionRpcConstants.agentActionRpcParamTriggerId,
              );
              response = await _infrastructure.support.runIdempotentExecution(
                request: request,
                idempotencyKey: idempotencyKeyForCache,
                idempotencyFingerprint: idempotencyFingerprint,
                idempotentCachePrefetched: idempotencyKeyForCache != null,
                execute: () async {
                  final expected = params[AgentActionRpcConstants.expectedHash] as String?;
                  final result = expected == null
                      ? await runner(
                          actionId: actionId,
                          idempotencyKey: idempotencyKey,
                          triggerId: triggerId,
                          requestedBy: requestedBy,
                          traceId: traceId,
                        )
                      : await runner(
                          expectedDefinitionHash: expected,
                          actionId: actionId,
                          idempotencyKey: idempotencyKey,
                          triggerId: triggerId,
                          requestedBy: requestedBy,
                          traceId: traceId,
                        );
                  return result.fold<Future<RpcResponse>>(
                    (execution) async => RpcResponse.success(
                      id: request.id,
                      result: agentActionExecutionToGetExecutionResult(
                        execution,
                        exposeStdout: expected == null,
                        exposeStderr: expected == null,
                        sanitizeForRemoteHub: true,
                      ),
                    ),
                    (failure) async => RpcResponse.error(
                      id: request.id,
                      error: FailureToRpcErrorMapper.map(
                        failure as domain.Failure,
                        instance: request.id?.toString(),
                        useTimeoutByStage: _infrastructure.featureFlags.enableSocketTimeoutByStage,
                      ),
                    ),
                  );
                },
              );
            }
          }
        }
      }
    }

    final policyForAudit = await _infrastructure.resolveClientTokenPolicyForRemoteAuditRow(
      clientToken: clientToken,
      fromAuthorization: tokenPolicyForAudit,
    );
    return _audit.finishAgentActionRpcWithAudit(
      request: request,
      rpcMethod: AgentActionRpcConstants.agentActionRunRpcMethodName,
      actionId: actionId.isEmpty ? null : actionId,
      response: response,
      credentialPresent: hadCredential,
      resolvedClientTokenPolicy: policyForAudit,
    );
  }

  Future<RpcResponse> handleAgentActionValidateRun(
    RpcRequest request,
    String agentId,
    String? clientToken,
  ) async {
    if (request.params is Map<String, dynamic> && (request.params as Map<String, dynamic>).containsKey('io')) {
      return _infrastructure.support.invalidParams(
        request,
        'Faithful I/O run admission is not available on this dispatcher.',
        rpcReason: 'CAPABILITY_UNAVAILABLE',
      );
    }
    final hadCredential = clientToken != null && clientToken.trim().isNotEmpty;
    final runner = _runAgentActionLocally;
    var actionId = '';
    ClientTokenPolicy? tokenPolicyForAudit;
    late final RpcResponse response;
    if (runner == null) {
      response = _infrastructure.support.internalError(
        request,
        'Agent action execution is not configured on this dispatcher.',
      );
    } else if (_infrastructure.agentActionRpcGateResponse(request) case final RpcResponse gated) {
      actionId = _infrastructure.trimmedAgentActionRpcStringParam(request, 'action_id') ?? '';
      await _audit.appendAgentActionRemoteAuditReceived(
        request: request,
        rpcMethod: AgentActionRpcConstants.agentActionValidateRunRpcMethodName,
        credentialPresent: hadCredential,
        actionId: actionId.isEmpty ? null : actionId,
      );
      response = gated;
    } else {
      actionId = _infrastructure.trimmedAgentActionRpcStringParam(request, 'action_id') ?? '';
      await _audit.appendAgentActionRemoteAuditReceived(
        request: request,
        rpcMethod: AgentActionRpcConstants.agentActionValidateRunRpcMethodName,
        credentialPresent: hadCredential,
        actionId: actionId.isEmpty ? null : actionId,
      );
      if (request.isNotification) {
        response = _infrastructure.support.invalidParams(
          request,
          '${request.method} requires a JSON-RPC id',
          rpcReason: AgentActionRpcConstants.remoteAgentActionNotificationNotAllowedRpcReason,
        );
      } else if (request.params is! Map<String, dynamic>) {
        response = _infrastructure.support.invalidParams(request, 'params must be an object');
      } else if (!AgentActionRpcConstants.validDefinitionGuard(request.params as Map<String, dynamic>)) {
        response = _infrastructure.support.invalidParams(request, 'Invalid action definition guard');
      } else if (actionId.isEmpty) {
        response = _infrastructure.support.invalidParams(request, 'params.action_id is required');
      } else {
        final params = request.params as Map<String, dynamic>;
        final idempotencyKey = (params['idempotency_key'] as String?)?.trim() ?? '';
        final auth = await _infrastructure.authorizeAgentActionClientTokenIfNeeded(
          request: request,
          clientToken: clientToken,
          authorizationSql: AgentActionRpcConstants.clientTokenAuthorizationSqlAgentActionValidateRun,
          requiredAgentActionScope: AgentActionRpcConstants.agentActionsValidateRunScope,
          actionIdForAllowlist: actionId,
        );
        tokenPolicyForAudit = auth.policy;
        if (auth.denied != null) {
          response = auth.denied!;
        } else if (params.containsKey(AgentActionRpcConstants.expectedHash) &&
            (!hadCredential || !_hasGuardedAuthority(auth.policy, actionId))) {
          response = _infrastructure.support.invalidParams(request, 'Guarded action requires Client authorization.');
        } else if (await _remoteTriggerAdmissionGate(request: request, actionId: actionId)
            case final RpcResponse triggerDenied) {
          response = triggerDenied;
        } else {
          final rateLimited = _infrastructure.tryApplyAgentActionRemoteRateLimit(
            request: request,
            agentId: agentId,
            method: request.method,
            scopeActionId: actionId,
            clientToken: clientToken,
          );
          if (rateLimited != null) {
            response = rateLimited;
          } else {
            final traceId = _infrastructure.resolvedRemoteAgentActionTraceId(request);
            final requestedBy = _infrastructure.resolvedRemoteAgentActionRequestedBy(request);
            // validateRun does not use the RPC transport idempotency cache;
            // business-level idempotency remains inside validateRemoteRun.
            final expected = params[AgentActionRpcConstants.expectedHash] as String?;
            final result = await runner.validateRemoteRun(
              AgentActionExecutionRequest(
                actionId: actionId,
                source: AgentActionRequestSource.remoteHub,
                expectedDefinitionHash: expected,
                idempotencyKey: idempotencyKey,
                requestedBy: requestedBy,
                traceId: traceId,
              ),
            );
            response = await result.fold<Future<RpcResponse>>(
              (summary) async => RpcResponse.success(
                id: request.id,
                result: <String, dynamic>{
                  ...summary.toRpcResultJson(),
                  if (expected != null) 'definition_guard_version': 1,
                },
              ),
              (failure) async => RpcResponse.error(
                id: request.id,
                error: FailureToRpcErrorMapper.map(
                  failure as domain.Failure,
                  instance: request.id?.toString(),
                  useTimeoutByStage: _infrastructure.featureFlags.enableSocketTimeoutByStage,
                ),
              ),
            );
          }
        }
      }
    }

    final policyForAudit = await _infrastructure.resolveClientTokenPolicyForRemoteAuditRow(
      clientToken: clientToken,
      fromAuthorization: tokenPolicyForAudit,
    );
    return _audit.finishAgentActionRpcWithAudit(
      request: request,
      rpcMethod: AgentActionRpcConstants.agentActionValidateRunRpcMethodName,
      actionId: actionId.isEmpty ? null : actionId,
      response: response,
      credentialPresent: hadCredential,
      resolvedClientTokenPolicy: policyForAudit,
    );
  }

  Future<RpcResponse> handleAgentActionCancel(
    RpcRequest request,
    String agentId,
    String? clientToken,
  ) async {
    final hadCredential = clientToken != null && clientToken.trim().isNotEmpty;
    final cancel = _cancelAgentActionExecution;
    var executionId = '';
    var executionActionIdForAudit = '';
    ClientTokenPolicy? tokenPolicyForAudit;
    late final RpcResponse response;
    if (cancel == null) {
      response = _infrastructure.support.internalError(
        request,
        'Agent action cancel is not configured on this dispatcher.',
      );
    } else if (_infrastructure.agentActionRpcGateResponse(request) case final RpcResponse gated) {
      executionId = _infrastructure.trimmedAgentActionRpcStringParam(request, 'execution_id') ?? '';
      await _audit.appendAgentActionRemoteAuditReceived(
        request: request,
        rpcMethod: AgentActionRpcConstants.agentActionCancelRpcMethodName,
        credentialPresent: hadCredential,
        executionId: executionId.isEmpty ? null : executionId,
      );
      response = gated;
    } else {
      executionId = _infrastructure.trimmedAgentActionRpcStringParam(request, 'execution_id') ?? '';
      await _audit.appendAgentActionRemoteAuditReceived(
        request: request,
        rpcMethod: AgentActionRpcConstants.agentActionCancelRpcMethodName,
        credentialPresent: hadCredential,
        executionId: executionId.isEmpty ? null : executionId,
      );
      if (request.isNotification) {
        response = _infrastructure.support.invalidParams(
          request,
          '${request.method} requires a JSON-RPC id',
          rpcReason: AgentActionRpcConstants.remoteAgentActionNotificationNotAllowedRpcReason,
        );
      } else if (request.params is! Map<String, dynamic>) {
        response = _infrastructure.support.invalidParams(request, 'params must be an object');
      } else if (executionId.isEmpty) {
        response = _infrastructure.support.invalidParams(request, 'params.execution_id is required');
      } else {
        final trimmedCredential = clientToken?.trim();
        final needsAgentActionPolicyContext =
            _infrastructure.featureFlags.enableClientTokenAuthorization &&
            trimmedCredential != null &&
            trimmedCredential.isNotEmpty;
        RpcResponse? prefetchFailureResponse;
        if (needsAgentActionPolicyContext) {
          final lookup = _getAgentActionExecution;
          if (lookup == null) {
            prefetchFailureResponse = _infrastructure.support.internalError(
              request,
              'Agent action execution lookup is not configured on this dispatcher.',
            );
          } else {
            final prefetchResult = await lookup(
              executionId,
              hydrateCapturedOutput: false,
            );
            prefetchResult.fold(
              (execution) => executionActionIdForAudit = execution.actionId,
              (failure) => prefetchFailureResponse = RpcResponse.error(
                id: request.id,
                error: FailureToRpcErrorMapper.map(
                  failure as domain.Failure,
                  instance: request.id?.toString(),
                  useTimeoutByStage: _infrastructure.featureFlags.enableSocketTimeoutByStage,
                ),
              ),
            );
          }
        }
        if (prefetchFailureResponse != null) {
          response = prefetchFailureResponse!;
        } else {
          final auth = await _infrastructure.authorizeAgentActionClientTokenIfNeeded(
            request: request,
            clientToken: clientToken,
            authorizationSql: AgentActionRpcConstants.clientTokenAuthorizationSqlAgentActionCancel,
            requiredAgentActionScope: AgentActionRpcConstants.agentActionsCancelScope,
            actionIdForAllowlist: executionActionIdForAudit,
          );
          tokenPolicyForAudit = auth.policy;
          if (auth.denied != null) {
            response = auth.denied!;
          } else {
            if (executionActionIdForAudit.isEmpty) {
              final lookup = _getAgentActionExecution;
              if (lookup != null) {
                final actionIdLookup = await lookup(
                  executionId,
                  hydrateCapturedOutput: false,
                );
                actionIdLookup.fold(
                  (execution) => executionActionIdForAudit = execution.actionId,
                  (failure) => prefetchFailureResponse = _rpcResponseFromFailure(request, failure),
                );
              }
            }
            if (prefetchFailureResponse != null) {
              response = prefetchFailureResponse!;
            } else {
              final rateLimited = _infrastructure.tryApplyAgentActionRemoteRateLimit(
                request: request,
                agentId: agentId,
                method: request.method,
                scopeActionId: executionActionIdForAudit.isNotEmpty ? executionActionIdForAudit : executionId,
                clientToken: clientToken,
              );
              if (rateLimited != null) {
                response = rateLimited;
              } else {
                final result = await cancel(executionId);
                response = await result.fold(
                  (execution) async {
                    final correlated = await _infrastructure.withRpcCorrelationBackfill(execution, request);
                    if (executionActionIdForAudit.isEmpty) {
                      executionActionIdForAudit = correlated.actionId;
                    }
                    return RpcResponse.success(
                      id: request.id,
                      result: agentActionCancelToRpcResult(correlated, cancelled: true),
                    );
                  },
                  (failure) async => RpcResponse.error(
                    id: request.id,
                    error: FailureToRpcErrorMapper.map(
                      failure as domain.Failure,
                      instance: request.id?.toString(),
                      useTimeoutByStage: _infrastructure.featureFlags.enableSocketTimeoutByStage,
                    ),
                  ),
                );
              }
            }
          }
        }
      }
    }

    final policyForAudit = await _infrastructure.resolveClientTokenPolicyForRemoteAuditRow(
      clientToken: clientToken,
      fromAuthorization: tokenPolicyForAudit,
    );
    return _audit.finishAgentActionRpcWithAudit(
      request: request,
      rpcMethod: AgentActionRpcConstants.agentActionCancelRpcMethodName,
      actionId: executionActionIdForAudit.isEmpty ? null : executionActionIdForAudit,
      executionId: executionId.isEmpty ? null : executionId,
      response: response,
      credentialPresent: hadCredential,
      resolvedClientTokenPolicy: policyForAudit,
    );
  }

  Future<Result<Map<String, dynamic>>> agentActionGetExecutionRpcResult({
    required AgentActionExecution execution,
    required Map<String, dynamic> params,
  }) async {
    final outputOptions = await loadGetExecutionOutputOptions(
      params: params,
      execution: execution,
    );
    CapturedOutputUtf8Window? stdoutWindow;
    CapturedOutputUtf8Window? stderrWindow;
    final slice = _sliceAgentActionCapturedOutput;
    if (slice != null) {
      if (execution.stdoutStoredInChunks && outputOptions.exposeStdout) {
        final sliceResult = await slice(
          executionId: execution.id,
          stream: AgentActionCapturedOutputConstants.stdoutStream,
          offsetUtf8: outputOptions.paging.stdoutOffsetUtf8,
          maxBytes: outputOptions.paging.maxOutputBytesPerStream,
        );
        if (sliceResult.isError()) {
          return Failure(sliceResult.exceptionOrNull()! as domain.Failure);
        }
        stdoutWindow = sliceResult.getOrThrow();
      }
      if (execution.stderrStoredInChunks && outputOptions.exposeStderr) {
        final sliceResult = await slice(
          executionId: execution.id,
          stream: AgentActionCapturedOutputConstants.stderrStream,
          offsetUtf8: outputOptions.paging.stderrOffsetUtf8,
          maxBytes: outputOptions.paging.maxOutputBytesPerStream,
        );
        if (sliceResult.isError()) {
          return Failure(sliceResult.exceptionOrNull()! as domain.Failure);
        }
        stderrWindow = sliceResult.getOrThrow();
      }
    }

    final result = agentActionExecutionToGetExecutionResult(
      execution,
      paging: outputOptions.paging,
      exposeStdout: outputOptions.exposeStdout,
      exposeStderr: outputOptions.exposeStderr,
      sanitizeForRemoteHub: true,
      stdoutWindow: stdoutWindow,
      stderrWindow: stderrWindow,
    );
    // Check only exposed output after capture policy and redaction. A client
    // following next_offset must never receive an empty, nonterminal page.
    final output = result['output'] as Map<String, dynamic>;
    for (final stream in output.values) {
      if (stream case {'response_truncated': true, 'text': ''}) {
        return Failure(
          ActionValidationFailure.withContext(
            code: AgentActionFailureCode.outputWindowTooSmall,
            message: 'max_output_bytes cannot fit the next UTF-8 character. Request at least 4 bytes.',
          ),
        );
      }
    }
    return Success(result);
  }

  Future<RpcResponse> handleAgentActionGetExecution(
    RpcRequest request,
    String agentId,
    String? clientToken,
  ) async {
    final hadCredential = clientToken != null && clientToken.trim().isNotEmpty;
    final getExecution = _getAgentActionExecution;
    var executionId = '';
    var executionActionIdForAudit = '';
    ClientTokenPolicy? tokenPolicyForAudit;
    late final RpcResponse response;
    if (getExecution == null) {
      response = _infrastructure.support.internalError(
        request,
        'Agent action execution lookup is not configured on this dispatcher.',
      );
    } else if (_infrastructure.agentActionRpcGateResponse(request) case final RpcResponse gated) {
      executionId = _infrastructure.trimmedAgentActionRpcStringParam(request, 'execution_id') ?? '';
      await _audit.appendAgentActionRemoteAuditReceived(
        request: request,
        rpcMethod: AgentActionRpcConstants.agentActionGetExecutionRpcMethodName,
        credentialPresent: hadCredential,
        executionId: executionId.isEmpty ? null : executionId,
      );
      response = gated;
    } else {
      executionId = _infrastructure.trimmedAgentActionRpcStringParam(request, 'execution_id') ?? '';
      await _audit.appendAgentActionRemoteAuditReceived(
        request: request,
        rpcMethod: AgentActionRpcConstants.agentActionGetExecutionRpcMethodName,
        credentialPresent: hadCredential,
        executionId: executionId.isEmpty ? null : executionId,
      );
      if (request.isNotification) {
        response = _infrastructure.support.invalidParams(
          request,
          '${request.method} requires a JSON-RPC id',
          rpcReason: AgentActionRpcConstants.remoteAgentActionNotificationNotAllowedRpcReason,
        );
      } else if (request.params is! Map<String, dynamic>) {
        response = _infrastructure.support.invalidParams(request, 'params must be an object');
      } else if (executionId.isEmpty) {
        response = _infrastructure.support.invalidParams(request, 'params.execution_id is required');
      } else {
        final params = request.params as Map<String, dynamic>;
        final trimmedCredential = clientToken?.trim();
        final needsAgentActionPolicyContext =
            _infrastructure.featureFlags.enableClientTokenAuthorization &&
            trimmedCredential != null &&
            trimmedCredential.isNotEmpty;
        RpcResponse? prefetchFailureResponse;
        AgentActionExecution? cachedExecution;
        if (needsAgentActionPolicyContext) {
          final prefetchResult = await getExecution(
            executionId,
            hydrateCapturedOutput: false,
          );
          prefetchResult.fold(
            (execution) {
              cachedExecution = execution;
              executionActionIdForAudit = execution.actionId;
            },
            (failure) => prefetchFailureResponse = RpcResponse.error(
              id: request.id,
              error: FailureToRpcErrorMapper.map(
                failure as domain.Failure,
                instance: request.id?.toString(),
                useTimeoutByStage: _infrastructure.featureFlags.enableSocketTimeoutByStage,
              ),
            ),
          );
        }
        if (prefetchFailureResponse != null) {
          response = prefetchFailureResponse!;
        } else {
          final auth = await _infrastructure.authorizeAgentActionClientTokenIfNeeded(
            request: request,
            clientToken: clientToken,
            authorizationSql: AgentActionRpcConstants.clientTokenAuthorizationSqlAgentActionGetExecution,
            requiredAgentActionScope: AgentActionRpcConstants.agentActionsReadExecutionScope,
            actionIdForAllowlist: cachedExecution?.actionId ?? '',
          );
          tokenPolicyForAudit = auth.policy;
          if (auth.denied != null) {
            response = auth.denied!;
          } else {
            var loadedExecution = cachedExecution;
            RpcResponse? loadFailure;
            if (loadedExecution == null) {
              final loadResult = await getExecution(
                executionId,
                hydrateCapturedOutput: false,
              );
              if (loadResult.isError()) {
                loadFailure = _rpcResponseFromFailure(request, loadResult.exceptionOrNull()!);
              } else {
                loadedExecution = loadResult.getOrThrow();
              }
            }
            if (loadFailure != null) {
              response = loadFailure;
            } else {
              final executionForRpc = loadedExecution!;
              executionActionIdForAudit = executionForRpc.actionId;
              final rateLimited = _infrastructure.tryApplyAgentActionRemoteRateLimit(
                request: request,
                agentId: agentId,
                method: request.method,
                scopeActionId: executionForRpc.actionId,
                clientToken: clientToken,
              );
              if (rateLimited != null) {
                response = rateLimited;
              } else {
                final correlated = await _infrastructure.withRpcCorrelationBackfill(
                  executionForRpc,
                  request,
                );
                final resultMap = await agentActionGetExecutionRpcResult(
                  execution: correlated,
                  params: params,
                );
                response = resultMap.fold(
                  (result) => RpcResponse.success(
                    id: request.id,
                    result: result,
                  ),
                  (failure) => _rpcResponseFromFailure(request, failure),
                );
              }
            }
          }
        }
      }
    }

    final policyForAudit = await _infrastructure.resolveClientTokenPolicyForRemoteAuditRow(
      clientToken: clientToken,
      fromAuthorization: tokenPolicyForAudit,
    );
    return _audit.finishAgentActionRpcWithAudit(
      request: request,
      rpcMethod: AgentActionRpcConstants.agentActionGetExecutionRpcMethodName,
      actionId: executionActionIdForAudit.isEmpty ? null : executionActionIdForAudit,
      executionId: executionId.isEmpty ? null : executionId,
      response: response,
      credentialPresent: hadCredential,
      resolvedClientTokenPolicy: policyForAudit,
    );
  }

  Future<AgentActionGetExecutionOutputOptions> loadGetExecutionOutputOptions({
    required Map<String, dynamic> params,
    required AgentActionExecution execution,
  }) async {
    AgentActionCapturePolicy? capturePolicy;
    final getDefinition = _getAgentActionDefinition;
    if (getDefinition != null) {
      final definitionResult = await getDefinition(execution.actionId);
      if (definitionResult.isSuccess()) {
        capturePolicy = definitionResult.getOrThrow().policies.capture;
      }
    }

    return resolveAgentActionGetExecutionOutputOptions(
      params: params,
      capturePolicy: capturePolicy,
    );
  }

  Future<RpcResponse?> _remoteTriggerAdmissionGate({
    required RpcRequest request,
    required String actionId,
  }) async {
    final remoteTrigger = _runAgentActionViaRemoteTrigger;
    if (remoteTrigger == null) {
      return null;
    }

    final triggerResult = await remoteTrigger.resolveEnabledRemoteTriggerId(
      actionId: actionId,
      triggerId: _infrastructure.trimmedAgentActionRpcStringParam(request, 'trigger_id'),
    );
    if (triggerResult.isSuccess()) {
      return null;
    }

    return _rpcResponseFromFailure(request, triggerResult.exceptionOrNull()!);
  }

  RpcResponse _rpcResponseFromFailure(RpcRequest request, Object failure) {
    return RpcResponse.error(
      id: request.id,
      error: FailureToRpcErrorMapper.map(
        failure as domain.Failure,
        instance: request.id?.toString(),
        useTimeoutByStage: _infrastructure.featureFlags.enableSocketTimeoutByStage,
      ),
    );
  }
}
