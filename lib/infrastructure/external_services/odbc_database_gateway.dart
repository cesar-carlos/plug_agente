import 'dart:async';
import 'dart:developer' as developer;
import 'package:odbc_fast/odbc_fast.dart';
import 'package:plug_agente/core/config/feature_flags.dart';
import 'package:plug_agente/core/constants/connection_constants.dart';
import 'package:plug_agente/core/constants/odbc_context_constants.dart';
import 'package:plug_agente/core/utils/pool_semaphore.dart';
import 'package:plug_agente/domain/entities/bulk_insert_request.dart';
import 'package:plug_agente/domain/entities/cancellation_token.dart';
import 'package:plug_agente/domain/entities/config.dart';
import 'package:plug_agente/domain/entities/query_request.dart';
import 'package:plug_agente/domain/entities/query_response.dart';
import 'package:plug_agente/domain/entities/sql_command.dart';
import 'package:plug_agente/domain/errors/failures.dart' as domain;
import 'package:plug_agente/domain/repositories/guarded_reader_store.dart';
import 'package:plug_agente/domain/repositories/i_active_config_query_cache.dart';
import 'package:plug_agente/domain/repositories/i_config_connection_string_source.dart';
import 'package:plug_agente/domain/repositories/i_connection_pool.dart';
import 'package:plug_agente/domain/repositories/i_database_gateway.dart';
import 'package:plug_agente/domain/repositories/i_odbc_connection_circuit_breaker.dart';
import 'package:plug_agente/domain/repositories/i_odbc_connection_settings.dart';
import 'package:plug_agente/domain/repositories/i_odbc_pending_discards_wait_port.dart';
import 'package:plug_agente/domain/repositories/i_pool_discard_inflight_diagnostics.dart';
import 'package:plug_agente/domain/repositories/i_query_config_source.dart';
import 'package:plug_agente/domain/repositories/i_retry_manager.dart';
import 'package:plug_agente/domain/repositories/i_sql_in_flight_execution_abort_port.dart';
import 'package:plug_agente/domain/repositories/i_sql_investigation_collector.dart';
import 'package:plug_agente/domain/validation/sql_validator.dart';
import 'package:plug_agente/domain/value_objects/database_driver.dart';
import 'package:plug_agente/infrastructure/cache/odbc_connection_string_ttl_cache.dart';
import 'package:plug_agente/infrastructure/circuit_breaker/connection_circuit_breaker.dart';
import 'package:plug_agente/infrastructure/circuit_breaker/connection_circuit_breaker_cache.dart';
import 'package:plug_agente/infrastructure/config/database_config.dart';
import 'package:plug_agente/infrastructure/config/odbc_driver_database_type_mapper.dart';
import 'package:plug_agente/infrastructure/errors/odbc_failure_mapper.dart';
import 'package:plug_agente/infrastructure/external_services/native_compatible_acquire_policy.dart';
import 'package:plug_agente/infrastructure/external_services/odbc_batch_execution_orchestrator.dart';
import 'package:plug_agente/infrastructure/external_services/odbc_batch_transaction_manager.dart';
import 'package:plug_agente/infrastructure/external_services/odbc_bulk_insert_executor.dart';
import 'package:plug_agente/infrastructure/external_services/odbc_connection_options_resolver.dart';
import 'package:plug_agente/infrastructure/external_services/odbc_connection_string_rewriter.dart';
import 'package:plug_agente/infrastructure/external_services/odbc_gateway_connection_manager.dart';
import 'package:plug_agente/infrastructure/external_services/odbc_gateway_investigation_recorder.dart';
import 'package:plug_agente/infrastructure/external_services/odbc_gateway_retry_coordinator.dart';
import 'package:plug_agente/infrastructure/external_services/odbc_in_flight_execution_abort_service.dart';
import 'package:plug_agente/infrastructure/external_services/odbc_in_flight_execution_registry.dart';
import 'package:plug_agente/infrastructure/external_services/odbc_non_query_execution_orchestrator.dart';
import 'package:plug_agente/infrastructure/external_services/odbc_query_execution_orchestrator.dart';
import 'package:plug_agente/infrastructure/external_services/odbc_query_runner.dart';
import 'package:plug_agente/infrastructure/external_services/odbc_read_only_batch_parallel_executor.dart';
import 'package:plug_agente/infrastructure/external_services/odbc_result_encoding_executor.dart';
import 'package:plug_agente/infrastructure/external_services/odbc_runtime_lifecycle.dart';
import 'package:plug_agente/infrastructure/external_services/odbc_source_discovery.dart';
import 'package:plug_agente/infrastructure/external_services/odbc_statement_executor.dart';
import 'package:plug_agente/infrastructure/external_services/odbc_verified_query.dart';
import 'package:plug_agente/infrastructure/metrics/metrics_collector.dart';
import 'package:plug_agente/infrastructure/pool/adaptive_odbc_connection_pool.dart';
import 'package:plug_agente/infrastructure/pool/connection_acquire_options_mapper.dart';
import 'package:plug_agente/infrastructure/pool/direct_odbc_connection_limiter.dart';
import 'package:result_dart/result_dart.dart';
import 'package:uuid/uuid.dart';

