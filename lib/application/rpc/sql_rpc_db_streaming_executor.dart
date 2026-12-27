import 'package:plug_agente/application/mappers/failure_to_rpc_error_mapper.dart';
import 'package:plug_agente/application/rpc/sql_db_streaming_auto_policy.dart';
import 'package:plug_agente/application/rpc/sql_db_streaming_try_result.dart';
import 'package:plug_agente/application/rpc/sql_execute_result_mapper.dart';
import 'package:plug_agente/application/rpc/sql_options_resolver.dart';
import 'package:plug_agente/application/rpc/sql_rpc_failure_reporter.dart';
import 'package:plug_agente/application/rpc/sql_rpc_handler_support.dart';
import 'package:plug_agente/application/rpc/sql_rpc_negotiated_capabilities.dart';
import 'package:plug_agente/application/rpc/sql_rpc_stream_terminal_emitter.dart';
import 'package:plug_agente/application/rpc/sql_streaming_connection_string_cache.dart';
import 'package:plug_agente/application/rpc/sql_streaming_coordinator.dart';
import 'package:plug_agente/application/services/active_config_resolver.dart';
import 'package:plug_agente/application/services/query_normalizer_service.dart';
import 'package:plug_agente/application/validation/query_normalizer.dart';
import 'package:plug_agente/core/config/feature_flags.dart';
import 'package:plug_agente/core/config/odbc_stream_columnar_wire_config.dart';
import 'package:plug_agente/core/config/odbc_stream_wire_only_config.dart';
import 'package:plug_agente/core/constants/connection_constants.dart';
import 'package:plug_agente/core/constants/rpc_streaming_constants.dart';
import 'package:plug_agente/core/utils/batch_odbc_timeout.dart';
import 'package:plug_agente/core/utils/json_utf8_budget.dart';
import 'package:plug_agente/core/utils/prepared_sql.dart';
import 'package:plug_agente/domain/entities/config.dart';
import 'package:plug_agente/domain/entities/query_request.dart';
import 'package:plug_agente/domain/entities/query_response.dart';
import 'package:plug_agente/domain/errors/failures.dart' as domain;
import 'package:plug_agente/domain/protocol/protocol.dart';
import 'package:plug_agente/domain/query/prepared_query_execution.dart';
import 'package:plug_agente/domain/repositories/i_active_config_query_cache.dart';
import 'package:plug_agente/domain/repositories/i_agent_config_repository.dart';
import 'package:plug_agente/domain/repositories/i_config_connection_string_source.dart';
import 'package:plug_agente/domain/repositories/i_odbc_connection_settings.dart';
import 'package:plug_agente/domain/repositories/i_rpc_dispatch_metrics_collector.dart';
import 'package:plug_agente/domain/repositories/i_rpc_stream_emitter.dart';
import 'package:plug_agente/domain/repositories/i_streaming_database_gateway.dart';
import 'package:plug_agente/domain/streaming/i_streaming_named_parameter_preparer.dart';
import 'package:plug_agente/domain/streaming/streaming_cancel_reason.dart';
import 'package:plug_agente/domain/streaming/streaming_column_metadata.dart';
import 'package:plug_agente/domain/streaming/streaming_wire_chunk.dart';
import 'package:plug_agente/domain/validation/sql_validator.dart';
import 'package:uuid/uuid.dart';

class SqlRpcDbStreamingExecutor {
  SqlRpcDbStreamingExecutor({
    required FeatureFlags featureFlags,
    required SqlRpcMethodHandlerSupport support,
    required SqlStreamingCoordinator sqlStreamingCoordinator,
    required SqlDbStreamingAutoPolicy autoPolicy,
    required SqlRpcStreamTerminalEmitter terminalEmitter,
    required Uuid uuid,
    required Duration sqlExecuteTotalBudget,
    required IStreamingNamedParameterPreparer streamingNamedParameterPreparer,
    ActiveConfigResolver? activeConfigResolver,
    IAgentConfigRepository? configRepository,
    IActiveConfigQueryCache? configQueryCache,
    SqlStreamingConnectionStringCache? streamingConnectionStringCache,
    IConfigConnectionStringSource? connectionStringSource,
    IStreamingDatabaseGateway? streamingGateway,
    IRpcDispatchMetricsCollector? dispatchMetrics,
    IOdbcConnectionSettings? odbcConnectionSettings,
  }) : _featureFlags = featureFlags,
       _support = support,
       _sqlStreamingCoordinator = sqlStreamingCoordinator,
       _autoPolicy = autoPolicy,
       _terminalEmitter = terminalEmitter,
       _uuid = uuid,
       _sqlExecuteTotalBudget = sqlExecuteTotalBudget,
       _activeConfigResolver = activeConfigResolver,
       _configRepository = configRepository,
       _configQueryCache = configQueryCache,
       _streamingConnectionStringCache = _resolveStreamingConnectionStringCache(
         streamingConnectionStringCache: streamingConnectionStringCache,
         connectionStringSource: connectionStringSource,
       ),
       _streamingGateway = streamingGateway,
       _dispatchMetrics = dispatchMetrics,
       _odbcConnectionSettings = odbcConnectionSettings,
       _streamingNamedParameterPreparer = streamingNamedParameterPreparer;

