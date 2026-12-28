import 'package:plug_agente/application/mappers/failure_to_rpc_error_mapper.dart';
import 'package:plug_agente/application/rpc/guarded_query_handler.dart';
import 'package:plug_agente/application/rpc/idempotency_fingerprint.dart';
import 'package:plug_agente/application/rpc/sql_db_streaming_auto_policy.dart';
import 'package:plug_agente/application/rpc/sql_execute_materialized_result_policy.dart';
import 'package:plug_agente/application/rpc/sql_execute_params_reader.dart';
import 'package:plug_agente/application/rpc/sql_execute_result_mapper.dart';
import 'package:plug_agente/application/rpc/sql_materialized_streaming_promotion_policy.dart';
import 'package:plug_agente/application/rpc/sql_options_resolver.dart';
import 'package:plug_agente/application/rpc/sql_pagination_resolver.dart';
import 'package:plug_agente/application/rpc/sql_rpc_client_token_gate.dart';
import 'package:plug_agente/application/rpc/sql_rpc_db_streaming_executor.dart';
import 'package:plug_agente/application/rpc/sql_rpc_failure_reporter.dart';
import 'package:plug_agente/application/rpc/sql_rpc_handler_support.dart';
import 'package:plug_agente/application/rpc/sql_rpc_materialized_streaming_executor.dart';
import 'package:plug_agente/application/rpc/sql_rpc_negotiated_capabilities.dart';
import 'package:plug_agente/application/rpc/sql_rpc_odbc_budget_runner.dart';
import 'package:plug_agente/application/services/query_normalizer_service.dart';
import 'package:plug_agente/core/config/feature_flags.dart';
import 'package:plug_agente/core/constants/connection_constants.dart';
import 'package:plug_agente/core/constants/rpc_sql_budget_constants.dart';
import 'package:plug_agente/core/utils/prepared_sql.dart';
import 'package:plug_agente/core/utils/split_sql_statements.dart' show sqlStatementsForClientTokenAuthorization;
import 'package:plug_agente/core/utils/sql_row_truncation.dart';
import 'package:plug_agente/domain/entities/expected_source.dart';
import 'package:plug_agente/domain/entities/expected_structure.dart';
import 'package:plug_agente/domain/entities/query_request.dart';
import 'package:plug_agente/domain/errors/failures.dart' as domain;
import 'package:plug_agente/domain/protocol/protocol.dart';
import 'package:plug_agente/domain/protocol/sql_query_guard.dart';
import 'package:plug_agente/domain/repositories/i_deprecation_metrics_collector.dart';
import 'package:plug_agente/domain/repositories/i_rpc_dispatch_metrics_collector.dart';
import 'package:plug_agente/domain/repositories/i_rpc_stream_emitter.dart';
import 'package:plug_agente/domain/validation/guarded_select.dart';
import 'package:plug_agente/domain/validation/restricted_read.dart';
import 'package:plug_agente/domain/validation/sql_validator.dart';
import 'package:uuid/uuid.dart';

/// Handles `sql.execute` RPC requests.
class SqlExecuteHandler {
  SqlExecuteHandler({
    required QueryNormalizerService normalizerService,
    required Uuid uuid,
    required FeatureFlags featureFlags,
    required SqlRpcMethodHandlerSupport support,
    required SqlRpcClientTokenGate clientTokenGate,
    required SqlRpcOdbcBudgetRunner odbcBudgetRunner,
    required SqlRpcDbStreamingExecutor dbStreamingExecutor,
    required SqlRpcMaterializedStreamingExecutor materializedStreamingExecutor,
    required Duration sqlExecuteTotalBudget,
    SqlDbStreamingAutoPolicy? dbStreamingAutoPolicy,
    SqlExecuteMaterializedResultPolicy? materializedResultPolicy,
    SqlMaterializedStreamingPromotionPolicy materializedStreamingPromotionPolicy =
        const SqlMaterializedStreamingPromotionPolicy(),
    IDeprecationMetricsCollector? deprecationMetrics,
    IRpcDispatchMetricsCollector? dispatchMetrics,
  }) : _normalizerService = normalizerService,
       _uuid = uuid,
       _featureFlags = featureFlags,
       _support = support,
       _clientTokenGate = clientTokenGate,
       _odbcBudgetRunner = odbcBudgetRunner,
       _dbStreamingExecutor = dbStreamingExecutor,
       _materializedStreamingExecutor = materializedStreamingExecutor,
       _dbStreamingAutoPolicy = dbStreamingAutoPolicy ?? SqlDbStreamingAutoPolicy(),
       _materializedResultPolicy = materializedResultPolicy ?? const SqlExecuteMaterializedResultPolicy(),
       _materializedStreamingPromotionPolicy = materializedStreamingPromotionPolicy,
       _sqlExecuteTotalBudgetDuration = sqlExecuteTotalBudget,
       _deprecationMetrics = deprecationMetrics,
       _dispatchMetrics = dispatchMetrics;

