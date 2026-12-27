import 'dart:async';

import 'package:odbc_fast/odbc_fast.dart';
import 'package:plug_agente/core/constants/connection_constants.dart';
import 'package:plug_agente/core/constants/rpc_streaming_constants.dart';
import 'package:plug_agente/core/logger/app_logger.dart' as app_log;
import 'package:plug_agente/domain/entities/cancellation_token.dart';
import 'package:plug_agente/domain/errors/failures.dart' as domain;
import 'package:plug_agente/domain/protocol/rpc_error_code.dart';
import 'package:plug_agente/domain/repositories/i_odbc_connection_circuit_breaker.dart';
import 'package:plug_agente/domain/repositories/i_odbc_connection_settings.dart';
import 'package:plug_agente/domain/repositories/i_streaming_database_gateway.dart';
import 'package:plug_agente/domain/streaming/streaming_cancel_reason.dart';
import 'package:plug_agente/domain/streaming/streaming_wire_chunk.dart';
import 'package:plug_agente/infrastructure/circuit_breaker/connection_circuit_breaker.dart';
import 'package:plug_agente/infrastructure/circuit_breaker/connection_circuit_breaker_cache.dart';
import 'package:plug_agente/infrastructure/config/odbc_recommended_options_merger.dart';
import 'package:plug_agente/infrastructure/config/odbc_stream_columnar_wire_config.dart';
import 'package:plug_agente/infrastructure/errors/odbc_failure_mapper.dart';
import 'package:plug_agente/infrastructure/external_services/i_odbc_batched_streaming_query_source.dart';
import 'package:plug_agente/infrastructure/external_services/odbc_adaptive_buffer_cache.dart';
import 'package:plug_agente/infrastructure/external_services/odbc_columnar_stream_chunk_emitter.dart';
import 'package:plug_agente/infrastructure/external_services/odbc_connection_string_driver_hint.dart';
import 'package:plug_agente/infrastructure/external_services/odbc_gateway_buffer_expansion.dart';
import 'package:plug_agente/infrastructure/external_services/odbc_gateway_query_result_mapper.dart';
import 'package:plug_agente/infrastructure/external_services/odbc_in_flight_execution_registry.dart';
import 'package:plug_agente/infrastructure/external_services/odbc_runtime_lifecycle.dart';
import 'package:plug_agente/infrastructure/external_services/odbc_streaming_active_connection.dart';
import 'package:plug_agente/infrastructure/external_services/odbc_streaming_cancel_coordinator.dart';
import 'package:plug_agente/infrastructure/external_services/odbc_streaming_chunk_mapper.dart';
import 'package:plug_agente/infrastructure/external_services/odbc_streaming_connect_phase.dart';
import 'package:plug_agente/infrastructure/external_services/odbc_streaming_connection_options_builder.dart';
import 'package:plug_agente/infrastructure/external_services/odbc_streaming_native_options.dart';
import 'package:plug_agente/infrastructure/external_services/odbc_streaming_query_stream_opener.dart';
import 'package:plug_agente/infrastructure/external_services/odbc_streaming_session_cache.dart';
import 'package:plug_agente/infrastructure/metrics/metrics_collector.dart';
import 'package:plug_agente/infrastructure/pool/direct_odbc_connection_limiter.dart';
import 'package:plug_agente/infrastructure/pool/odbc_connection_options_builder.dart';
import 'package:result_dart/result_dart.dart';