  final FeatureFlags _featureFlags;
  final SqlRpcMethodHandlerSupport _support;
  final SqlStreamingCoordinator _sqlStreamingCoordinator;
  final SqlDbStreamingAutoPolicy _autoPolicy;
  final SqlRpcStreamTerminalEmitter _terminalEmitter;
  final Uuid _uuid;
  final Duration _sqlExecuteTotalBudget;
  final ActiveConfigResolver? _activeConfigResolver;
  final IAgentConfigRepository? _configRepository;
  final IActiveConfigQueryCache? _configQueryCache;
  final SqlStreamingConnectionStringCache _streamingConnectionStringCache;
  final IStreamingDatabaseGateway? _streamingGateway;
  final IRpcDispatchMetricsCollector? _dispatchMetrics;
  final IOdbcConnectionSettings? _odbcConnectionSettings;
  final IStreamingNamedParameterPreparer _streamingNamedParameterPreparer;

  static SqlStreamingConnectionStringCache _resolveStreamingConnectionStringCache({
    required SqlStreamingConnectionStringCache? streamingConnectionStringCache,
    required IConfigConnectionStringSource? connectionStringSource,
  }) {
    if (streamingConnectionStringCache != null) {
      return streamingConnectionStringCache;
    }
    if (connectionStringSource != null) {
      return SqlStreamingConnectionStringCache(connectionStringSource: connectionStringSource);
    }
    throw ArgumentError(
      'SqlRpcDbStreamingExecutor requires streamingConnectionStringCache or connectionStringSource.',
    );
  }