  final QueryNormalizerService _normalizerService;
  final Uuid _uuid;
  final FeatureFlags _featureFlags;
  final SqlRpcMethodHandlerSupport _support;
  final SqlRpcClientTokenGate _clientTokenGate;
  final SqlRpcOdbcBudgetRunner _odbcBudgetRunner;
  final SqlRpcDbStreamingExecutor _dbStreamingExecutor;
  final SqlRpcMaterializedStreamingExecutor _materializedStreamingExecutor;
  final SqlDbStreamingAutoPolicy _dbStreamingAutoPolicy;
  final SqlExecuteMaterializedResultPolicy _materializedResultPolicy;
  final SqlMaterializedStreamingPromotionPolicy _materializedStreamingPromotionPolicy;
  final Duration _sqlExecuteTotalBudgetDuration;
  final IDeprecationMetricsCollector? _deprecationMetrics;
  final IRpcDispatchMetricsCollector? _dispatchMetrics;
  final SqlExecuteResultMapper _resultMapper = const SqlExecuteResultMapper();
  final _guardedCursors = GuardedCursors();

  Future<RpcResponse> handleSqlExecute(
    RpcRequest request,
    String agentId,
    String? clientToken, {
    required TransportLimits limits,
    required Map<String, dynamic> negotiatedExtensions,
    IRpcStreamEmitter? streamEmitter,
  }) async {
    if (request.params is! Map<String, dynamic>) {
      return _support.invalidParams(request, 'params must be an object');
    }

    final params = request.params as Map<String, dynamic>;
    final guarded = SqlQueryGuard.requested(request.method, params);
    final describe = request.method == SqlQueryGuard.describeMethod;
    if (guarded) {
      final capability = describe ? SqlQueryGuard.describe : SqlQueryGuard.readOnly;
      if (!SqlQueryGuard.valid(request.method, request.id, params) ||
          !SqlQueryGuard.v1(negotiatedExtensions[capability]) ||
          !(describe ? _featureFlags.enableSqlDescribeQuery : _featureFlags.enableSqlReadOnly) ||
          clientToken != params['client_token'] ||
          !GuardedSelect.accepts(params['sql'] as String)) {
        return guardedQueryDenied(request);
      }
      if (describe && ((params['params'] as Map?)?.isNotEmpty == true || (params['sql'] as String).contains(':'))) {
        if (!SqlQueryGuard.v1(negotiatedExtensions['sqlDescribeQueryParams'])) return guardedQueryDenied(request);
        try {
          RestrictedRead.descriptionSql(params['sql'] as String, params['params'] as Map<String, dynamic>?);
        } on domain.ValidationFailure {
          return guardedQueryDenied(request);
        }
      }
    }
    final paramReader = SqlExecuteParamsReader(params);
    final sql = paramReader.sql;
    final maxRows = resolveMaxRows(params, limits.maxRows);
    // Always bound hub-originated sql.execute so a slow ODBC call cannot hold the
    // UI isolate and RPC slots indefinitely when the stage-timeout flag is off.
    final deadline = DateTime.now().add(_sqlExecuteTotalBudgetDuration);

    if (sql == null || sql.isEmpty) {
      return _support.invalidParams(request, 'sql is required');
    }
    final prepared = PreparedSql.parse(sql);
    final options = paramReader.options;
    if (options?['preserve_sql'] == true) {
      _deprecationMetrics?.recordPreserveSqlUsage(
        requestId: request.id?.toString(),
        method: request.method,
      );
    }
    final sqlHandlingModeResolution = resolveSqlHandlingMode(params);
    if (sqlHandlingModeResolution.hasError) {
      return _support.invalidParams(
        request,
        sqlHandlingModeResolution.errorMessage!,
      );
    }
    final sqlHandlingMode = sqlHandlingModeResolution.sqlHandlingMode!;
    final bindPage = guarded && !describe && SqlQueryGuard.v1(negotiatedExtensions['sqlGuardedPagination']);
    final cursors = bindPage ? _guardedCursors : null;
    var pageParams = params;
    if (cursors != null && options?.containsKey('cursor') == true) {
      final raw = cursors.open(options!['cursor'], agentId, params);
      if (raw == null) return guardedQueryDenied(request);
      pageParams = {
        ...params,
        'options': {...options, 'cursor': raw},
      };
    }
    final paginationResolution = sqlHandlingMode == SqlHandlingMode.preserve
        ? const ResolvedPagination()
        : resolvePagination(
            pageParams,
            sql,
            maxRows,
            negotiatedExtensions,
          );
    if (paginationResolution.hasError) {
      return _support.invalidParams(request, paginationResolution.errorMessage!);
    }
    final pagination = paginationResolution.pagination;
    final multiResultRequested = resolveMultiResult(params);
    final requestParameters = paramReader.boundParams;
    final database = paramReader.database;
    ExpectedSource? expectedSource;
    if (params.containsKey('expectedSource')) {
      try {
        expectedSource = ExpectedSource.fromJson(params['expectedSource']);
      } on Object {
        return _support.invalidParams(request, 'Invalid expected source identity.');
      }
      if (negotiatedExtensions['sourceIdentity'] != 1 ||
          database == null ||
          database.isEmpty ||
          clientToken == null ||
          clientToken.isEmpty ||
          multiResultRequested ||
          paramReader.idempotencyKey != null ||
          options?['prefer_db_streaming'] == true) {
        return _support.invalidParams(
          request,
          'Verified source requires sourceIdentity v1, database, token and uncached single-result execution.',
        );
      }
    }
    ExpectedStructure? expectedStructure;
    if (params.containsKey('expectedStructure')) {
      try {
        expectedStructure = ExpectedStructure.fromJson(params['expectedStructure']);
        if (expectedStructure.resources.any((r) => r.constraints != null) &&
            negotiatedExtensions['sourceConstraints'] != 1) {
          return _support.invalidParams(request, 'sourceConstraints v1 is required.');
        }
        if (expectedSource == null ||
            negotiatedExtensions['sourceSchema'] != 1 ||
            expectedStructure.resources.any(
              (r) => expectedSource!.dialect == 'firebird' ? r.resource.schema != null : r.resource.schema == null,
            )) {
          throw domain.ValidationFailure('Verified structure requires sourceSchema v1 and exact schemas.');
        }
      } on Object {
        return _support.invalidParams(request, 'Invalid or unsupported structural expectation.');
      }
    }
    final requestedTimeoutMs = resolveRequestedTimeoutMs(params);

    if (multiResultRequested && requestParameters != null && requestParameters.isNotEmpty) {
      return _support.invalidParams(
        request,
        'multi_result is not supported with named parameters',
      );
    }
    if (multiResultRequested && pagination != null) {
      return _support.invalidParams(
        request,
        'multi_result cannot be combined with pagination',
      );
    }

    if (guarded) {
      final query = QueryRequest(
        id: _uuid.v4(),
        agentId: agentId,
        query: sql,
        parameters: requestParameters,
        timestamp: DateTime.now(),
        pagination: pagination,
        materializedRowLimit: maxRows,
        sqlHandlingMode: sqlHandlingMode,
        sourceRpcRequestId: request.id.toString(),
        expectedSource: expectedSource,
        expectedStructure: expectedStructure,
        protection: describe ? QueryProtection.describe : QueryProtection.readOnly,
        guardedPagination: bindPage,
      );
      return GuardedQueryHandler(_support, _odbcBudgetRunner, _normalizerService, cursors: cursors).run(
        request,
        query,
        token: clientToken!,
        database: database!,
        deadline: deadline,
        timeoutMs: requestedTimeoutMs,
        maxRows: maxRows,
        limits: limits,
        extensions: negotiatedExtensions,
      );
    }
    final idempotencyKey = paramReader.idempotencyKey;
    final idempotencyFingerprint = await resolveIdempotencyFingerprintIfEnabled(
      enabled: _featureFlags.enableSocketIdempotency,
      idempotencyKey: idempotencyKey,
      method: request.method,
      params: params,
    );
    final idempotentEarly = await _support.consumeIdempotentCacheIfAny(
      request,
      idempotencyKey,
      idempotencyFingerprint ?? '',
    );
    if (idempotentEarly != null) {
      return idempotentEarly;
    }

    final validation = SqlValidator.validatePreparedSql(
      prepared,
      allowMultipleStatements: multiResultRequested,
    );
    if (validation.isError()) {
      final failure = validation.exceptionOrNull()! as domain.Failure;
      final rpcError = FailureToRpcErrorMapper.map(
        failure,
        instance: request.id?.toString(),
        useTimeoutByStage: _featureFlags.enableSocketTimeoutByStage,
      );
      SqlRpcFailureReporter.report(
        failure: failure,
        rpcError: rpcError,
        rpcMethod: 'sql.execute',
        sql: sql,
      );
      return RpcResponse.error(id: request.id, error: rpcError);
    }

    final authDenied = await _clientTokenGate.enforce(
      request: request,
      clientToken: clientToken,
      sqlStatements: multiResultRequested
          ? sqlStatementsForClientTokenAuthorization(sql)
          : [sql, ...?expectedStructure?.authorizationSql()],
      preparedStatements: multiResultRequested || expectedStructure != null ? null : [prepared],
      investigationSqlOnDeny: sql,
      requestDatabase: database,
      deadline: deadline,
      deduplicateEquivalentSql: multiResultRequested,
      skipEmptyAfterTrim: multiResultRequested,
      requireLiveSource: expectedSource != null,
    );
    if (authDenied != null) {
      return authDenied;
    }

    final queryRequest = QueryRequest(
      id: _uuid.v4(),
      agentId: agentId,
      query: sql,
      parameters: requestParameters,
      timestamp: DateTime.now(),
      pagination: pagination,
      expectMultipleResults: multiResultRequested,
      materializedRowLimit: pagination == null && !multiResultRequested && expectedSource == null ? maxRows : null,
      sqlHandlingMode: sqlHandlingMode,
      sourceRpcRequestId: request.id?.toString(),
      expectedSource: expectedSource,
      expectedStructure: expectedStructure,
    );

    return _support.runIdempotentExecution(
      request: request,
      idempotencyKey: idempotencyKey,
      idempotencyFingerprint: idempotencyFingerprint ?? '',
      idempotentCachePrefetched: true,
      execute: () async {
        final prefersDbStreaming = _dbStreamingAutoPolicy.prefersDbStreamingOverMaterialized(
          featureFlags: _featureFlags,
          queryRequest: queryRequest,
          sql: prepared.stripped,
          alreadyStripped: true,
          negotiatedExtensions: negotiatedExtensions,
          preferDbStreaming: options?['prefer_db_streaming'] == true,
          effectiveMaxRows: maxRows,
          limits: limits,
        );

        final explicitPreferDbStreaming = options?['prefer_db_streaming'] == true;
        final autoPreferDbStreaming =
            isStreamingResultsNegotiated(negotiatedExtensions) &&
            maxRows > ConnectionConstants.sqlExecuteMaterializedMaxRows;
        final preferDbStreamingForAttempt = explicitPreferDbStreaming || autoPreferDbStreaming;

        var streamingTry = await _dbStreamingExecutor.tryStreamingFromDb(
          request,
          queryRequest,
          sql,
          request.isNotification ? null : streamEmitter,
          limits: limits,
          deadline: deadline,
          timeoutMs: requestedTimeoutMs,
          negotiatedExtensions: negotiatedExtensions,
          preferDbStreaming: preferDbStreamingForAttempt,
          effectiveMaxRows: maxRows,
          clientToken: clientToken,
          database: database,
          preparedSql: multiResultRequested ? null : prepared,
        );
        if (!streamingTry.succeeded && !explicitPreferDbStreaming && (prefersDbStreaming || autoPreferDbStreaming)) {
          streamingTry = await _dbStreamingExecutor.tryStreamingFromDb(
            request,
            queryRequest,
            sql,
            request.isNotification ? null : streamEmitter,
            limits: limits,
            deadline: deadline,
            timeoutMs: requestedTimeoutMs,
            negotiatedExtensions: negotiatedExtensions,
            preferDbStreaming: true,
            effectiveMaxRows: maxRows,
            clientToken: clientToken,
            database: database,
            preparedSql: multiResultRequested ? null : prepared,
          );
        }
        final streamingFromDbResponse = streamingTry.response;
        if (streamingFromDbResponse != null) {
          return streamingFromDbResponse;
        }

        if (supportsStreamingChunks(negotiatedExtensions)) {
          final materializedFallbackGuard = _materializedResultPolicy.rejectIfMaterializedOdbcFallbackUnsafe(
            effectiveMaxRows: maxRows,
            limits: limits,
            negotiatedExtensions: negotiatedExtensions,
            prefersDbStreaming: prefersDbStreaming,
            requestId: request.id?.toString(),
            dbStreamingSkipReason: streamingTry.skipReason,
          );
          if (materializedFallbackGuard.isError()) {
            _dispatchMetrics?.recordSqlExecuteDbStreamingSkipped('materialized_odbc_fallback_rejected');
            final domainFailure = materializedFallbackGuard.exceptionOrNull()! as domain.Failure;
            final rpcError = FailureToRpcErrorMapper.map(
              domainFailure,
              instance: request.id?.toString(),
              useTimeoutByStage: _featureFlags.enableSocketTimeoutByStage,
            );
            SqlRpcFailureReporter.report(
              failure: domainFailure,
              rpcError: rpcError,
              rpcMethod: 'sql.execute',
              sql: sql,
            );
            return RpcResponse.error(id: request.id, error: rpcError);
          }
        }

        if (prefersDbStreaming) {
          _dispatchMetrics?.recordSqlExecuteDbStreamingSkipped('db_streaming_unavailable_fallback');
        }

        final result = await _odbcBudgetRunner.executeQuery(
          queryRequest,
          database: database,
          requestId: request.id?.toString(),
          deadline: deadline,
          timeoutMs: requestedTimeoutMs,
          effectiveMaxRows: maxRows,
          transportLimits: limits,
          negotiatedExtensions: negotiatedExtensions,
        );

        return result.fold<Future<RpcResponse>>(
          (queryResponse) async {
            final normalized = await _normalizerService.normalizeAsync(
              queryResponse,
              sqlHandlingMode: queryRequest.sqlHandlingMode,
            );

            final hasMultiResultSets = normalized.resultSets.isNotEmpty;
            var truncatedMulti = normalized;
            if (hasMultiResultSets) {
              truncatedMulti = _resultMapper.applyMaxRowsToMultiResultSets(
                normalized,
                maxRows,
              );
            }

            final limitedRows = hasMultiResultSets
                ? truncatedMulti.data
                : truncateSqlResultRows(normalized.data, maxRows);
            final wasTruncated = hasMultiResultSets
                ? _resultMapper.multiResultSetsWereTruncated(
                    normalized,
                    truncatedMulti,
                  )
                : limitedRows.length != normalized.data.length;
            final responseForWire = hasMultiResultSets ? truncatedMulti : normalized;
            final avoidMaterializedStreaming = _dbStreamingAutoPolicy.prefersDbStreamingOverMaterialized(
              featureFlags: _featureFlags,
              queryRequest: queryRequest,
              sql: prepared.stripped,
              alreadyStripped: true,
              negotiatedExtensions: negotiatedExtensions,
              preferDbStreaming: options?['prefer_db_streaming'] == true,
              effectiveMaxRows: maxRows,
              limits: limits,
            );
            // Do not scan SQL and rows if volume cannot affect the decision.
            final canStream =
                _featureFlags.enableSocketStreamingChunks &&
                streamEmitter != null &&
                !request.isNotification &&
                pagination == null &&
                !multiResultRequested &&
                !responseForWire.hasMultiResult &&
                !avoidMaterializedStreaming;
            final byRowCount = limitedRows.length > limits.streamingRowThreshold;
            final promotedByPayloadVolume =
                canStream &&
                !byRowCount &&
                SqlValidator.validatePreparedSelectQuery(prepared).isSuccess() &&
                _materializedStreamingPromotionPolicy.shouldPromote(rows: limitedRows, limits: limits);
            final useStreaming = canStream && (byRowCount || promotedByPayloadVolume);

            if (!useStreaming && avoidMaterializedStreaming && limitedRows.length > limits.streamingRowThreshold) {
              _dispatchMetrics?.recordSqlExecuteDbStreamingSkipped('materialized_streaming_avoided');
            }

            if (useStreaming) {
              if (promotedByPayloadVolume) {
                _dispatchMetrics?.recordSqlExecuteMaterializedPromotionToStreaming();
              }
              final streamingFallbackGuard = _materializedResultPolicy.rejectIfMaterializedStreamingFallbackUnsafe(
                rowCount: limitedRows.length,
                limits: limits,
                negotiatedExtensions: negotiatedExtensions,
                requestId: request.id?.toString(),
              );
              if (streamingFallbackGuard.isError()) {
                _dispatchMetrics?.recordSqlExecuteDbStreamingSkipped('materialized_streaming_fallback_rejected');
                final domainFailure = streamingFallbackGuard.exceptionOrNull()! as domain.Failure;
                final rpcError = FailureToRpcErrorMapper.map(
                  domainFailure,
                  instance: request.id?.toString(),
                  useTimeoutByStage: _featureFlags.enableSocketTimeoutByStage,
                );
                SqlRpcFailureReporter.report(
                  failure: domainFailure,
                  rpcError: rpcError,
                  rpcMethod: 'sql.execute',
                  sql: sql,
                );
                return RpcResponse.error(id: request.id, error: rpcError);
              }

              return _materializedStreamingExecutor.streamMaterializedResult(
                request: request,
                queryRequest: queryRequest,
                normalized: responseForWire,
                limitedRows: limitedRows,
                effectiveMaxRows: maxRows,
                wasTruncated: wasTruncated,
                limits: limits,
                streamEmitter: streamEmitter,
              );
            }

            final resultData = _resultMapper.buildExecuteResultData(
              responseForWire,
              startedAt: queryRequest.timestamp,
              finishedAt: responseForWire.timestamp,
              limitedRows: limitedRows,
              wasTruncated: wasTruncated,
              sqlHandlingMode: queryRequest.sqlHandlingMode,
              effectiveMaxRows: maxRows,
              forceMultiResultEnvelope: multiResultRequested,
              verifiedSource: expectedSource != null,
            );

            final rpcResponse = RpcResponse.success(
              id: request.id,
              result: resultData,
            );
            _dispatchMetrics?.recordSqlExecuteMaterializedResponse();
            return rpcResponse;
          },
          (failure) async {
            final domainFailure = failure as domain.Failure;
            if (domainFailure.context['reason'] == RpcSqlBudgetConstants.materializedResultTooLargeReason) {
              _dispatchMetrics?.recordSqlExecuteDbStreamingSkipped('materialized_result_too_large');
            }
            final rpcError = FailureToRpcErrorMapper.map(
              domainFailure,
              instance: request.id?.toString(),
              useTimeoutByStage: _featureFlags.enableSocketTimeoutByStage,
            );
            SqlRpcFailureReporter.report(
              failure: domainFailure,
              rpcError: rpcError,
              rpcMethod: 'sql.execute',
              sql: sql,
            );
            return RpcResponse.error(id: request.id, error: rpcError);
          },
        );
      },
    );
  }
}
