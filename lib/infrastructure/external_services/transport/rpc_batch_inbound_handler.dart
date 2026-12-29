import 'dart:async';

import 'package:plug_agente/core/config/feature_flags.dart';
import 'package:plug_agente/core/constants/agent_action_policy_defaults.dart';
import 'package:plug_agente/core/constants/agent_action_rpc_constants.dart';
import 'package:plug_agente/core/constants/connection_constants.dart';
import 'package:plug_agente/core/constants/rpc_batch_constants.dart';
import 'package:plug_agente/core/constants/rpc_batch_negotiation.dart';
import 'package:plug_agente/core/constants/rpc_inbound_constants.dart';
import 'package:plug_agente/core/logger/app_logger.dart';
import 'package:plug_agente/core/utils/pool_semaphore.dart';
import 'package:plug_agente/domain/errors/failures.dart' as domain;
import 'package:plug_agente/domain/protocol/action_io_rpc_call_context.dart';
import 'package:plug_agente/domain/protocol/protocol.dart';
import 'package:plug_agente/domain/protocol/rpc_wire_ack_id.dart';
import 'package:plug_agente/domain/protocol/sql_operation_capability.dart';
import 'package:plug_agente/domain/protocol/sql_query_guard.dart';
import 'package:plug_agente/domain/repositories/i_rpc_request_dispatcher.dart';
import 'package:plug_agente/domain/validation/sql_validator.dart';
import 'package:plug_agente/infrastructure/external_services/rpc_request_guard.dart';
import 'package:plug_agente/infrastructure/external_services/transport/authorization_decision_logger.dart';
import 'package:plug_agente/infrastructure/external_services/transport/payload_log_summarizer.dart';
import 'package:plug_agente/infrastructure/external_services/transport/rpc_inbound/rpc_inbound_request_context.dart';
import 'package:plug_agente/infrastructure/external_services/transport/rpc_inbound/rpc_outbound_response_admission.dart';
import 'package:plug_agente/infrastructure/external_services/transport/rpc_inbound_guard_mapping.dart';
import 'package:plug_agente/infrastructure/external_services/transport/rpc_inbound_response_enricher.dart';
import 'package:plug_agente/infrastructure/external_services/transport/rpc_inbound_validation_error_mapper.dart';
import 'package:plug_agente/infrastructure/external_services/transport/rpc_response_preparer.dart';
import 'package:plug_agente/infrastructure/metrics/metrics_collector.dart';
import 'package:plug_agente/infrastructure/validation/rpc_request_schema_validator.dart';

/// Processes inbound JSON-RPC batch requests after envelope decode.
class RpcBatchInboundHandler {
  RpcBatchInboundHandler({
    required FeatureFlags featureFlags,
    required ProtocolConfig Function() protocolProvider,
    required PayloadLogSummarizer logSummarizer,
    required RpcResponsePreparer responsePreparer,
    required AuthorizationDecisionLogger authorizationDecisionLogger,
    required IRpcRequestDispatcher dispatcher,
    required RpcRequestGuard requestGuard,
    required RpcRequestSchemaValidator schemaValidator,
    required String Function() agentIdProvider,
    required Future<void> Function(
      dynamic responseData, {
      Map<Object?, String> methodsById,
    })
    emitInboundRpcResponse,
    required Future<void> Function(String event, dynamic payload) emitEvent,
    required Future<void> Function(
      dynamic id,
      int code,
      String technicalMessage, {
      String? errorReason,
      Object? method,
    })
    sendSchemaValidationError,
    required Future<bool> Function(List<dynamic> data) validateBatchRequestJsonSchemasOrEmit,
    required bool Function(Map<String, dynamic> requestMap) hasNullIdCompatibilityViolation,
    Future<void> Function(
      dynamic responseData, {
      Map<Object?, String> methodsById,
      void Function()? onCompleted,
    })?
    emitInboundRpcResponseWithCompletion,
    RpcOutboundResponseAdmission? outboundResponseAdmission,
    MetricsCollector? metricsCollector,
    int Function()? poolSizeProvider,
    void Function(bool paused)? setHubSqlDashboardCapturePaused,
    RpcInboundResponseEnricher? responseEnricher,
  }) : _featureFlags = featureFlags,
       _protocolProvider = protocolProvider,
       _logSummarizer = logSummarizer,
       _responsePreparer = responsePreparer,
       _authorizationDecisionLogger = authorizationDecisionLogger,
       _dispatcher = dispatcher,
       _requestGuard = requestGuard,
       _schemaValidator = schemaValidator,
       _agentIdProvider = agentIdProvider,
       _emitInboundRpcResponse = emitInboundRpcResponse,
       _emitInboundRpcResponseWithCompletion = emitInboundRpcResponseWithCompletion,
       _emitEvent = emitEvent,
       _sendSchemaValidationError = sendSchemaValidationError,
       _validateBatchRequestJsonSchemasOrEmit = validateBatchRequestJsonSchemasOrEmit,
       _hasNullIdCompatibilityViolation = hasNullIdCompatibilityViolation,
       _outboundResponseAdmission =
           outboundResponseAdmission ?? RpcOutboundResponseAdmission(metricsCollector: metricsCollector),
       _metricsCollector = metricsCollector,
       _poolSizeProvider = poolSizeProvider ?? _defaultPoolSize,
       _setHubSqlDashboardCapturePaused = setHubSqlDashboardCapturePaused,
       _responseEnricher = responseEnricher;