  /// Tries to stream directly from DB when enabled. Returns skip reason when falling back.
  Future<SqlDbStreamingTryResult> tryStreamingFromDb(
    RpcRequest request,
    QueryRequest queryRequest,
    String sql,
    IRpcStreamEmitter? streamEmitter, {
    required TransportLimits limits,
    required DateTime? deadline,
    required int timeoutMs,
    required Map<String, dynamic> negotiatedExtensions,
    required bool preferDbStreaming,
    required int effectiveMaxRows,
    String? clientToken,
    String? database,
    PreparedSql? preparedSql,
  }) async {
    if (queryRequest.expectedSource != null || queryRequest.protection != null) {
      return const SqlDbStreamingTryResult(skipReason: 'verified_source_dedicated_connection');
    }
    final sqlForPolicy = preparedSql?.stripped ?? sql;
    final alreadyStripped = preparedSql != null;
    final normalizedSql = _autoPolicy.normalizeSqlForDbStreaming(
      sqlForPolicy,
      alreadyStripped: alreadyStripped,
    );
    final autoStreamingReason = _autoPolicy.resolveAutoReason(
      featureFlags: _featureFlags,
      queryRequest: queryRequest,
      sql: sqlForPolicy,
      negotiatedExtensions: negotiatedExtensions,
      preferDbStreaming: preferDbStreaming,
      effectiveMaxRows: effectiveMaxRows,
      limits: limits,
      alreadyStripped: alreadyStripped,
    );
    final autoStreaming = autoStreamingReason != DbStreamingAutoReason.none;
    if (!supportsStreamingChunks(negotiatedExtensions)) {
      _dispatchMetrics?.recordSqlExecuteDbStreamingSkipped('streaming_chunks_not_negotiated');
      return const SqlDbStreamingTryResult(skipReason: 'streaming_chunks_not_negotiated');
    }
    if (request.isNotification) {
      _dispatchMetrics?.recordSqlExecuteDbStreamingSkipped('notification_request');
      return const SqlDbStreamingTryResult(skipReason: 'notification_request');
    }
    if (!_featureFlags.enableSocketStreamingFromDb ||
        (!_featureFlags.enableSocketStreamingChunks && !autoStreaming) ||
        streamEmitter == null) {
      _dispatchMetrics?.recordSqlExecuteDbStreamingSkipped('feature_or_emitter_unavailable');
      return const SqlDbStreamingTryResult(skipReason: 'feature_or_emitter_unavailable');
    }
    if (queryRequest.pagination != null) {
      _dispatchMetrics?.recordSqlExecuteDbStreamingSkipped('paginated_request');
      return const SqlDbStreamingTryResult(skipReason: 'paginated_request');
    }
    if (queryRequest.expectMultipleResults) {
      if (queryRequest.parameters?.isNotEmpty ?? false) {
        _dispatchMetrics?.recordSqlExecuteDbStreamingSkipped('multi_result_named_parameters');
        return const SqlDbStreamingTryResult(skipReason: 'multi_result_named_parameters');
      }
      final multiResult = await _tryMultiResultStreamingFromDb(
        request: request,
        queryRequest: queryRequest,
        sql: sql,
        streamEmitter: streamEmitter,
        limits: limits,
        deadline: deadline,
        timeoutMs: timeoutMs,
        negotiatedExtensions: negotiatedExtensions,
        effectiveMaxRows: effectiveMaxRows,
        clientToken: clientToken,
        database: database,
      );
      if (multiResult != null) {
        return SqlDbStreamingTryResult(response: multiResult);
      }
      return const SqlDbStreamingTryResult(skipReason: 'multi_result_skipped');
    }
    if (!preferDbStreaming &&
        _autoPolicy.shouldMaterializeBoundedDbStreaming(
          normalizedSql,
          effectiveMaxRows: effectiveMaxRows,
          limits: limits,
        )) {
      _dispatchMetrics?.recordSqlExecuteDbStreamingSkipped('bounded_request');
      return const SqlDbStreamingTryResult(skipReason: 'bounded_request');
    }
    final configResolver = _activeConfigResolver;
    final legacyRepository = _configRepository;
    final gateway = _streamingGateway;
    if ((configResolver == null && legacyRepository == null) || gateway == null) {
      _dispatchMetrics?.recordSqlExecuteDbStreamingSkipped('gateway_unavailable');
      return const SqlDbStreamingTryResult(skipReason: 'gateway_unavailable');
    }
    final streamingDiagnostics = gateway is IStreamingGatewayDiagnostics
        ? gateway as IStreamingGatewayDiagnostics
        : null;
    if (!_featureFlags.enableSocketStreamingChunks &&
        autoStreamingReason == DbStreamingAutoReason.prefer &&
        streamingDiagnostics?.getStreamingDiagnostics()['direct_limiter_saturated'] == true) {
      _dispatchMetrics?.recordSqlExecuteDbStreamingSkipped('direct_limiter_saturated_prefer_fallback');
      return const SqlDbStreamingTryResult(skipReason: 'direct_limiter_saturated_prefer_fallback');
    }
    var preparedExecution = OdbcPreparedQueryExecution(
      sql: sql,
      parameters: queryRequest.parameters,
    );
    if (queryRequest.parameters?.isNotEmpty ?? false) {
      final prepared = _streamingNamedParameterPreparer.prepare(
        sql: sql,
        parameters: queryRequest.parameters,
      );
      if (prepared.isError()) {
        _dispatchMetrics?.recordSqlExecuteDbStreamingSkipped('bound_parameters_invalid');
        return const SqlDbStreamingTryResult(skipReason: 'bound_parameters_invalid');
      }
      preparedExecution = prepared.getOrThrow();
    }
    final selectValidation = preparedSql == null
        ? SqlValidator.validateSelectQuery(sql)
        : SqlValidator.validatePreparedSelectQuery(preparedSql);
    if (selectValidation.isError()) {
      _dispatchMetrics?.recordSqlExecuteDbStreamingSkipped('non_select_sql');
      return const SqlDbStreamingTryResult(skipReason: 'non_select_sql');
    }

    final config = await _resolveStreamingConfig(
      configResolver: configResolver,
      legacyRepository: legacyRepository,
      configId: queryRequest.configId,
    );
    final connectionString = config == null
        ? ''
        : _streamingConnectionStringCache.resolve(
            config: config,
            databaseOverride: database,
          );
    if (config == null || connectionString.trim().isEmpty) {
      _dispatchMetrics?.recordSqlExecuteDbStreamingSkipped('config_unavailable');
      return const SqlDbStreamingTryResult(skipReason: 'config_unavailable');
    }
    if (!_autoPolicy.isDriverAllowed(config.driverName)) {
      _dispatchMetrics?.recordSqlExecuteDbStreamingSkipped('driver_not_allowed');
      return const SqlDbStreamingTryResult(skipReason: 'driver_not_allowed');
    }

    final streamId = 'stream-${queryRequest.id}';
    final executionId = _uuid.v4();
    var totalRows = 0;
    // Uncapped legacy streams are independent of the unary response limit.
    final params = request.params;
    final hasExplicitLimit = params is Map<String, dynamic> && requestedRowLimit(params) != null;
    var truncated = false;
    var chunkIndex = 0;
    var overflowed = false;
    List<Map<String, dynamic>>? columnMetadata;
    final activeStreamExecution = _sqlStreamingCoordinator.markStarted(
      streamId: streamId,
      requestId: request.id?.toString(),
      executionId: executionId,
      clientToken: clientToken,
    );

    try {
      final queryTimeout = mergeOdbcTimeout(
        stageTimeout: _support.effectiveStageTimeout(
          deadline: deadline,
          stageBudget: _sqlExecuteTotalBudget,
        ),
        timeoutMs: timeoutMs,
      );
      if (queryTimeout != null && queryTimeout <= Duration.zero) {
        return SqlDbStreamingTryResult(response: _expired(request));
      }
      final useColumnarWire = isOdbcStreamColumnarWireEnabled();
      final useWireOnly = resolveOdbcStreamWireOnlyEnabled(
        negotiatedExtensions: negotiatedExtensions,
      );
      final streamingParameters = preparedExecution.parameters;
      final streamingSql = preparedExecution.sql;
      Future<void> emitRows(List<Map<String, dynamic>> chunk, {Map<String, dynamic>? columnar}) async {
        if (truncated || overflowed) return;
        if (columnMetadata == null) {
          if (chunk.isNotEmpty) {
            columnMetadata = chunk.first.keys.map((k) => <String, dynamic>{'name': k, 'type': 'string'}).toList();
          } else if (columnar != null) {
            columnMetadata = buildStreamingColumnMetadataFromWireColumnar(columnar);
          }
        }
        // SQL Server and SQL Anywhere can return row maps even when wire-only was requested.
        final hasColumnarPayload = useColumnarWire && columnar != null;
        final available = hasColumnarPayload ? (columnar['row_count'] as int? ?? 0) : chunk.length;
        final remaining = effectiveMaxRows - totalRows;
        truncated = hasExplicitLimit && available > remaining;
        final effectiveRowCount = truncated ? remaining : available;
        // Skip zero-row frames so empty queries never register a stream
        // emitter (avoids complete-before-response slot leaks on the hub).
        if (effectiveRowCount <= 0) {
          return;
        }
        final size = limits.streamingChunkSize > 0
            ? limits.streamingChunkSize
            : TransportLimits.defaultStreamingChunkSize;
        for (var start = 0; start < effectiveRowCount && !overflowed; start += size) {
          final end = (start + size).clamp(0, effectiveRowCount);
          final split = truncated || effectiveRowCount > size;
          final accepted = await streamEmitter.emitChunk(
            RpcStreamChunk(
              streamId: streamId,
              requestId: request.id,
              chunkIndex: chunkIndex,
              rows: hasColumnarPayload
                  ? const []
                  : split
                  ? chunk.sublist(start, end)
                  : chunk,
              columnMetadata: chunkIndex == 0 ? columnMetadata : null,
              columnar: hasColumnarPayload && split ? _sliceColumnar(columnar, start, end) : columnar,
            ),
          );
          if (accepted) {
            totalRows += end - start;
            chunkIndex++;
          } else {
            overflowed = true;
            await gateway.cancelActiveStream(
              executionId: executionId,
              reason: StreamingCancelReason.backpressureOverflow,
            );
          }
        }
      }

      Future<void> emitWireChunk(StreamingWireChunk wireChunk) =>
          emitRows(wireChunk.rows, columnar: wireChunk.columnar);

      final streamResult = await gateway.executeQueryStream(
        streamingSql.trim(),
        connectionString,
        emitRows,
        onWireChunk: useColumnarWire ? emitWireChunk : null,
        parameters: streamingParameters,
        columnarWireOnly: useWireOnly,
        fetchSize: limits.streamingChunkSize,
        chunkSizeBytes:
            (_odbcConnectionSettings?.streamingChunkSizeKb ?? ConnectionConstants.defaultStreamingChunkSizeKb) * 1024,
        executionId: executionId,
        queryTimeout: queryTimeout,
        cancellationToken: activeStreamExecution.cancellationToken,
        cancellationReasonProvider: () => activeStreamExecution.cancelReason,
      );

      if (streamResult.isError()) {
        final failure = streamResult.exceptionOrNull()! as domain.Failure;
        final isBackpressure = failure.context['reason'] == RpcStreamingConstants.backpressureOverflowReason;
        await _terminalEmitter.emitTerminalComplete(
          streamEmitter: streamEmitter,
          streamId: streamId,
          requestId: request.id,
          totalRows: totalRows,
          status: isBackpressure ? StreamTerminalStatus.aborted : StreamTerminalStatus.error,
        );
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
        return SqlDbStreamingTryResult(
          response: RpcResponse.error(id: request.id, error: rpcError),
        );
      }

      if (overflowed) {
        await _terminalEmitter.emitTerminalComplete(
          streamEmitter: streamEmitter,
          streamId: streamId,
          requestId: request.id,
          totalRows: totalRows,
          status: StreamTerminalStatus.aborted,
        );
        return SqlDbStreamingTryResult(
          response: RpcResponse.error(
            id: request.id,
            error: RpcError(
              code: RpcErrorCode.resultTooLarge,
              message: RpcErrorCode.getMessage(RpcErrorCode.resultTooLarge),
              data: RpcErrorCode.buildErrorData(
                code: RpcErrorCode.resultTooLarge,
                technicalMessage:
                    'Streaming buffer overflowed: hub not consuming fast enough; '
                    'stream cancelled to avoid data loss.',
                correlationId: request.id?.toString(),
                subreason: RpcStreamingConstants.backpressureOverflowReason,
              ),
            ),
          ),
        );
      }

      final executionStartedAtUtc = queryRequest.timestamp.toUtc();
      final executionFinishedAtUtc = DateTime.now().toUtc();
      final startedAtIso = SqlExecuteResultMapper.executionTimestampUtcIso(executionStartedAtUtc);
      final finishedAtIso = SqlExecuteResultMapper.executionTimestampUtcIso(executionFinishedAtUtc);
      // Empty streams must not emit rpc:complete before rpc:response: the hub
      // only opens the stream route on response, so an early complete is
      // dropped and the subsequent stream_id response leaks a slot under
      // max_concurrent_streams=1 until idle TTL (~30s) — starving the next
      // streaming RPC (Colmeia E2E: 2nd/3rd sequential empty stream times out).
      // Use totalRows only: ODBC may still deliver an empty chunk frame
      // (chunkIndex > 0) for zero-row results.
      void recordDbStreamingSuccessMetrics() {
        if (autoStreaming && !_featureFlags.enableSocketStreamingChunks) {
          switch (autoStreamingReason) {
            case DbStreamingAutoReason.prefer:
              _dispatchMetrics?.recordSqlExecutePreferDbStreamingResponse();
            case DbStreamingAutoReason.largeMaxRows:
              _dispatchMetrics?.recordSqlExecuteAutoStreamingFromDbResponse();
            case DbStreamingAutoReason.allowlist:
              _dispatchMetrics?.recordSqlExecuteAutoStreamingFromDbResponse();
              _dispatchMetrics?.recordSqlExecuteAllowlistDbStreamingResponse();
            case DbStreamingAutoReason.sqlLength:
            case DbStreamingAutoReason.sqlSignal:
              _dispatchMetrics?.recordSqlExecuteAutoStreamingFromDbResponse();
            case DbStreamingAutoReason.none:
              break;
          }
        }
        _dispatchMetrics?.recordSqlExecuteStreamingFromDbResponse();
      }

      if (totalRows == 0) {
        // Unary success (no stream_id): still count as a DB-streaming path
        // win so allowlist/auto metrics match non-empty stream outcomes.
        recordDbStreamingSuccessMetrics();
        return SqlDbStreamingTryResult(
          response: RpcResponse.success(
            id: request.id,
            result: {
              'execution_id': executionId,
              'started_at': startedAtIso,
              'finished_at': finishedAtIso,
              'sql_handling_mode': queryRequest.sqlHandlingMode.name,
              'max_rows_handling': 'response_truncation',
              'effective_max_rows': effectiveMaxRows,
              'rows': <Map<String, dynamic>>[],
              'row_count': 0,
              'affected_rows': 0,
              ...?(columnMetadata != null ? {'column_metadata': columnMetadata} : null),
            },
          ),
        );
      }
      final deliveryError = await _terminalEmitter.finish(
        streamEmitter,
        RpcStreamComplete(
          streamId: streamId,
          requestId: request.id,
          totalRows: totalRows,
          affectedRows: totalRows,
          executionId: executionId,
          startedAt: startedAtIso,
          finishedAt: finishedAtIso,
        ),
      );
      if (deliveryError != null) return SqlDbStreamingTryResult(response: deliveryError);
      final dbStreamResponse = RpcResponse.success(
        id: request.id,
        result: {
          'stream_id': streamId,
          'execution_id': executionId,
          'started_at': startedAtIso,
          'finished_at': finishedAtIso,
          'sql_handling_mode': queryRequest.sqlHandlingMode.name,
          'max_rows_handling': 'response_truncation',
          'effective_max_rows': effectiveMaxRows,
          'rows': <Map<String, dynamic>>[],
          'row_count': 0,
          'affected_rows': totalRows,
          if (truncated) 'truncated': true,
          ...?(columnMetadata != null ? {'column_metadata': columnMetadata} : null),
        },
      );
      recordDbStreamingSuccessMetrics();
      return SqlDbStreamingTryResult(response: dbStreamResponse);
    } finally {
      _sqlStreamingCoordinator.markFinished(activeStreamExecution);
    }
  }