/// ODBC Database Gateway using odbc_fast package.
///
/// This implementation provides:
/// - Native Rust engine for better performance
/// - Async API (non-blocking) for Flutter
/// - Simplified code (no manual column extraction)
/// - Built-in error handling with Result types
/// - Connection pooling for reduced overhead
/// - Performance metrics collection
class OdbcDatabaseGateway
    implements
        IGuardedQueryGateway,
        IPoolDiscardInflightDiagnostics,
        IOdbcConnectionCircuitBreaker,
        IOdbcPendingDiscardsWaitPort {
  OdbcDatabaseGateway(
    this._configSource,
    this._connectionStringSource,
    this._service,
    IConnectionPool connectionPool,
    IRetryManager retryManager,
    this._metrics,
    this._settings, {
    FeatureFlags? featureFlags,
    GuardedReaderStore? readerStore,
    DirectOdbcConnectionLimiter? directConnectionLimiter,
    ISqlInvestigationCollector? sqlInvestigation,
    OdbcInFlightExecutionRegistry? inFlightExecutionRegistry,
    OdbcRuntimeLifecycle? runtimeLifecycle,
    IActiveConfigQueryCache? configQueryCache,
    OdbcConnectionStringTtlCache? connectionStringCache,
    ConnectionCircuitBreakerCache? circuitBreakers,
  }) : _readerStore = readerStore,
       _flags = featureFlags,
       _inFlightRegistry = inFlightExecutionRegistry ?? OdbcInFlightExecutionRegistry(),
       _runtimeLifecycle = runtimeLifecycle ?? OdbcRuntimeLifecycle(_service),
       _configQueryCache = configQueryCache,
       _connectionStringCache = connectionStringCache ?? OdbcConnectionStringTtlCache(),
       _retryCoordinator = OdbcGatewayRetryCoordinator(retryManager),
       _investigationRecorder = OdbcGatewayInvestigationRecorder(
         featureFlags: featureFlags,
         sqlInvestigation: sqlInvestigation,
       ),
       _connectionManager = OdbcGatewayConnectionManager(
         service: _service,
         connectionPool: connectionPool,
         directConnectionLimiter:
             directConnectionLimiter ??
             DirectOdbcConnectionLimiter(
               maxConcurrent: ConnectionConstants.directOdbcConnectionConcurrency(
                 _settings.poolSize,
               ),
               acquireTimeout: ConnectionConstants.defaultPoolAcquireTimeout,
               metricsCollector: _metrics,
             ),
         metrics: _metrics,
         directConnectionMaxProvider: () => ConnectionConstants.directOdbcConnectionConcurrency(_settings.poolSize),
       ),
       _readOnlyBatchParallelSemaphore = PoolSemaphore(_safeReadOnlyBatchParallelism(_settings.poolSize)),
       _nativeCompatiblePolicy = NativeCompatibleAcquirePolicy(featureFlags: featureFlags),
       _optionsResolver = OdbcConnectionOptionsResolver(_settings),
       _resultEncodingExecutor = OdbcResultEncodingExecutor(_service),
       _circuitBreakers =
           circuitBreakers ??
           ConnectionCircuitBreakerCache(
             factory: () => ConnectionCircuitBreaker(
               failureThreshold: ConnectionConstants.circuitBreakerFailureThreshold,
               resetTimeout: ConnectionConstants.circuitBreakerResetTimeout,
             ),
           ),
       _uuid = const Uuid() {
    _txManager = OdbcBatchTransactionManager(
      service: _service,
      metrics: _metrics,
      onRollbackUnconfirmed: _connectionManager.markConnectionOutcomeUnknown,
    );
    _statementExecutor = OdbcStatementExecutor(
      service: _service,
      metrics: _metrics,
      markConnectionForDiscard: _connectionManager.markConnectionOutcomeUnknown,
    );
    _runtimeLifecycle.addInvalidationListener(_statementExecutor.invalidateAfterWorkerRecovery);
    _queryRunner = OdbcQueryRunner(
      queries: _service,
      metrics: _metrics,
      statementExecutor: _statementExecutor,
      resultEncodingExecutor: _resultEncodingExecutor,
      markConnectionForDiscard: _connectionManager.markConnectionForDiscard,
      inFlightRegistry: _inFlightRegistry,
    );
    _inFlightAbortService = OdbcInFlightExecutionAbortService(
      registry: _inFlightRegistry,
      statementExecutor: _statementExecutor,
      markConnectionForDiscard: _connectionManager.markConnectionForDiscard,
    );
    _queryExecutionOrchestrator = OdbcQueryExecutionOrchestrator(
      connectionManager: _connectionManager,
      queryRunner: _queryRunner,
      optionsResolver: _optionsResolver,
      nativeCompatiblePolicy: _nativeCompatiblePolicy,
      metrics: _metrics,
      featureFlags: featureFlags,
      sqlInvestigation: sqlInvestigation,
    );
    _bulkInsertExecutor = OdbcBulkInsertExecutor(
      connectionManager: _connectionManager,
      optionsResolver: _optionsResolver,
      service: _service,
      metrics: _metrics,
      settings: _settings,
      parallelPool: connectionPool is AdaptiveOdbcConnectionPool ? connectionPool.nativeBulkInsertPool : null,
      inFlightRegistry: _inFlightRegistry,
      statementExecutor: _statementExecutor,
    );
    _readOnlyBatchParallelExecutor = OdbcReadOnlyBatchParallelExecutor(
      connectionManager: _connectionManager,
      queryRunner: _queryRunner,
      optionsResolver: _optionsResolver,
      metrics: _metrics,
      parallelSemaphore: _readOnlyBatchParallelSemaphore,
      uuid: _uuid,
      recordInfrastructureFailure: _investigationRecorder.recordBatchInfrastructureFailure,
    );
    _batchExecutionOrchestrator = OdbcBatchExecutionOrchestrator(
      connectionManager: _connectionManager,
      txManager: _txManager,
      bulkInsertExecutor: _bulkInsertExecutor,
      queryRunner: _queryRunner,
      statementExecutor: _statementExecutor,
      optionsResolver: _optionsResolver,
      nativeCompatiblePolicy: _nativeCompatiblePolicy,
      metrics: _metrics,
      readOnlyBatchParallelExecutor: _readOnlyBatchParallelExecutor,
      readOnlyBatchParallelSemaphore: _readOnlyBatchParallelSemaphore,
      uuid: _uuid,
      poolSize: _settings.poolSize,
      ensureInitialized: _ensureInitialized,
      resolveActiveConfig: _resolveActiveConfig,
      buildDatabaseConfig: _buildDatabaseConfig,
      resolveConnectionString: _resolveCachedConnectionString,
      recordInfrastructureFailure: _investigationRecorder.recordBatchInfrastructureFailure,
      recordExecutionFailure: _investigationRecorder.recordExecutionFailure,
      circuitBreakers: _circuitBreakers,
    );
    _nonQueryExecutionOrchestrator = OdbcNonQueryExecutionOrchestrator(
      connectionManager: _connectionManager,
      service: _service,
      statementExecutor: _statementExecutor,
      optionsResolver: _optionsResolver,
      metrics: _metrics,
      inFlightRegistry: _inFlightRegistry,
    );
  }

  @override
  int get poolDiscardInflightCount => _connectionManager.poolDiscardInflightCount;

  /// Port for aborting registered in-flight ODBC executions (ghost-query path).
  ISqlInFlightExecutionAbortPort get inFlightAbortPort => _inFlightAbortService;

  final OdbcInFlightExecutionRegistry _inFlightRegistry;
  late final OdbcInFlightExecutionAbortService _inFlightAbortService;

  @override
  Future<void> reconcilePoolDiscardInflight() => _connectionManager.reconcilePoolDiscardInflight();

  @override
  Future<Result<void>> waitForPendingDiscards({required Duration timeout}) =>
      _connectionManager.waitForPendingDiscards(timeout: timeout);

  final GuardedReaderStore? _readerStore;
  final FeatureFlags? _flags;
  final OdbcService _service;
  final IQueryConfigSource _configSource;
  final IConfigConnectionStringSource _connectionStringSource;
  final MetricsCollector _metrics;
  final IOdbcConnectionSettings _settings;
  final OdbcGatewayRetryCoordinator _retryCoordinator;
  final OdbcGatewayInvestigationRecorder _investigationRecorder;
  final OdbcGatewayConnectionManager _connectionManager;
  final NativeCompatibleAcquirePolicy _nativeCompatiblePolicy;
  final OdbcConnectionOptionsResolver _optionsResolver;
  final OdbcResultEncodingExecutor _resultEncodingExecutor;
  late final OdbcBatchTransactionManager _txManager;
  late final OdbcStatementExecutor _statementExecutor;
  late final OdbcQueryRunner _queryRunner;
  late final OdbcQueryExecutionOrchestrator _queryExecutionOrchestrator;
  late final OdbcBulkInsertExecutor _bulkInsertExecutor;
  late final OdbcReadOnlyBatchParallelExecutor _readOnlyBatchParallelExecutor;
  late final OdbcBatchExecutionOrchestrator _batchExecutionOrchestrator;
  late final OdbcNonQueryExecutionOrchestrator _nonQueryExecutionOrchestrator;
  final Uuid _uuid;
  final PoolSemaphore _readOnlyBatchParallelSemaphore;
  final OdbcRuntimeLifecycle _runtimeLifecycle;
  final IActiveConfigQueryCache? _configQueryCache;
  final OdbcConnectionStringTtlCache _connectionStringCache;
  final ConnectionCircuitBreakerCache _circuitBreakers;

  static int _safeReadOnlyBatchParallelism(int poolSize) {
    return OdbcReadOnlyBatchParallelExecutor.safeParallelismForPoolSize(poolSize);
  }

  domain.Failure _configurationLoadFailure(Object cause, {String? configId}) {
    return domain.ConfigurationFailure.withContext(
      message: 'Failed to load database configuration',
      cause: cause,
      context: {
        'reason': OdbcContextConstants.configurationLoadFailedReason,
        'operation': 'resolve_config_for_query',
        'config_id': ?configId,
      },
    );
  }

  ConnectionCircuitBreaker _getCircuitBreaker(String connectionString) {
    return _circuitBreakers.getOrCreate(connectionString);
  }

  /// Resets the circuit breaker for a specific connection string.
  ///
  /// Useful after configuration changes or manual recovery.
  @override
  void resetCircuitBreaker(String connectionString) {
    _circuitBreakers.reset(connectionString);
  }

  @override
  void clearAllCircuitBreakers() {
    _circuitBreakers.clear();
  }

  Future<Result<void>> _ensureInitialized() {
    return _runtimeLifecycle.ensureInitialized(
      operation: 'initialize_odbc',
      userMessage: 'Não foi possível inicializar o ambiente ODBC neste computador.',
    );
  }

  Future<Result<Config>> _resolveConfigForQuery(String? configId) async {
    final cache = _configQueryCache;
    if (cache != null) {
      final cached = await cache.resolveForDatabaseAccess(configId: configId);
      if (cached != null) {
        return Success(cached);
      }
    }
    return _configSource.resolveConfigForQuery(configId);
  }

  Future<Result<Config>> _resolveActiveConfig() async {
    final cache = _configQueryCache;
    if (cache != null) {
      final cached = await cache.resolveForDatabaseAccess();
      if (cached != null) {
        return Success(cached);
      }
    }
    return _configSource.resolveActiveConfig();
  }

  @override
  Future<Result<bool>> testConnection(String connectionString) async {
    final initResult = await _ensureInitialized();

    return initResult.fold((_) async {
      if (connectionString.trim().isEmpty) {
        return Failure(
          domain.ValidationFailure('Connection string cannot be empty'),
        );
      }

      final breaker = _getCircuitBreaker(connectionString);
      return breaker.execute(
        connectionString,
        () async {
          final connResult = await _service.connect(
            connectionString,
            options: _optionsResolver.defaultOptions.toOdbcConnectionOptionsForConnectionString(connectionString),
          );

          return connResult.fold(
            (connection) async {
              final disconnectResult = await _service.disconnect(
                connection.id,
              );
              return disconnectResult.fold(
                (_) => const Success(true),
                (error) => Failure(
                  OdbcFailureMapper.mapConnectionError(
                    error,
                    operation: 'disconnect_test_connection',
                  ),
                ),
              );
            },
            (error) {
              developer.log(
                'Connection test failed',
                name: 'database_gateway',
                level: 900,
                error: error,
              );
              return Failure(
                OdbcFailureMapper.mapConnectionError(
                  error,
                  operation: 'connect_test_connection',
                ),
              );
            },
          );
        },
      );
    }, Failure.new);
  }

  @override
  Future<Result<QueryResponse>> executeQuery(
    QueryRequest request, {
    Duration? timeout,
    String? database,
    CancellationToken? cancellationToken,
  }) async {
    final initResult = await _ensureInitialized();

    return initResult.fold(
      (_) async {
        final configResult = request.protection == null
            ? await _resolveConfigForQuery(request.configId)
            : await _configSource.resolveActiveConfig();

        return configResult.fold(
          (config) async {
            if (request.expectedSource != null || request.protection != null) {
              if (database == null || database.isEmpty || cancellationToken?.isCancelled == true) {
                return Failure(domain.ValidationFailure('Verified query requires an active database request.'));
              }
              final driver = DatabaseDriver.fromString(config.driverName);
              final protected = request.protection != null;
              final describe = request.protection == QueryProtection.describe;
              if (protected &&
                  (_flags?.guardedFor(driver, describe: describe) != true ||
                      config.agentId != request.agentId ||
                      request.configId != null && request.configId != config.id)) {
                return Failure(domain.ValidationFailure('Guard disabled for this driver.'));
              }
              var target = config;
              final restricted = protected && !describe && GuardedReaderStore.requiredFor(config);
              if (restricted) {
                if (database != config.databaseName ||
                    _readerStore == null ||
                    config.connectionString.isNotEmpty &&
                        config.connectionString !=
                            _connectionStringSource.generateConnectionStringForPersistence(config)) {
                  return Failure(domain.ValidationFailure('Restricted connection requires a saved, standard target.'));
                }
                final reader = await _readerStore.resolve(config);
                if (reader.isError()) return Failure(reader.exceptionOrNull()!);
                target = reader.getOrThrow();
              }
              return OdbcVerifiedQuery(
                OdbcSourceDiscovery(_service, _connectionStringSource, _connectionManager.directConnectionLimiter),
                preparedDescription: (
                  supports: _service.supportsDescribeQuery,
                  describe: (id, sql) async => (await _service.describeQuery(id, sql)).getOrThrow(),
                ),
                restrictedUser: restricted ? target.username : null,
                requiredDialect: protected
                    ? switch (driver) {
                        DatabaseDriver.postgreSQL => 'postgres',
                        DatabaseDriver.sqlAnywhere => 'sybase',
                        DatabaseDriver.sqlServer => 'mssql',
                        DatabaseDriver.unknown => 'unsupported',
                      }
                    : null,
              ).execute(request, target, database, timeout ?? const Duration(seconds: 30));
            }
            final localConfig = _buildDatabaseConfig(config);
            final connectionString = _resolveCachedConnectionString(
              config,
              localConfig,
              databaseOverride: database,
            );

            final breaker = _getCircuitBreaker(connectionString);
            return breaker.execute(
              connectionString,
              () => _retryCoordinator.executeQueryWithRetry(
                (remainingTimeout) => _queryExecutionOrchestrator.execute(
                  request,
                  connectionString,
                  localConfig,
                  timeout: remainingTimeout,
                  cancellationToken: cancellationToken,
                ),
                timeout: timeout,
                retryConnectionLossForReadOnly: SqlValidator.isReadOnlyQuery(request.query),
              ),
            );
          },
          (domainFailure) => Failure(
            _configurationLoadFailure(domainFailure, configId: request.configId),
          ),
        );
      },
      (error) => Failure(
        OdbcFailureMapper.mapConnectionError(
          error,
          operation: 'initialize_odbc',
          context: {
            'reason': OdbcContextConstants.odbcInitializationFailedReason,
            'user_message': 'Não foi possível inicializar o ambiente ODBC neste computador.',
          },
        ),
      ),
    );
  }

  @override
  Future<Result<List<SqlCommandResult>>> executeBatch(
    String agentId,
    List<SqlCommand> commands, {
    String? database,
    SqlExecutionOptions options = const SqlExecutionOptions(),
    Duration? timeout,
    String? sourceRpcRequestId,
    CancellationToken? cancellationToken,
  }) {
    return _batchExecutionOrchestrator.execute(
      agentId: agentId,
      commands: commands,
      database: database,
      options: options,
      timeout: timeout,
      sourceRpcRequestId: sourceRpcRequestId,
      cancellationToken: cancellationToken,
    );
  }

  @override
  Future<Result<int>> executeNonQuery(
    String query,
    Map<String, dynamic>? parameters, {
    Duration? timeout,
    String? database,
    CancellationToken? cancellationToken,
    String? sourceRpcRequestId,
  }) async {
    final initResult = await _ensureInitialized();

    return initResult.fold(
      (_) async {
        final configResult = await _resolveActiveConfig();

        return configResult.fold(
          (config) async {
            final localConfig = _buildDatabaseConfig(config);
            final connectionString = _resolveCachedConnectionString(
              config,
              localConfig,
              databaseOverride: database,
            );

            final breaker = _getCircuitBreaker(connectionString);
            return breaker.execute(
              connectionString,
              () => _retryCoordinator.executeQueryWithRetry(
                (remainingTimeout) => _nonQueryExecutionOrchestrator.execute(
                  query,
                  parameters,
                  connectionString,
                  timeout: remainingTimeout,
                  cancellationToken: cancellationToken,
                  sourceRpcRequestId: sourceRpcRequestId,
                ),
                timeout: timeout,
              ),
            );
          },
          (domainFailure) => Failure(_configurationLoadFailure(domainFailure)),
        );
      },
      Failure.new,
    );
  }

  @override
  Future<Result<int>> executeBulkInsert(
    BulkInsertRequest request, {
    Duration? timeout,
    String? database,
    CancellationToken? cancellationToken,
    String? sourceRpcRequestId,
  }) async {
    final validationFailure = OdbcBulkInsertExecutor.validate(request);
    if (validationFailure != null) {
      return Failure(validationFailure);
    }

    final initResult = await _ensureInitialized();
    return initResult.fold(
      (_) async {
        final configResult = await _resolveActiveConfig();
        return configResult.fold(
          (config) async {
            final localConfig = _buildDatabaseConfig(config);
            final connectionString = _resolveCachedConnectionString(
              config,
              localConfig,
              databaseOverride: database,
            );
            return _getCircuitBreaker(connectionString).execute(
              connectionString,
              () => _bulkInsertExecutor.executeDirect(
                request,
                connectionString,
                timeout: timeout,
                databaseType: localConfig.databaseType,
                cancellationToken: cancellationToken,
                sourceRpcRequestId: sourceRpcRequestId,
              ),
            );
          },
          (domainFailure) => Failure(
            domain.ConfigurationFailure.withContext(
              message: 'Failed to load database configuration for bulk insert',
              cause: domainFailure,
              context: {
                'reason': OdbcContextConstants.configurationLoadFailedReason,
                'operation': 'resolve_active_config_bulk_insert',
              },
            ),
          ),
        );
      },
      Failure.new,
    );
  }

  DatabaseConfig _buildDatabaseConfig(Config config) {
    return DatabaseConfig(
      driverName: config.odbcDriverName,
      username: config.username,
      password: config.password ?? '',
      database: config.databaseName,
      server: config.host,
      port: config.port,
      databaseType: mapOdbcDriverNameToDatabaseType(config.driverName),
    );
  }

  String _resolveCachedConnectionString(
    Config config,
    DatabaseConfig databaseConfig, {
    String? databaseOverride,
  }) {
    final override = databaseOverride?.trim() ?? '';
    final cacheKey = '${config.id}:${config.updatedAt.millisecondsSinceEpoch}:$override';
    return _connectionStringCache.resolve(
      cacheKey: cacheKey,
      compute: () => _resolveConnectionString(
        config,
        databaseConfig,
        databaseOverride: databaseOverride,
      ),
    );
  }

  String _resolveConnectionString(
    Config config,
    DatabaseConfig databaseConfig, {
    String? databaseOverride,
  }) {
    return OdbcConnectionStringRewriter.resolve(
      config,
      databaseConfig,
      _connectionStringSource,
      databaseOverride: databaseOverride,
    );
  }
}