  static int _defaultPoolSize() => ConnectionConstants.poolSize;

  final FeatureFlags _featureFlags;
  final ProtocolConfig Function() _protocolProvider;
  final PayloadLogSummarizer _logSummarizer;
  final RpcResponsePreparer _responsePreparer;
  final AuthorizationDecisionLogger _authorizationDecisionLogger;
  final IRpcRequestDispatcher _dispatcher;
  final RpcRequestGuard _requestGuard;
  final RpcRequestSchemaValidator _schemaValidator;
  final String Function() _agentIdProvider;
  final Future<void> Function(
    dynamic responseData, {
    Map<Object?, String> methodsById,
  })
  _emitInboundRpcResponse;
  final Future<void> Function(
    dynamic responseData, {
    Map<Object?, String> methodsById,
    void Function()? onCompleted,
  })?
  _emitInboundRpcResponseWithCompletion;
  final Future<void> Function(String event, dynamic payload) _emitEvent;
  final Future<void> Function(
    dynamic id,
    int code,
    String technicalMessage, {
    String? errorReason,
    Object? method,
  })
  _sendSchemaValidationError;
  final Future<bool> Function(List<dynamic> data) _validateBatchRequestJsonSchemasOrEmit;
  final bool Function(Map<String, dynamic> requestMap) _hasNullIdCompatibilityViolation;
  final RpcOutboundResponseAdmission _outboundResponseAdmission;
  final MetricsCollector? _metricsCollector;
  final int Function() _poolSizeProvider;
  final void Function(bool paused)? _setHubSqlDashboardCapturePaused;
  final RpcInboundResponseEnricher? _responseEnricher;