  Future<RpcResponse?> _tryMultiResultStreamingFromDb({
    required RpcRequest request,
    required QueryRequest queryRequest,
    required String sql,
    required IRpcStreamEmitter? streamEmitter,
    required TransportLimits limits,
    required DateTime? deadline,
    required int timeoutMs,
    required Map<String, dynamic> negotiatedExtensions,
    required int effectiveMaxRows,
    String? clientToken,
    String? database,
  }) async {
    if (!supportsStreamingChunks(negotiatedExtensions) ||
        !_featureFlags.enableSocketStreamingFromDb ||
        streamEmitter == null) {
      _dispatchMetrics?.recordSqlExecuteDbStreamingSkipped('multi_result_prerequisites_unmet');
      return null;
    }
    final gateway = _streamingGateway;
    if (gateway == null) {
      _dispatchMetrics?.recordSqlExecuteDbStreamingSkipped('multi_result_gateway_unavailable');
      return null;
    }

    final config = await _resolveStreamingConfig(
      configResolver: _activeConfigResolver,
      legacyRepository: _configRepository,
      configId: queryRequest.configId,
    );
    final connectionString = config == null
        ? ''
        : _streamingConnectionStringCache.resolve(
            config: config,
            databaseOverride: database,
          );
    if (config == null || connectionString.trim().isEmpty) {
      _dispatchMetrics?.recordSqlExecuteDbStreamingSkipped('multi_result_config_unavailable');
      return null;
    }

    final streamId = 'stream-${queryRequest.id}';
    final executionId = _uuid.v4();
    // A flat rpc:chunk has no ordered result-set or update-count boundary.
    // Fetch incrementally but return the existing bounded multi-result envelope.
    final buffer = _MultiResultBuffer(effectiveMaxRows, limits.maxDecodedPayloadBytes);
    final activeStreamExecution = _sqlStreamingCoordinator.markStarted(
      streamId: streamId,
      requestId: request.id?.toString(),
      executionId: executionId,
      clientToken: clientToken,
    );

    try {
      final queryTimeout = mergeOdbcTimeout(
        stageTimeout: _support.effectiveStageTimeout(
          deadline: deadline,
          stageBudget: _sqlExecuteTotalBudget,
        ),
        timeoutMs: timeoutMs,
      );
      if (queryTimeout != null && queryTimeout <= Duration.zero) return _expired(request);
      final streamResult = await gateway.executeMultiResultQueryStream(
        sql.trim(),
        connectionString,
        (chunk) async {
          if (buffer.overflowed) return;
          buffer.add(chunk);
          if (buffer.overflowed) {
            await gateway.cancelActiveStream(
              executionId: executionId,
              reason: StreamingCancelReason.backpressureOverflow,
            );
          }
        },
        executionId: executionId,
        queryTimeout: queryTimeout,
        cancellationToken: activeStreamExecution.cancellationToken,
        cancellationReasonProvider: () => activeStreamExecution.cancelReason,
      );

      if (buffer.overflowed) return _multiTooLarge(request);
      if (streamResult.isError()) {
        final failure = streamResult.exceptionOrNull()! as domain.Failure;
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

      final response = buffer.build(queryRequest, executionId);
      final payload = const SqlExecuteResultMapper().buildExecuteResultData(
        response,
        startedAt: queryRequest.timestamp,
        finishedAt: response.timestamp,
        limitedRows: response.data,
        wasTruncated: response.wasTruncated,
        sqlHandlingMode: queryRequest.sqlHandlingMode,
        effectiveMaxRows: effectiveMaxRows,
        forceMultiResultEnvelope: true,
      );
      final reply = RpcResponse.success(id: request.id, result: payload);
      if (!buffer.budget.fits(reply.toJson(), limits.maxDecodedPayloadBytes)) {
        return _multiTooLarge(request);
      }
      _dispatchMetrics?.recordSqlExecuteStreamingFromDbResponse();
      return reply;
    } finally {
      _sqlStreamingCoordinator.markFinished(activeStreamExecution);
    }
  }

  static Map<String, dynamic> _sliceColumnar(Map<String, dynamic> batch, int start, int end) => {
    ...batch,
    'row_count': end - start,
    'columns': [
      for (final column in (batch['columns'] as List<dynamic>).cast<Map<String, dynamic>>())
        {...column, 'values': (column['values'] as List<dynamic>).sublist(start, end)},
    ],
  };

  RpcResponse _multiTooLarge(RpcRequest request) => RpcResponse.error(
    id: request.id,
    error: RpcError(
      code: RpcErrorCode.resultTooLarge,
      message: RpcErrorCode.getMessage(RpcErrorCode.resultTooLarge),
      data: RpcErrorCode.buildErrorData(
        code: RpcErrorCode.resultTooLarge,
        technicalMessage: 'Multi-result response exceeds delivery limits. Execution may have occurred. Do not replay.',
        correlationId: request.id?.toString(),
      ),
    ),
  );

  RpcResponse _expired(RpcRequest request) => RpcResponse.error(
    id: request.id,
    error: FailureToRpcErrorMapper.map(
      domain.QueryExecutionFailure.withContext(
        message: 'Streaming SQL budget expired before dispatch',
        context: const {'timeout': true, 'timeout_stage': 'sql', 'stage': 'query'},
      ),
      instance: request.id?.toString(),
      useTimeoutByStage: _featureFlags.enableSocketTimeoutByStage,
    ),
  );

  Future<Config?> _resolveStreamingConfig({
    required ActiveConfigResolver? configResolver,
    required IAgentConfigRepository? legacyRepository,
    String? configId,
  }) async {
    final cache = _configQueryCache;
    if (cache != null) {
      final cached = await cache.resolveForDatabaseAccess(configId: configId);
      if (cached != null) {
        return cached;
      }
    }
    if (configResolver != null) {
      if (configId != null && configId.trim().isNotEmpty) {
        return (await configResolver.resolveExplicit(configId.trim())).getOrNull();
      }
      return (await configResolver.resolveActiveForDatabaseAccess()).getOrNull();
    }
    if (legacyRepository != null) {
      if (configId != null && configId.trim().isNotEmpty) {
        return (await legacyRepository.getById(configId.trim())).getOrNull();
      }
      return (await legacyRepository.getCurrentConfig()).getOrNull();
    }
    return null;
  }
}

/// Retains at most the requested rows per cursor and applies aggregate bounds
/// before publishing anything. Repeated native batches share one cursor.
final class _MultiResultBuffer {
  _MultiResultBuffer(this.maxRows, int maxBytes) : budget = SqlMultiResultBudget(maxBytes);
  final int maxRows;
  final SqlMultiResultBudget budget;
  final _sets = <List<Map<String, dynamic>>>[];
  final _metadata = <List<Map<String, dynamic>>?>[];
  final _order = <({int? set, int? count})>[];
  final _normalizer = QueryNormalizerService(QueryNormalizer());
  bool overflowed = false;
  bool _truncated = false;
  int _retained = 0;
  int? _affected;