/// Gateway com suporte a streaming real para grandes datasets.
///
/// Implementa streaming incremental usando streamQuery da odbc_fast,
/// processando resultados em chunks sem carregar tudo em memória.
class OdbcStreamingGateway
    implements IStreamingDatabaseGateway, IStreamingGatewayDiagnostics, IOdbcConnectionCircuitBreaker {
  OdbcStreamingGateway(
    this._service,
    this._settings, {
    IOdbcBatchedStreamingQuerySource? batchedQuerySource,
    DirectOdbcConnectionLimiter? directConnectionLimiter,
    MetricsCollector? metricsCollector,
    OdbcProfileRecommendedOptions? recommendedOptions,
    Duration cancelDisconnectTimeout = _defaultCancelDisconnectTimeout,
    OdbcInFlightExecutionRegistry? inFlightExecutionRegistry,
    OdbcStreamingConnectionOptionsBuilder? connectionOptionsBuilder,
    OdbcStreamingCancelCoordinator? cancelCoordinator,
    OdbcStreamingConnectPhase? connectPhase,
    OdbcStreamingQueryStreamOpener? queryStreamOpener,
    OdbcRuntimeLifecycle? runtimeLifecycle,
    OdbcStreamingSessionCache? streamingSessionCache,
    ConnectionCircuitBreakerCache? circuitBreakers,
  }) : _inFlightRegistry = inFlightExecutionRegistry,
       _circuitBreakers =
           circuitBreakers ??
           ConnectionCircuitBreakerCache(
             factory: () => ConnectionCircuitBreaker(
               failureThreshold: ConnectionConstants.circuitBreakerFailureThreshold,
               resetTimeout: ConnectionConstants.circuitBreakerResetTimeout,
             ),
           ),
       _directConnectionLimiter =
           directConnectionLimiter ??
           DirectOdbcConnectionLimiter(
             maxConcurrent: ConnectionConstants.directOdbcConnectionConcurrency(
               _settings.poolSize,
             ),
             acquireTimeout: ConnectionConstants.defaultPoolAcquireTimeout,
             metricsCollector: metricsCollector,
           ),
       _metrics = metricsCollector,
       _connectionOptionsBuilder =
           connectionOptionsBuilder ??
           OdbcStreamingConnectionOptionsBuilder(
             settings: _settings,
             recommendedOptions: recommendedOptions,
           ),
       _cancelCoordinator =
           cancelCoordinator ??
           OdbcStreamingCancelCoordinator(
             service: _service,
             metricsCollector: metricsCollector,
             cancelDisconnectTimeout: cancelDisconnectTimeout,
           ),
       _queryStreamOpener =
           queryStreamOpener ??
           OdbcStreamingQueryStreamOpener(
             service: _service,
             batchedQuerySource: batchedQuerySource,
           ),
       _runtimeLifecycle = runtimeLifecycle ?? OdbcRuntimeLifecycle(_service) {
    _connectPhase =
        connectPhase ??
        OdbcStreamingConnectPhase(
          service: _service,
          circuitBreakers: _circuitBreakers,
          directConnectionLimiter: _directConnectionLimiter,
          sessionCache: streamingSessionCache,
        );
  }
  final OdbcService _service;
  final IOdbcConnectionSettings _settings;
  final DirectOdbcConnectionLimiter _directConnectionLimiter;
  final MetricsCollector? _metrics;
  final OdbcInFlightExecutionRegistry? _inFlightRegistry;
  final OdbcStreamingConnectionOptionsBuilder _connectionOptionsBuilder;
  final OdbcStreamingCancelCoordinator _cancelCoordinator;
  late final OdbcStreamingConnectPhase _connectPhase;
  final OdbcStreamingQueryStreamOpener _queryStreamOpener;
  final OdbcRuntimeLifecycle _runtimeLifecycle;
  final Map<String, OdbcStreamingActiveConnection> _activeStreams = <String, OdbcStreamingActiveConnection>{};
  final ConnectionCircuitBreakerCache _circuitBreakers;
  domain.QueryExecutionFailure _expiredBudget() => domain.QueryExecutionFailure.withContext(
    message: 'Streaming SQL budget expired before dispatch',
    context: const {'timeout': true, 'timeout_stage': 'sql', 'stage': 'query'},
  );

  static const Duration _defaultCancelDisconnectTimeout = Duration(seconds: 8);
  final OdbcAdaptiveBufferCache _adaptiveBufferCache = OdbcAdaptiveBufferCache();

  Future<Result<void>> _ensureInitialized() {
    return _runtimeLifecycle.ensureInitialized(
      operation: 'initialize_streaming_odbc',
      userMessage: 'Não foi possível inicializar o ambiente ODBC para streaming.',
    );
  }

  Future<void> invalidateAfterWorkerRecovery() async {
    if (_activeStreams.isNotEmpty) {
      final streams = _activeStreams.values.toList(growable: false);
      await _cancelCoordinator.cancelActiveStreams(streams: streams);
      _activeStreams.clear();
    }
    await _connectPhase.sessionCache.drainCachedSessions();
    await _cancelCoordinator.drainTrackedDisconnects(
      timeout: const Duration(seconds: 8),
    );
    _runtimeLifecycle.invalidateAfterWorkerRecovery();
  }

  @override
  bool get hasActiveStream => _activeStreams.isNotEmpty;

  @override
  int get activeStreamCount => _activeStreams.length;

  @override
  Map<String, Object?> getStreamingDiagnostics() {
    return {
      'enabled': true,
      'active_streams': activeStreamCount,
      'direct_limiter_active_count': _directConnectionLimiter.activeCount,
      'direct_limiter_max_concurrent': _directConnectionLimiter.maxConcurrent,
      'direct_limiter_saturated': _directConnectionLimiter.isSaturated,
      'direct_limiter_by_operation_class': _directConnectionLimiter.getOperationClassDiagnostics(),
      'native_batched_path_observable': false,
      'native_path_inference': 'multi_chunk_implies_batched_columnar',
    };
  }

  @override
  Future<Result<void>> executeQueryStream(
    String query,
    String connectionString,
    Future<void> Function(List<Map<String, dynamic>> chunk) onChunk, {
    int fetchSize = 1000,
    int chunkSizeBytes = OdbcStreamingNativeOptions.hubStreamingChunkSizeBytes,
    String? executionId,
    Duration? queryTimeout,
    CancellationToken? cancellationToken,
    StreamingCancelReason? Function()? cancellationReasonProvider,
    Future<void> Function(StreamingWireChunk chunk)? onWireChunk,
    void Function()? onSetupComplete,
    Map<String, dynamic>? parameters,
    bool columnarWireOnly = false,
  }) async {
    final emitColumnarWire = onWireChunk != null && isOdbcStreamColumnarWireEnabled();
    final skipRowMaterialization = emitColumnarWire && columnarWireOnly;
    if (queryTimeout != null && queryTimeout <= Duration.zero) return Failure(_expiredBudget());
    final setupClock = Stopwatch()..start();
    final initResult = await _ensureInitialized();
    if (initResult.isError()) {
      final initFailure = initResult.exceptionOrNull();
      if (initFailure != null) {
        return Failure(initFailure);
      }
      return Failure(
        domain.ConnectionFailure('Falha desconhecida ao inicializar ODBC'),
      );
    }

    if (executionId != null && _activeStreams.containsKey(executionId)) {
      app_log.AppLogger.warning(
        'executeQueryStream: duplicate execution id rejected before connect',
      );
      return Failure(
        _connectPhase.duplicateExecutionIdFailure(
          executionId: executionId,
          operation: 'executeQueryStream',
        ),
      );
    }

    final hintedBufferBytes = _adaptiveBufferCache.lookup(
      connectionString: connectionString,
      sql: query,
    );
    final desiredDirectConcurrency = ConnectionConstants.directOdbcConnectionConcurrency(_settings.poolSize);
    if (_directConnectionLimiter.maxConcurrent != desiredDirectConcurrency) {
      _directConnectionLimiter.reconfigureMaxConcurrent(desiredDirectConcurrency);
    }
    _connectPhase.configureSessionCacheCapacity(_directConnectionLimiter.maxConcurrent);
    if (cancellationToken?.isCancelled ?? false) {
      return Failure(
        _cancelCoordinator.streamCancelledFailure(
          executionId: executionId,
          connectionId: null,
          reason: cancellationReasonProvider?.call() ?? StreamingCancelReason.socketDisconnect,
        ),
      );
    }
    final cachedSession = _connectPhase.takeCachedSession(connectionString);
    final nativeStreamingOptions = OdbcStreamingNativeOptions.resolve(
      fetchSize: fetchSize,
      chunkSizeBytes: chunkSizeBytes,
      settingsMaxResultBufferMb: OdbcConnectionOptionsBuilder.clampedMaxResultBufferMb(
        _settings,
      ),
      hintedBufferBytes: hintedBufferBytes,
    );
    final streamingOptions = _connectionOptionsBuilder.build(
      nativeStreamingOptions.nativeChunkSizeBytes,
      hintedBufferBytes: hintedBufferBytes,
      queryTimeout: queryTimeout,
      maxResultBufferBytes: nativeStreamingOptions.maxResultBufferBytes,
      lazyStrings: connectionStringBenefitsFromLazyStrings(connectionString),
    );

    DirectOdbcConnectionLease directLease;
    Connection connection;
    if (cachedSession?.reservation case final cachedLease?) {
      directLease = cachedLease;
      connection = Connection(
        id: cachedSession!.connectionId,
        connectionString: connectionString,
        createdAt: DateTime.now(),
        isActive: true,
      );
    } else {
      // Keep the retained-session reservation and new streams under the same
      // limiter.  The connect phase also exposes acquisition for standalone
      // callers, but using it here would create a second limiter when the
      // gateway constructs its default dependencies.
      final leaseResult = await _directConnectionLimiter.acquire(
        operation: 'streaming_query',
      );
      if (leaseResult.isError()) {
        return Failure(leaseResult.exceptionOrNull()!);
      }
      directLease = leaseResult.getOrThrow();
      if (cachedSession != null) {
        connection = Connection(
          id: cachedSession.connectionId,
          connectionString: connectionString,
          createdAt: DateTime.now(),
          isActive: true,
        );
      } else {
        final connResult = await _connectPhase.connectWithCircuitBreaker(
          connectionString: connectionString,
          options: streamingOptions,
          operation: 'connect_streaming',
        );
        if (connResult.isError()) {
          directLease.release();
          return Failure(connResult.exceptionOrNull()!);
        }
        connection = connResult.getOrThrow();
      }
    }
    if (cancellationToken?.isCancelled ?? false) {
      await _cancelCoordinator.safeDisconnect(connection.id);
      directLease.release();
      return Failure(
        _cancelCoordinator.streamCancelledFailure(
          executionId: executionId,
          connectionId: connection.id,
          reason: cancellationReasonProvider?.call() ?? StreamingCancelReason.socketDisconnect,
        ),
      );
    }

    if (queryTimeout != null && setupClock.elapsed >= queryTimeout) {
      try {
        await _cancelCoordinator.safeDisconnect(connection.id);
      } finally {
        directLease.release();
      }
      return Failure(_expiredBudget());
    }
    final streamExecutionId = executionId ?? connection.id;
    if (cancellationToken?.isCancelled ?? false) {
      await _cancelCoordinator.safeDisconnect(connection.id);
      directLease.release();
      return Failure(
        _cancelCoordinator.streamCancelledFailure(
          executionId: streamExecutionId,
          connectionId: connection.id,
          reason: cancellationReasonProvider?.call() ?? StreamingCancelReason.socketDisconnect,
        ),
      );
    }
    if (_activeStreams.containsKey(streamExecutionId)) {
      await _cancelCoordinator.safeDisconnect(connection.id);
      directLease.release();
      return Failure(
        _connectPhase.duplicateExecutionIdFailure(
          executionId: streamExecutionId,
          operation: 'executeQueryStream',
          logWarning: true,
        ),
      );
    }
    final activeStream = OdbcStreamingActiveConnection(
      executionId: streamExecutionId,
      connectionId: connection.id,
      lease: directLease,
    );
    _activeStreams[streamExecutionId] = activeStream;
    _registerInFlightExecution(streamExecutionId, connection.id);
    onSetupComplete?.call();
    var nativeChunkCount = 0;
    var streamCompletedSuccessfully = false;
    final prefersRowMajorStreaming = connectionStringPrefersRowMajorStreaming(connectionString);
    // Columnar fetch only pays off when the hub chunk stays columnar.
    // Otherwise the native matrix is rebuilt into row maps.
    final useColumnarStream = emitColumnarWire && !prefersRowMajorStreaming;
    try {
      if (!useColumnarStream) {
        final lazyStrings = connectionStringBenefitsFromLazyStrings(connectionString);
        final queryStream = _queryStreamOpener.openRowMajor(
          connectionId: connection.id,
          query: query,
          nativeStreamingOptions: nativeStreamingOptions,
          parameters: parameters,
          lazyStrings: lazyStrings,
        );
        await for (final chunkResult in queryStream) {
          nativeChunkCount++;
          final shouldStop = await _cancelCoordinator.handleStreamingChunkCancellation(
            activeStream: activeStream,
            connectionId: connection.id,
            cancellationToken: cancellationToken,
            cancellationReasonProvider: cancellationReasonProvider,
          );
          if (shouldStop != null) {
            return shouldStop;
          }

          await chunkResult.fold(
            (queryResult) async {
              await emitMappedRowMajorChunks(
                columns: queryResult.columns,
                rows: queryResult.rows,
                fetchSize: nativeStreamingOptions.fetchSize,
                onChunk: onChunk,
                isCancelRequested: () => activeStream.isCancelRequested,
              );
            },
            (error) {
              throw error;
            },
          );
        }
      } else {
        final queryStream = _queryStreamOpener.openColumnar(
          connectionId: connection.id,
          query: query,
          nativeStreamingOptions: nativeStreamingOptions,
          parameters: parameters,
        );
        await for (final chunkResult in queryStream) {
          nativeChunkCount++;
          final shouldStop = await _cancelCoordinator.handleStreamingChunkCancellation(
            activeStream: activeStream,
            connectionId: connection.id,
            cancellationToken: cancellationToken,
            cancellationReasonProvider: cancellationReasonProvider,
          );
          if (shouldStop != null) {
            return shouldStop;
          }

          await chunkResult.fold(
            (columnarResult) async {
              await OdbcColumnarStreamChunkEmitter.emit(
                result: columnarResult,
                fetchSize: nativeStreamingOptions.fetchSize,
                onChunk: onChunk,
                onWireChunk: emitColumnarWire ? onWireChunk : null,
                includeColumnarWire: emitColumnarWire,
                wireOnly: skipRowMaterialization,
                isCancelRequested: () => activeStream.isCancelRequested,
              );
            },
            (error) {
              throw error;
            },
          );
        }
      }

      if (activeStream.isCancelRequested) {
        return await _cancelCoordinator.handleStreamingChunkCancellation(
              activeStream: activeStream,
              connectionId: connection.id,
              cancellationToken: cancellationToken,
              cancellationReasonProvider: cancellationReasonProvider,
            ) ??
            const Success(unit);
      }

      streamCompletedSuccessfully = true;
      return const Success(unit);
    } on Object catch (e) {
      if (OdbcGatewayBufferExpansion.messageIndicatesBufferTooSmall(
        e.toString(),
      )) {
        _adaptiveBufferCache.rememberExpandedBuffer(
          connectionString: connectionString,
          sql: query,
          currentBufferBytes:
              streamingOptions.maxResultBufferBytes ??
              (OdbcConnectionOptionsBuilder.clampedMaxResultBufferMb(_settings) * 1024 * 1024),
          errorMessage: e.toString(),
        );
      }
      final context = <String, dynamic>{
        'connectionId': connection.id,
        'executionId': streamExecutionId,
      };
      if (activeStream.cancelReason == StreamingCancelReason.backpressureOverflow) {
        context['rpc_error_code'] = RpcErrorCode.resultTooLarge;
        context['reason'] = RpcStreamingConstants.backpressureOverflowReason;
      }
      return Failure(
        OdbcFailureMapper.mapStreamingError(
          e,
          operation: 'executeQueryStream',
          context: context,
        ),
      );
    } finally {
      _recordNativeStreamingPathMetrics(nativeChunkCount);
      final retainedForReuse = await _releaseStreamingConnection(
        activeStream: activeStream,
        connectionString: connectionString,
        reuseEligible: streamCompletedSuccessfully,
      );
      if (!retainedForReuse) {
        activeStream.lease.release();
      }
      _unregisterInFlightExecution(streamExecutionId);
      _activeStreams.remove(streamExecutionId);
    }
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
    if (queryTimeout != null && queryTimeout <= Duration.zero) return Failure(_expiredBudget());
    final setupClock = Stopwatch()..start();
    final initResult = await _ensureInitialized();
    if (initResult.isError()) {
      final initFailure = initResult.exceptionOrNull();
      if (initFailure != null) {
        return Failure(initFailure);
      }
      return Failure(
        domain.ConnectionFailure('Falha desconhecida ao inicializar ODBC'),
      );
    }

    if (executionId != null && _activeStreams.containsKey(executionId)) {
      return Failure(
        _connectPhase.duplicateExecutionIdFailure(
          executionId: executionId,
          operation: 'executeMultiResultQueryStream',
        ),
      );
    }

    final desiredDirectConcurrency = ConnectionConstants.directOdbcConnectionConcurrency(_settings.poolSize);
    if (_directConnectionLimiter.maxConcurrent != desiredDirectConcurrency) {
      _directConnectionLimiter.reconfigureMaxConcurrent(desiredDirectConcurrency);
    }
    _connectPhase.configureSessionCacheCapacity(_directConnectionLimiter.maxConcurrent);
    if (cancellationToken?.isCancelled ?? false) {
      return Failure(
        _cancelCoordinator.streamCancelledFailure(
          executionId: executionId,
          connectionId: null,
          reason: cancellationReasonProvider?.call() ?? StreamingCancelReason.socketDisconnect,
        ),
      );
    }
    final cachedSession = _connectPhase.takeCachedSession(connectionString);

    final hintedBufferBytes = _adaptiveBufferCache.lookup(
      connectionString: connectionString,
      sql: query,
    );
    final nativeStreamingOptions = OdbcStreamingNativeOptions.resolve(
      fetchSize: OdbcStreamingNativeOptions.odbcFastDefaultFetchSize,
      chunkSizeBytes: OdbcStreamingNativeOptions.hubStreamingChunkSizeBytes,
      settingsMaxResultBufferMb: OdbcConnectionOptionsBuilder.clampedMaxResultBufferMb(
        _settings,
      ),
      hintedBufferBytes: hintedBufferBytes,
    );
    final streamingOptions = _connectionOptionsBuilder.build(
      nativeStreamingOptions.nativeChunkSizeBytes,
      hintedBufferBytes: hintedBufferBytes,
      queryTimeout: queryTimeout,
      maxResultBufferBytes: nativeStreamingOptions.maxResultBufferBytes,
      lazyStrings: connectionStringBenefitsFromLazyStrings(connectionString),
    );
    DirectOdbcConnectionLease directLease;
    Connection connection;
    if (cachedSession?.reservation case final cachedLease?) {
      directLease = cachedLease;
      connection = Connection(
        id: cachedSession!.connectionId,
        connectionString: connectionString,
        createdAt: DateTime.now(),
        isActive: true,
      );
    } else {
      final leaseResult = await _directConnectionLimiter.acquire(
        operation: 'streaming_multi_result',
      );
      if (leaseResult.isError()) {
        return Failure(leaseResult.exceptionOrNull()!);
      }
      directLease = leaseResult.getOrThrow();
      if (cachedSession != null) {
        connection = Connection(
          id: cachedSession.connectionId,
          connectionString: connectionString,
          createdAt: DateTime.now(),
          isActive: true,
        );
      } else {
        final connResult = await _connectPhase.connectWithCircuitBreaker(
          connectionString: connectionString,
          options: streamingOptions,
          operation: 'connect_streaming_multi_result',
        );
        if (connResult.isError()) {
          directLease.release();
          return Failure(connResult.exceptionOrNull()!);
        }
        connection = connResult.getOrThrow();
      }
    }
    if (cancellationToken?.isCancelled ?? false) {
      await _cancelCoordinator.safeDisconnect(connection.id);
      directLease.release();
      return Failure(
        _cancelCoordinator.streamCancelledFailure(
          executionId: executionId,
          connectionId: connection.id,
          reason: cancellationReasonProvider?.call() ?? StreamingCancelReason.socketDisconnect,
        ),
      );
    }
    if (queryTimeout != null && setupClock.elapsed >= queryTimeout) {
      try {
        await _cancelCoordinator.safeDisconnect(connection.id);
      } finally {
        directLease.release();
      }
      return Failure(_expiredBudget());
    }
    final streamExecutionId = executionId ?? connection.id;
    final activeStream = OdbcStreamingActiveConnection(
      executionId: streamExecutionId,
      connectionId: connection.id,
      lease: directLease,
    );
    _activeStreams[streamExecutionId] = activeStream;
    _registerInFlightExecution(streamExecutionId, connection.id);
    onSetupComplete?.call();

    var streamCompletedSuccessfully = false;
    try {
      var resultSetIndex = -1;
      var itemIndex = 0;
      await for (final itemResult in _service.streamQueryMultiBatches(
        connection.id,
        query,
        fetchSize: nativeStreamingOptions.fetchSize,
        chunkSize: nativeStreamingOptions.nativeChunkSizeBytes,
      )) {
        if ((cancellationToken?.isCancelled ?? false) && !activeStream.isCancelRequested) {
          activeStream.isCancelRequested = true;
          activeStream.cancelReason = cancellationReasonProvider?.call() ?? StreamingCancelReason.socketDisconnect;
        }
        if (activeStream.isCancelRequested) {
          return Failure(
            _cancelCoordinator.streamCancelledFailure(
              executionId: streamExecutionId,
              connectionId: connection.id,
              reason: activeStream.cancelReason,
            ),
          );
        }

        await itemResult.fold(
          (item) async {
            final currentItemIndex = itemIndex++;
            if (item.resultSet != null) {
              if (!item.isContinuationBatch || resultSetIndex < 0) {
                resultSetIndex++;
              }
              final rows = OdbcGatewayQueryResultMapper.convertQueryResultToMaps(item.resultSet!);
              await onWireChunk(
                StreamingWireChunk(
                  rows: rows,
                  columnMetadata: item.isContinuationBatch
                      ? null
                      : OdbcGatewayQueryResultMapper.buildColumnMetadata(item.resultSet!),
                  resultSetIndex: resultSetIndex,
                  multiResultItemIndex: currentItemIndex,
                ),
              );
              return;
            }

            await onWireChunk(
              StreamingWireChunk(
                rows: const <Map<String, dynamic>>[],
                rowCountOnly: item.rowCount ?? 0,
                multiResultItemIndex: currentItemIndex,
              ),
            );
          },
          (error) {
            throw error;
          },
        );
      }

      if (activeStream.isCancelRequested) {
        return Failure(
          _cancelCoordinator.streamCancelledFailure(
            executionId: streamExecutionId,
            connectionId: connection.id,
            reason: activeStream.cancelReason,
          ),
        );
      }

      streamCompletedSuccessfully = true;
      return const Success(unit);
    } on Object catch (e) {
      if (OdbcGatewayBufferExpansion.messageIndicatesBufferTooSmall(
        e.toString(),
      )) {
        _adaptiveBufferCache.rememberExpandedBuffer(
          connectionString: connectionString,
          sql: query,
          currentBufferBytes:
              streamingOptions.maxResultBufferBytes ??
              (OdbcConnectionOptionsBuilder.clampedMaxResultBufferMb(_settings) * 1024 * 1024),
          errorMessage: e.toString(),
        );
      }
      return Failure(
        OdbcFailureMapper.mapStreamingError(
          e,
          operation: 'executeMultiResultQueryStream',
          context: {
            'connectionId': connection.id,
            'executionId': streamExecutionId,
          },
        ),
      );
    } finally {
      final retainedForReuse = await _releaseStreamingConnection(
        activeStream: activeStream,
        connectionString: connectionString,
        reuseEligible: streamCompletedSuccessfully,
      );
      if (!retainedForReuse) {
        activeStream.lease.release();
      }
      _unregisterInFlightExecution(streamExecutionId);
      _activeStreams.remove(streamExecutionId);
    }
  }

  @override
  void resetCircuitBreaker(String connectionString) {
    _circuitBreakers.reset(connectionString);
  }

  @override
  void clearAllCircuitBreakers() {
    _circuitBreakers.clear();
  }

  @override
  Future<Result<void>> cancelActiveStream({
    String? executionId,
    StreamingCancelReason reason = StreamingCancelReason.user,
  }) async {
    final streams = executionId == null
        ? _activeStreams.values.toList(growable: false)
        : <OdbcStreamingActiveConnection>[?_activeStreams[executionId]];
    return _cancelCoordinator.cancelActiveStreams(streams: streams, reason: reason);
  }

  void _recordNativeStreamingPathMetrics(int nativeChunkCount) {
    if (nativeChunkCount <= 0) {
      return;
    }
    if (nativeChunkCount > 1) {
      _metrics?.recordStreamingBatchedPath();
      return;
    }
    _metrics?.recordStreamingSingleChunkPath();
  }

  void _registerInFlightExecution(String requestId, String connectionId) {
    if (requestId.isEmpty) {
      return;
    }
    _inFlightRegistry?.register(
      requestId,
      OdbcInFlightExecutionHandle(connectionId: connectionId),
    );
  }

  void _unregisterInFlightExecution(String requestId) {
    if (requestId.isEmpty) {
      return;
    }
    _inFlightRegistry?.unregister(requestId);
  }

  Future<bool> _releaseStreamingConnection({
    required OdbcStreamingActiveConnection activeStream,
    required String connectionString,
    required bool reuseEligible,
  }) async {
    final canReuse =
        reuseEligible &&
        !activeStream.isCancelRequested &&
        !activeStream.isDisconnectStarted &&
        await _connectPhase.offerSessionForReuse(
          connectionString: connectionString,
          connectionId: activeStream.connectionId,
          reservation: activeStream.lease,
        );
    if (canReuse) {
      return true;
    }
    final disconnected = await _cancelCoordinator.disconnectActiveStream(activeStream);
    return disconnected.isError();
  }
}