  /// Validates the batch envelope, dispatches each item independently, then
  /// emits the merged batch response (optionally preserving order based on the
  /// negotiated extension).
  Future<void> handleBatchRequest(
    List<dynamic> data, {
    bool Function()? isSessionCurrent,
  }) async {
    RpcOutboundResponseReservation? responseReservation;
    var responseReservationTransferred = false;
    if (_discardIfSessionStale(isSessionCurrent, 'rpc_batch_before_validation')) {
      return;
    }
    final pauseDashboardCapture = _shouldPauseDashboardCapture(data);
    if (pauseDashboardCapture) {
      _setHubSqlDashboardCapturePaused?.call(true);
    }
    try {
      try {
        if (data.isEmpty) {
          const code = RpcErrorCode.invalidRequest;
          final errorResponse = RpcResponse.error(
            id: null,
            error: RpcError(
              code: code,
              message: RpcErrorCode.getMessage(code),
              data: RpcErrorCode.buildErrorData(
                code: code,
                technicalMessage: RpcInboundConstants.batchRequestEmptyDetail,
                extra: {'detail': RpcInboundConstants.batchRequestEmptyDetail},
              ),
            ),
          );
          await _emitInboundRpcResponse(errorResponse);
          return;
        }

        if (_exceedsPayloadLimit(data)) {
          await _sendSchemaValidationError(
            null,
            RpcErrorCode.invalidPayload,
            RpcInboundConstants.batchRequestExceedsPayloadLimitTechnicalMessage,
          );
          return;
        }

        if (data.whereType<Map<String, dynamic>>().any((item) {
          final method = item['method'];
          final params = item['params'];
          return SqlQueryGuard.requested(method, params) ||
              SqlOperationCapability.isProtectedBatch(method, params) ||
              (method == AgentActionRpcConstants.agentActionRunRpcMethodName ||
                      method == AgentActionRpcConstants.agentActionValidateRunRpcMethodName) &&
                  params is Map &&
                  params.containsKey(AgentActionRpcConstants.expectedHash);
        })) {
          await _sendSchemaValidationError(
            null,
            RpcErrorCode.invalidRequest,
            'Protected SQL operations and guarded actions require a single request.',
          );
          return;
        }
        if (_featureFlags.enableSocketSchemaValidation) {
          final validation = _schemaValidator.validateBatch(
            data,
            limits: _protocolProvider().effectiveLimits,
          );
          if (validation.isError()) {
            final failure = validation.exceptionOrNull() as domain.Failure?;
            if (failure != null) {
              await _sendSchemaValidationError(
                data.whereType<Map<String, dynamic>>().firstOrNull?['id'],
                rpcInboundValidationFailureCode(failure),
                failure.message,
                method: data.whereType<Map<String, dynamic>>().firstOrNull?['method'],
              );
              return;
            }
          }
          if (!await _validateBatchRequestJsonSchemasOrEmit(data)) {
            return;
          }
        }

        for (final item in data) {
          if (item is! Map<String, dynamic>) {
            await _sendSchemaValidationError(
              null,
              RpcErrorCode.invalidRequest,
              RpcInboundConstants.eachBatchElementMustBeJsonObjectTechnicalMessage,
            );
            return;
          }
          if (!_responsePreparer.verifyIncomingSignature(item)) {
            await _sendSchemaValidationError(
              item['id'],
              RpcErrorCode.authenticationFailed,
              RpcInboundConstants.invalidPayloadSignatureTechnicalMessage,
              errorReason: RpcErrorCode.reasonInvalidSignature,
              method: item['method'],
            );
            return;
          }
        }

        final requests = data.map((e) => RpcRequest.fromJson(e as Map<String, dynamic>)).toList();

        for (final item in data.whereType<Map<String, dynamic>>()) {
          if (_hasNullIdCompatibilityViolation(item)) {
            await _sendSchemaValidationError(
              null,
              RpcErrorCode.invalidRequest,
              RpcInboundConstants.nullIdNotificationsCompatibilityTechnicalMessage,
              method: item['method'],
            );
            return;
          }
        }

        if (_discardIfSessionStale(isSessionCurrent, 'rpc_batch_before_ack')) {
          return;
        }
        if (_featureFlags.enableSocketDeliveryGuarantees) {
          await _emitBatchRequestAck(requests);
        }

        if (_featureFlags.enableSocketBatchStrictValidation) {
          final batch = RpcBatchRequest(requests);
          final validation = batch.validateStrict(
            maxSize: _protocolProvider().effectiveLimits.maxBatchSize,
          );
          switch (validation) {
            case RpcBatchDuplicateIds(:final duplicateIds):
              await _emitInboundRpcResponse(
                RpcResponse.error(
                  id: null,
                  error: RpcError(
                    code: RpcErrorCode.invalidRequest,
                    message: RpcErrorCode.getMessage(RpcErrorCode.invalidRequest),
                    data: RpcErrorCode.buildErrorData(
                      code: RpcErrorCode.invalidRequest,
                      technicalMessage: '${RpcBatchConstants.duplicateRequestIdsTechnicalMessagePrefix}$duplicateIds',
                      reason: RpcBatchConstants.duplicateRequestIdsReason,
                      extra: {'duplicate_ids': duplicateIds},
                    ),
                  ),
                ),
                methodsById: _methodsByIdForSqlRequests(requests),
              );
              return;
            case RpcBatchExceedsLimit(:final size, :final limit):
              await _emitInboundRpcResponse(
                RpcResponse.error(
                  id: null,
                  error: RpcError(
                    code: RpcErrorCode.invalidRequest,
                    message: RpcErrorCode.getMessage(RpcErrorCode.invalidRequest),
                    data: RpcErrorCode.buildErrorData(
                      code: RpcErrorCode.invalidRequest,
                      technicalMessage: '${RpcBatchConstants.exceedsLimitTechnicalMessagePrefix}$size > $limit',
                      reason: RpcBatchConstants.exceedsLimitReason,
                      extra: {'size': size, 'limit': limit},
                    ),
                  ),
                ),
                methodsById: _methodsByIdForSqlRequests(requests),
              );
              return;
            case RpcBatchValid():
              break;
          }
        }

        final readOnlyAgentActionCount = requests
            .where((request) => _isAgentActionBatchReadMethod(request.method))
            .length;
        final maxReadPerBatch = AgentActionPolicyDefaults.maxAgentActionReadRpcMethodsPerBatch;
        if (readOnlyAgentActionCount > maxReadPerBatch) {
          _metricsCollector?.recordRpcAgentActionBatchReadLimitRejected();
          await _emitInboundRpcResponse(
            RpcResponse.error(
              id: null,
              error: RpcError(
                code: RpcErrorCode.invalidRequest,
                message: RpcErrorCode.getMessage(RpcErrorCode.invalidRequest),
                data: RpcErrorCode.buildErrorData(
                  code: RpcErrorCode.invalidRequest,
                  technicalMessage:
                      '${AgentActionRpcConstants.jsonRpcBatchAgentActionReadLimitTechnicalMessagePrefix}'
                      '$readOnlyAgentActionCount > $maxReadPerBatch',
                  reason: AgentActionRpcConstants.jsonRpcBatchAgentActionReadLimitErrorReason,
                  extra: <String, Object?>{
                    'read_method_count': readOnlyAgentActionCount,
                    'limit': maxReadPerBatch,
                  },
                ),
              ),
            ),
          );
          return;
        }

        final responses = <({int index, RpcResponse response})>[];
        final responseMethodsById = <Object?, String>{};
        final pendingDispatches = <({int index, RpcRequest request})>[];

        for (var index = 0; index < requests.length; index++) {
          final request = requests[index];
          if (_isAgentActionBatchRejectedMethod(request.method)) {
            final errorResponse = _responsePreparer.buildErrorResponse(
              id: request.id,
              code: RpcErrorCode.invalidRequest,
              technicalMessage:
                  '${AgentActionRpcConstants.jsonRpcBatchMethodNotAllowedTechnicalMessagePrefix}'
                  '${request.method}'
                  '${AgentActionRpcConstants.jsonRpcBatchMethodNotAllowedTechnicalMessageSuffix}',
              errorReason: AgentActionRpcConstants.jsonRpcBatchMethodNotAllowedErrorReason,
            );
            if (!request.isNotification) {
              responses.add((index: index, response: errorResponse));
              responseMethodsById[request.id] = request.method;
            }
            continue;
          }

          final guardResult = _requestGuard.evaluate(request);
          if (guardResult != RpcRequestGuardResult.allow) {
            final errorResponse = _responsePreparer.buildErrorResponse(
              id: request.id,
              code: rpcInboundGuardResultToCode(guardResult),
              technicalMessage: rpcInboundGuardResultToTechnicalMessage(guardResult),
              errorReason: rpcInboundGuardResultToReason(guardResult),
              retryAfterMs: guardResult == RpcRequestGuardResult.rateLimited ? _requestGuard.retryAfterMs : null,
            );
            if (!request.isNotification) {
              responses.add((index: index, response: errorResponse));
              responseMethodsById[request.id] = request.method;
            }
            continue;
          }

          pendingDispatches.add((index: index, request: request));
        }

        if (pendingDispatches.isNotEmpty) {
          responseReservation = _outboundResponseAdmission.tryReserve();
          if (responseReservation == null) {
            for (final item in pendingDispatches) {
              if (item.request.isNotification) {
                continue;
              }
              responses.add((
                index: item.index,
                response: _responsePreparer.buildErrorResponse(
                  id: item.request.id,
                  code: RpcErrorCode.rateLimited,
                  technicalMessage: RpcInboundConstants.outboundResponseCapacityExceededTechnicalMessage(
                    _outboundResponseAdmission.maxOutstanding,
                  ),
                  errorReason: RpcInboundConstants.outboundResponseCapacityExceededReason,
                ),
              ));
              responseMethodsById[item.request.id] = item.request.method;
            }
          } else {
            final pendingRequests = pendingDispatches.map((entry) => entry.request).toList(growable: false);
            if (_shouldUseParallelBatchDispatch(pendingRequests)) {
              await _dispatchBatchItemsInParallel(
                pendingDispatches,
                responses,
                responseMethodsById,
                pendingRequests,
                isSessionCurrent,
              );
            } else {
              await _dispatchBatchItemsSequentially(
                pendingDispatches,
                responses,
                responseMethodsById,
                isSessionCurrent,
              );
            }
          }
        }

        if (responses.isEmpty || _discardIfSessionStale(isSessionCurrent, 'rpc_batch_before_response')) {
          return;
        }

        final orderedResponses = _supportsOrderedBatchResponses()
            ? (responses.toList()..sort((left, right) => left.index.compareTo(right.index)))
                  .map((entry) => entry.response)
                  .toList()
            : responses.map((entry) => entry.response).toList();
        final reservation = responseReservation;
        responseReservationTransferred = reservation != null;
        await _emitResponse(
          orderedResponses,
          methodsById: responseMethodsById,
          onCompleted: reservation?.release,
        );
      } on Exception catch (error, stackTrace) {
        AppLogger.error(
          'Error processing RPC batch request',
          error,
          stackTrace,
        );
        final errorResponse = RpcResponse.error(
          id: null,
          error: RpcError(
            code: RpcErrorCode.internalError,
            message: RpcErrorCode.getMessage(RpcErrorCode.internalError),
            data: RpcErrorCode.buildErrorData(
              code: RpcErrorCode.internalError,
              technicalMessage: RpcInboundConstants.unhandledBatchProcessingTechnicalMessage,
              extra: {'failure_code': RpcInboundConstants.unhandledBatchExceptionFailureCode},
            ),
          ),
        );
        try {
          await _emitInboundRpcResponse(errorResponse);
        } on Object catch (emitError, emitStack) {
          AppLogger.error(
            'Failed to emit batch error response',
            emitError,
            emitStack,
          );
        }
      }
    } finally {
      if (!responseReservationTransferred) {
        responseReservation?.release();
      }
      if (pauseDashboardCapture) {
        _setHubSqlDashboardCapturePaused?.call(false);
      }
    }
  }