  void add(StreamingWireChunk chunk) {
    final count = chunk.rowCountOnly;
    if (count != null) {
      if (_order.length >= 64) {
        overflowed = true;
        return;
      }
      _order.add((set: null, count: count));
      _affected = (_affected ?? 0) + count;
      return;
    }
    final index = chunk.resultSetIndex ?? 0;
    if (index == _sets.length) {
      if (_sets.length >= 32 || _order.length >= 64) {
        overflowed = true;
        return;
      }
      final metadata = chunk.columnMetadata;
      if (metadata != null && !budget._reserve(metadata)) {
        overflowed = true;
        return;
      }
      _sets.add([]);
      _metadata.add(chunk.columnMetadata);
      _order.add((set: index, count: null));
    }
    if (index != _sets.length - 1 || index < 0) {
      overflowed = true;
      return;
    }
    final target = _sets[index];
    final available = maxRows - target.length;
    if (chunk.rows.length > available) _truncated = true;
    if (available <= 0) return;
    final rows = chunk.rows.length <= available ? chunk.rows : chunk.rows.sublist(0, available);
    _retained += rows.length;
    if (_retained > ConnectionConstants.sqlExecuteMaterializedMaxRows) {
      overflowed = true;
      return;
    }
    // Preserve the original names and whitespace of the direct DB path.
    final converted = _normalizer.materializeRows(rows);
    if (!budget.append(target, converted)) overflowed = true;
  }

  QueryResponse build(QueryRequest request, String executionId) {
    final sets = [
      for (final (i, rows) in _sets.indexed)
        QueryResultSet(index: i, rows: rows, rowCount: rows.length, columnMetadata: _metadata[i]),
    ];
    final items = [
      for (final (i, item) in _order.indexed)
        if (item.set case final index?)
          QueryResponseItem.resultSet(index: i, resultSet: sets[index])
        else
          QueryResponseItem.rowCount(index: i, rowCount: item.count),
    ];
    return QueryResponse(
      id: executionId,
      requestId: request.id,
      agentId: request.agentId,
      data: sets.firstOrNull?.rows ?? const [],
      columnMetadata: sets.firstOrNull?.columnMetadata,
      affectedRows: _affected,
      wasTruncated: _truncated,
      timestamp: DateTime.now(),
      resultSets: sets,
      items: items,
    );
  }
}

/// Accounts for retained batches once. Only the buffer owns the target lists
/// until the response is built, so their JSON sizes stay valid across cursors.
final class SqlMultiResultBudget {
  SqlMultiResultBudget(int maxBytes)
    : _remaining = maxBytes.clamp(0, ConnectionConstants.sqlExecuteMaterializedMaxEstimatedBytes);

  int _remaining;
  static const _minCachedBytes = 1024;
  int _rowBytes = 0;
  final _contents = Map<Object, int>.identity();