  Future<void> _emitResponse(
    dynamic responseData, {
    Map<Object?, String> methodsById = const <Object?, String>{},
    void Function()? onCompleted,
  }) async {
    final completionEmitter = _emitInboundRpcResponseWithCompletion;
    if (completionEmitter != null) {
      await completionEmitter(
        responseData,
        methodsById: methodsById,
        onCompleted: onCompleted,
      );
      return;
    }
    await _emitInboundRpcResponse(responseData, methodsById: methodsById);
    onCompleted?.call();
  }

  bool _shouldPauseDashboardCapture(List<dynamic> data) {
    for (final item in data) {
      if (item is! Map) {
        continue;
      }
      if (item['method'] == 'sql.execute' || item['method'] == 'sql.executeBatch') {
        return true;
      }
    }
    return false;
  }

  Map<Object?, String> _methodsByIdForSqlRequests(List<RpcRequest> requests) {
    final methodsById = <Object?, String>{};
    for (final request in requests) {
      if (_isSqlAckBypassMethod(request.method)) {
        methodsById[request.id] = request.method;
      }
    }
    return methodsById;
  }

  bool _isSqlAckBypassMethod(String method) {
    return method == 'sql.execute' || method == 'sql.executeBatch';
  }

  bool _isAgentActionBatchRejectedMethod(String method) {
    return AgentActionRpcConstants.jsonRpcBatchDisallowedAgentActionMethods.contains(method);
  }