  bool _reserve(Object value) {
    final bytes = jsonUtf8BytesWithinBudget(value, _remaining);
    if (bytes == null) return false;
    _remaining -= bytes;
    return true;
  }

  bool append(List<Map<String, dynamic>> target, List<Map<String, dynamic>> batch) {
    final before = _remaining;
    if (!_reserve(batch)) return false;
    if (batch.isEmpty) return true;
    // The final envelope already includes []. Add a comma between nonempty batches.
    final innerBytes = before - _remaining - 2;
    _rowBytes += innerBytes;
    _contents[target] = (_contents[target] ?? 0) + innerBytes + (target.isEmpty ? 0 : 1);
    target.addAll(batch);
    return true;
  }

  bool fits(Map<String, dynamic> reply, int limit) {
    if (_rowBytes < _minCachedBytes) return jsonUtf8BytesWithinBudget(reply, limit) != null;
    final result = reply['result'] as Map<String, dynamic>;
    var remaining = limit;
    Map<String, dynamic> omitMeasuredRows(Map<String, dynamic> item) {
      final bytes = _contents[item['rows']];
      if (bytes == null) return item;
      remaining -= bytes;
      return {...item, 'rows': const <Map<String, dynamic>>[]};
    }

    final reduced = {
      ...omitMeasuredRows(result),
      for (final key in ['result_sets', 'items'])
        key: [for (final item in result[key] as List<dynamic>) omitMeasuredRows(item as Map<String, dynamic>)],
    };
    return remaining > 0 && jsonUtf8BytesWithinBudget({...reply, 'result': reduced}, remaining) != null;
  }
}