  bool _isAgentActionBatchReadMethod(String method) {
    return method == AgentActionRpcConstants.agentActionGetExecutionRpcMethodName ||
        method == AgentActionRpcConstants.agentActionValidateRunRpcMethodName;
  }

  bool _shouldUseParallelBatchDispatch(List<RpcRequest> requests) {
    final negotiation = _negotiatedParallelBatchDispatch();
    if (negotiation == null || !negotiation.enabled || requests.length < 2) {
      return false;
    }

    if (!_featureFlags.enableParallelJsonRpcBatchDispatch) {
      return false;
    }

    final hasSqlExecute = requests.any(
      (request) => request.method == RpcBatchConstants.parallelJsonRpcBatchSqlExecuteMethod,
    );
    if (hasSqlExecute) {
      if (!negotiation.selectOnlySqlExecute) {
        return false;
      }
      return _isSelectOnlySqlExecuteBatch(requests);
    }

    if (!_isMixedReadOnlyWhitelistBatch(requests)) {
      return false;
    }

    if (!_allRequestsShareSameMethod(requests)) {
      return negotiation.mixedReadOnlyMethods;
    }

    return true;
  }

  ParallelBatchDispatchNegotiation? _negotiatedParallelBatchDispatch() {
    return ParallelBatchDispatchNegotiation.fromNegotiatedExtensions(
      _protocolProvider().negotiatedExtensions,
    );
  }

  bool _allRequestsShareSameMethod(List<RpcRequest> requests) {
    if (requests.isEmpty) {
      return true;
    }
    final method = requests.first.method;
    for (final request in requests) {
      if (request.method != method) {
        return false;
      }
    }
    return true;
  }

  bool _isMixedReadOnlyWhitelistBatch(List<RpcRequest> requests) {
    for (final request in requests) {
      if (!RpcBatchConstants.parallelJsonRpcBatchDispatchAllowedMethods.contains(request.method)) {
        return false;
      }
    }
    return true;
  }

  bool _isSelectOnlySqlExecuteBatch(List<RpcRequest> requests) {
    for (final request in requests) {
      final sql = _extractSqlFromRpcParams(request.params);
      if (sql == null || !SqlValidator.isReadOnlyQuery(sql)) {
        return false;
      }
    }
    return true;
  }

  int _parallelBatchDispatchConcurrency(List<RpcRequest> requests) {
    final negotiatedMax =
        _negotiatedParallelBatchDispatch()?.maxConcurrency ??
        RpcBatchConstants.maxParallelJsonRpcBatchDispatchConcurrency;
    final inboundBudget = ConnectionConstants.maxConcurrentRpcHandlers;
    int concurrency;
    if (requests.any((request) => request.method == RpcBatchConstants.parallelJsonRpcBatchSqlExecuteMethod)) {
      concurrency = RpcBatchConstants.parallelJsonRpcBatchSqlExecuteConcurrencyForPoolSize(
        _poolSizeProvider(),
      ).clamp(1, negotiatedMax);
    } else {
      concurrency = negotiatedMax;
    }
    return concurrency.clamp(1, inboundBudget);
  }

  Future<void> _dispatchBatchItemsSequentially(
    List<({int index, RpcRequest request})> items,
    List<({int index, RpcResponse response})> responses,
    Map<Object?, String> responseMethodsById,
    bool Function()? isSessionCurrent,
  ) async {
    for (final item in items) {
      if (_discardIfSessionStale(isSessionCurrent, 'rpc_batch_before_dispatch')) {
        return;
      }
      final dispatchResult = await _executeBatchDispatchItem(
        index: item.index,
        request: item.request,
        isSessionCurrent: isSessionCurrent,
      );
      _recordBatchDispatchResult(
        dispatchResult,
        responses,
        responseMethodsById,
      );
    }
  }

  Future<void> _dispatchBatchItemsInParallel(
    List<({int index, RpcRequest request})> items,
    List<({int index, RpcResponse response})> responses,
    Map<Object?, String> responseMethodsById,
    List<RpcRequest> batchRequests,
    bool Function()? isSessionCurrent,
  ) async {
    final semaphore = PoolSemaphore(_parallelBatchDispatchConcurrency(batchRequests));
    final dispatchResults = await Future.wait(
      items.map((item) async {
        await semaphore.acquire();
        try {
          if (_discardIfSessionStale(isSessionCurrent, 'rpc_batch_before_dispatch')) {
            return null;
          }
          return await _executeBatchDispatchItem(
            index: item.index,
            request: item.request,
            isSessionCurrent: isSessionCurrent,
          );
        } finally {
          semaphore.release();
        }
      }),
    );

    for (final dispatchResult
        in dispatchResults.whereType<({int index, RpcResponse? response, Object? id, String method})>()) {
      _recordBatchDispatchResult(
        dispatchResult,
        responses,
        responseMethodsById,
      );
    }
  }

  Future<({int index, RpcResponse? response, Object? id, String method})> _executeBatchDispatchItem({
    required int index,
    required RpcRequest request,
    bool Function()? isSessionCurrent,
  }) async {
    try {
      if (_discardIfSessionStale(isSessionCurrent, 'rpc_batch_before_dispatch')) {
        return (index: index, response: null, id: request.id, method: request.method);
      }
      final clientToken = extractClientTokenFromRpcParams(request.params);
      final call = Zone.current[ActionIoRpcCallContext.zoneKey] as ActionIoRpcCallContext?;
      final protocol = _protocolProvider();
      final response = await runZoned(
        () => _dispatcher.dispatch(
          request,
          _agentIdProvider(),
          clientToken: clientToken,
          limits: _protocolProvider().effectiveLimits,
          negotiatedExtensions: protocol.negotiatedExtensions,
        ),
        zoneValues: {
          if (call != null)
            ActionIoRpcCallContext.zoneKey: call.withRequestBudget(
              request.meta,
              clockNegotiated: (protocol.negotiatedExtensions['agentActions'] as Map?)?['deadlineClock'] == 1,
            ),
        },
      );
      final tracedResponse = _responsePreparer.attachRequestTrace(request, response);
      final enrichedResponse =
          _responseEnricher?.enrichUnaryResponse(
            request: request,
            response: tracedResponse,
            negotiatedExtensions: _protocolProvider().negotiatedExtensions,
          ) ??
          tracedResponse;
      _authorizationDecisionLogger.log(
        request: request,
        response: enrichedResponse,
        clientToken: clientToken,
      );
      if (_featureFlags.enableSocketNotificationsContract && request.isNotification) {
        return (index: index, response: null, id: request.id, method: request.method);
      }
      return (index: index, response: enrichedResponse, id: request.id, method: request.method);
    } on Exception catch (error, stackTrace) {
      // A per-item exception must not discard all other batch responses.
      // Map to internalError for this specific request.id and continue.
      AppLogger.error(
        'Unhandled exception dispatching batch item ${request.id}',
        error,
        stackTrace,
      );
      if (request.isNotification) {
        return (index: index, response: null, id: request.id, method: request.method);
      }
      return (
        index: index,
        response: RpcResponse.error(
          id: request.id,
          error: RpcError(
            code: RpcErrorCode.internalError,
            message: RpcErrorCode.getMessage(RpcErrorCode.internalError),
            data: RpcErrorCode.buildErrorData(
              code: RpcErrorCode.internalError,
              technicalMessage: RpcInboundConstants.unhandledBatchProcessingTechnicalMessage,
              extra: {
                'failure_code': RpcInboundConstants.unhandledBatchExceptionFailureCode,
                'item_index': index,
              },
            ),
          ),
        ),
        id: request.id,
        method: request.method,
      );
    }
  }

  void _recordBatchDispatchResult(
    ({int index, RpcResponse? response, Object? id, String method}) dispatchResult,
    List<({int index, RpcResponse response})> responses,
    Map<Object?, String> responseMethodsById,
  ) {
    final response = dispatchResult.response;
    if (response == null) {
      return;
    }
    responses.add((index: dispatchResult.index, response: response));
    responseMethodsById[dispatchResult.id] = dispatchResult.method;
  }

  bool _discardIfSessionStale(bool Function()? isSessionCurrent, String reason) {
    if (isSessionCurrent == null || isSessionCurrent()) {
      return false;
    }
    _metricsCollector?.recordTransportStaleEventDropped(reason);
    return true;
  }

  Future<void> _emitBatchRequestAck(List<RpcRequest> requests) async {
    if (requests.isEmpty) return;
    final ids = <String>[];
    for (final request in requests) {
      final wireAckId = resolveRpcWireAckId(request);
      if (wireAckId != null) {
        ids.add(wireAckId);
      }
    }
    if (ids.isEmpty) return;
    final ackPayload = {
      'request_ids': ids,
      'received_at': DateTime.now().toIso8601String(),
    };
    await _emitEvent('rpc:batch_ack', ackPayload);
  }

  bool _exceedsPayloadLimit(dynamic payload) {
    final limit = _protocolProvider().effectiveLimits.maxDecodedPayloadBytes;
    return _logSummarizer.exceedsByteBudget(payload, limit);
  }

  bool _supportsOrderedBatchResponses() {
    final extensionValue = _protocolProvider().negotiatedExtensions['orderedBatchResponses'];
    if (extensionValue is bool) return extensionValue;
    return true;
  }

  String? _extractSqlFromRpcParams(dynamic params) {
    if (params is! Map<String, dynamic>) {
      return null;
    }
    final sql = params['sql'];
    return sql is String ? sql : null;
  }
}
