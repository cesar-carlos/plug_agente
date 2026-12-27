import 'package:plug_agente/core/config/outbound_compression_mode.dart';
import 'package:plug_agente/core/settings/app_settings_store.dart';
import 'package:plug_agente/domain/errors/failures.dart' as failures;
import 'package:plug_agente/domain/value_objects/database_driver.dart';
import 'package:result_dart/result_dart.dart';

/// Feature flags for controlling rollout and experimentation.
class FeatureFlags {
  FeatureFlags(this._prefs);

  final IAppSettingsStore _prefs;

  static const _readOnly = 'feature_enable_sql_read_only';
  static const _describe = 'feature_enable_sql_describe_query';
  static String _guardKey(bool describe, DatabaseDriver driver) {
    final base = describe ? _describe : _readOnly;
    if (driver == (describe ? DatabaseDriver.sqlServer : DatabaseDriver.postgreSQL)) return base;
    return '${base}_${driver.name}';
  }

  // Only capabilities available in the published dependency may be advertised.
  static bool supportsGuard(DatabaseDriver driver, {required bool describe}) =>
      driver != DatabaseDriver.unknown && !(describe && driver == DatabaseDriver.postgreSQL);

  bool guardedFor(DatabaseDriver driver, {required bool describe}) =>
      supportsGuard(driver, describe: describe) && (_prefs.getBool(_guardKey(describe, driver)) ?? false);

  bool get enableSqlReadOnly => DatabaseDriver.values.any((driver) => guardedFor(driver, describe: false));
  bool get enableSqlDescribeQuery => DatabaseDriver.values.any((driver) => guardedFor(driver, describe: true));

  Future<Result<Unit>> saveGuardedQuery({required bool describe, required bool enabled, DatabaseDriver? driver}) async {
    final target = driver ?? (describe ? DatabaseDriver.sqlServer : DatabaseDriver.postgreSQL);
    if (enabled && !supportsGuard(target, describe: describe)) {
      return Failure(
        failures.ConfigurationFailure.withContext(
          code: 'GUARD_DRIVER',
          message: 'The installed package does not provide this guarded operation.',
        ),
      );
    }
    final key = _guardKey(describe, target);
    final previous = _prefs.getBool(key);
    try {
      await _prefs.setBool(key, enabled);
      await _prefs.flushPendingPersistence();
      if (_prefs.lastPersistError != null) throw Exception('Settings persistence failed');
      return const Success(unit);
    } on Object catch (error) {
      try {
        if (previous == null) {
          await _prefs.remove(key);
        } else {
          await _prefs.setBool(key, previous);
        }
        await _prefs.flushPendingPersistence();
        if (_prefs.lastPersistError != null) throw Exception('Settings rollback failed');
      } on Object catch (rollbackError) {
        return Failure(
          failures.ConfigurationFailure.withContext(
            code: 'GUARD_RESTORE',
            message: 'Unable to restore SQL preference.',
            cause: error,
            context: {'rollbackError': rollbackError.runtimeType.toString()},
          ),
        );
      }
      return Failure(
        failures.ConfigurationFailure.withContext(
          code: 'GUARD_SAVE',
          message: 'Unable to save SQL preference.',
          cause: error,
        ),
      );
    }
  }

  /// Opt-in for dedicated homologation only while coordinated release is blocked.
  bool get enableSqlOperations => _prefs.getBool('feature_enable_sql_operations') ?? false;

  Future<void> setEnableSqlOperations(bool value) => _prefs.setBool('feature_enable_sql_operations', value);

  /// Prepares faithful I/O storage; capability advertisement still requires runtime readiness.
  bool get enableActionIo => _prefs.getBool('feature_enable_action_io') ?? false;

  Future<void> setEnableActionIo(bool value) => _prefs.setBool('feature_enable_action_io', value);

  /// Saves only the local opt-ins; approval, authorization and release gates are unchanged.
  Future<Result<Unit>> saveRemoteActionAccess({required bool remote, required bool io, bool? adHoc}) async {
    final previous = {
      'feature_enable_remote_agent_actions': enableRemoteAgentActions,
      'feature_enable_action_io': enableActionIo,
      if (adHoc != null) _keyEnableRemoteAdHocAgentActions: enableRemoteAdHocAgentActions,
    };
    try {
      await _prefs.setValues({
        'feature_enable_remote_agent_actions': remote,
        'feature_enable_action_io': io,
        _keyEnableRemoteAdHocAgentActions: ?adHoc,
      });
      await _prefs.flushPendingPersistence();
      if (_prefs.lastPersistError != null) throw Exception('Settings persistence failed');
      return const Success(unit);
    } on Object catch (error) {
      try {
        await _prefs.setValues(previous);
        await _prefs.flushPendingPersistence();
        if (_prefs.lastPersistError != null) throw Exception('Settings rollback persistence failed');
      } on Object catch (rollbackError) {
        return Failure(
          failures.ConfigurationFailure.withContext(
            message: 'Unable to restore remote action preferences.',
            cause: error,
            context: {'rollbackError': rollbackError.runtimeType.toString()},
          ),
        );
      }
      return Failure(
        failures.ConfigurationFailure.withContext(
          message: 'Unable to save remote action preferences.',
          cause: error,
        ),
      );
    }
  }

  // Keys
  static const _keyEnableBinaryPayload = 'feature_enable_binary_payload';
  static const _keyEnableCompression = 'feature_enable_compression';
  static const _keyOutboundCompressionMode = 'feature_outbound_compression_mode';
  static const _keyCompressionThreshold = 'feature_compression_threshold';
  static const _keyEnableClientTokenAuthorization = 'feature_enable_client_token_authorization';
  static const _keyEnableClientTokenPolicyIntrospection = 'feature_enable_client_token_policy_introspection';
  static const _keyEnableSocketApiVersionMeta = 'feature_enable_socket_api_version_meta';
  static const _keyEnableSocketNotificationsContract = 'feature_enable_socket_notifications_contract';
  static const _keyEnableSocketBatchStrictValidation = 'feature_enable_socket_batch_strict_validation';
  static const _keyEnableSocketIdempotency = 'feature_enable_socket_idempotency';
  static const _keyEnableSocketTimeoutByStage = 'feature_enable_socket_timeout_by_stage';
  static const _keyEnableSocketDeliveryGuarantees = 'feature_enable_socket_delivery_guarantees';
  static const _keyEnableSocketCancelMethod = 'feature_enable_socket_cancel_method';
  static const _keyEnableSocketSchemaValidation = 'feature_enable_socket_schema_validation';
  static const _keyEnableSocketOutgoingContractValidation = 'feature_enable_socket_outgoing_contract_validation';
  static const _keyEnableSocketSummarizeLargePayloadLogs = 'feature_enable_socket_summarize_large_payload_logs';
  static const _keyEnableSocketJwksValidation = 'feature_enable_socket_jwks_validation';
  static const _keyEnableSocketRevokedTokenInSession = 'feature_enable_socket_revoked_token_in_session';
  static const _keyEnableSocketStreamingChunks = 'feature_enable_socket_streaming_chunks';
  static const _keyEnableSocketBackpressure = 'feature_enable_socket_backpressure';
  static const _keyEnableSocketStreamingFromDb = 'feature_enable_socket_streaming_from_db';
  static const _keyEnableTokenAudit = 'feature_enable_token_audit';
  static const _keyEnablePayloadSigning = 'feature_enable_payload_signing';
  static const _keyRequireIncomingPayloadSignatures = 'feature_require_incoming_payload_signatures';
  static const _keyEnableOdbcPaginatedSqlDebugLog = 'feature_enable_odbc_paginated_sql_debug_log';
  static const _keyEnableDashboardSqlInvestigationFeed = 'feature_enable_dashboard_sql_investigation_feed';
  static const _keyEnableOdbcExperimentalDriverAdaptivePooling =
      'feature_enable_odbc_experimental_driver_adaptive_pooling';
  static const _keyHubPersistentRetryMaxFailedTicks = 'feature_hub_persistent_retry_max_failed_ticks';
  static const _keyHubPersistentUnreachableMaxFailedTicks = 'feature_hub_persistent_unreachable_max_failed_ticks';
  static const _keyHubPersistentRetryIntervalSeconds = 'feature_hub_persistent_retry_interval_seconds';
  static const _keyEnableHubHardReloginRecovery = 'feature_enable_hub_hard_relogin_recovery';
  static const _keyHubHardReloginFailureThreshold = 'feature_hub_hard_relogin_failure_threshold';
  static const _keyEnableAgentActions = 'feature_enable_agent_actions';
  static const _keyEnableRemoteAgentActions = 'feature_enable_remote_agent_actions';
  static const _keyEnableRemoteAdHocAgentActions = 'feature_enable_remote_ad_hoc_agent_actions';
  static const _keyEnableElevatedAgentActions = 'feature_enable_elevated_agent_actions';
  static const _keyEnableAgentActionRemoteAudit = 'feature_enable_agent_action_remote_audit';
  static const _keyEnableAgentActionsMaintenanceMode = 'feature_enable_agent_actions_maintenance_mode';
  static const _keyEnableAgentActionsMaintenanceStrictMode = 'feature_enable_agent_actions_maintenance_strict_mode';
  static const _keyEnableAgentActionDangerousCommandWarnMode =
      'feature_enable_agent_action_dangerous_command_warn_mode';
  static const _keyEnableParallelJsonRpcBatchDispatch = 'feature_enable_parallel_json_rpc_batch_dispatch';

  /// Binary PayloadFrame transport is mandatory in the current socket contract.
  ///
  /// The getter is hard-coded to `true` because the hub no longer supports the
  /// legacy text framing. The setter is retained for API compatibility but
  /// cannot meaningfully disable binary transport.
  bool get enableBinaryPayload => true;

  Future<void> setEnableBinaryPayload(bool value) async {
    // Binary transport is always required; value is ignored.
    await _prefs.setBool(_keyEnableBinaryPayload, true);
  }

  /// Whether outbound compression is enabled (any mode other than `none`).
  bool get enableCompression => outboundCompressionMode != OutboundCompressionMode.none;

  /// Persisted strategy for agent -> hub PayloadFrame compression.
  OutboundCompressionMode get outboundCompressionMode {
    final stored = _prefs.getString(_keyOutboundCompressionMode);
    if (stored == OutboundCompressionMode.none.storageName) {
      return OutboundCompressionMode.none;
    }
    if (stored == OutboundCompressionMode.gzip.storageName) {
      return OutboundCompressionMode.gzip;
    }
    if (stored == OutboundCompressionMode.auto.storageName) {
      return OutboundCompressionMode.auto;
    }
    return (_prefs.getBool(_keyEnableCompression) ?? true)
        ? OutboundCompressionMode.auto
        : OutboundCompressionMode.none;
  }

  Future<void> setOutboundCompressionMode(OutboundCompressionMode mode) async {
    await _prefs.setString(_keyOutboundCompressionMode, mode.storageName);
    await _prefs.setBool(
      _keyEnableCompression,
      mode != OutboundCompressionMode.none,
    );
  }

  Future<void> setEnableCompression(bool value) async {
    if (value) {
      await _prefs.setBool(_keyEnableCompression, true);
      final stored = _prefs.getString(_keyOutboundCompressionMode);
      if (stored == null || stored == OutboundCompressionMode.none.storageName) {
        await _prefs.setString(
          _keyOutboundCompressionMode,
          OutboundCompressionMode.auto.storageName,
        );
      }
    } else {
      await setOutboundCompressionMode(OutboundCompressionMode.none);
    }
  }

  /// Compression threshold in bytes.
  int get compressionThreshold => _prefs.getInt(_keyCompressionThreshold) ?? 4096;

  Future<void> setCompressionThreshold(int value) async {
    await _prefs.setInt(_keyCompressionThreshold, value);
  }

  /// Whether client token authorization is enabled (enforcement before SQL).
  bool get enableClientTokenAuthorization => _prefs.getBool(_keyEnableClientTokenAuthorization) ?? true;

  Future<void> setEnableClientTokenAuthorization(bool value) async {
    await _prefs.setBool(_keyEnableClientTokenAuthorization, value);
  }

  /// When false, `client_token.getPolicy` is rejected even if SQL auth is enabled.
  bool get enableClientTokenPolicyIntrospection => _prefs.getBool(_keyEnableClientTokenPolicyIntrospection) ?? true;

  Future<void> setEnableClientTokenPolicyIntrospection(bool value) async {
    await _prefs.setBool(_keyEnableClientTokenPolicyIntrospection, value);
  }

  /// Whether to include api_version and meta in RPC v2 requests/responses.
  bool get enableSocketApiVersionMeta => _prefs.getBool(_keyEnableSocketApiVersionMeta) ?? true;

  Future<void> setEnableSocketApiVersionMeta(bool value) async {
    await _prefs.setBool(_keyEnableSocketApiVersionMeta, value);
  }

  /// Whether to enforce notification contract (request without id, no response).
  bool get enableSocketNotificationsContract => _prefs.getBool(_keyEnableSocketNotificationsContract) ?? true;

  Future<void> setEnableSocketNotificationsContract(bool value) async {
    await _prefs.setBool(_keyEnableSocketNotificationsContract, value);
  }

  /// Whether to enforce strict batch validation (unique IDs, limits).
  bool get enableSocketBatchStrictValidation => _prefs.getBool(_keyEnableSocketBatchStrictValidation) ?? true;

  Future<void> setEnableSocketBatchStrictValidation(bool value) async {
    await _prefs.setBool(_keyEnableSocketBatchStrictValidation, value);
  }

  /// Whether to deduplicate requests by idempotency_key.
  bool get enableSocketIdempotency => _prefs.getBool(_keyEnableSocketIdempotency) ?? false;

  Future<void> setEnableSocketIdempotency(bool value) async {
    await _prefs.setBool(_keyEnableSocketIdempotency, value);
  }

  /// Whether to classify timeouts by stage (SQL, transport, ack).
  bool get enableSocketTimeoutByStage => _prefs.getBool(_keyEnableSocketTimeoutByStage) ?? false;

  Future<void> setEnableSocketTimeoutByStage(bool value) async {
    await _prefs.setBool(_keyEnableSocketTimeoutByStage, value);
  }

  /// Whether to enforce delivery guarantees (ack/retry) for critical events.
  ///
  /// Defaulted to `true` because the hub arms a 1 s timer expecting
  /// `rpc:request_ack` (`SOCKET_AGENT_ACK_TIMEOUT_MS`) and re-emits the entire
  /// `rpc:request` if the ack never arrives. Without this flag every SQL relay
  /// taking more than ~1 s would force the agent to parse, validate, verify,
  /// and dispatch the same payload twice — wasting CPU and inflating
  /// `agent_to_hub_ms`. See `plug_server/docs/plug_agente/03_performance_roadmap.md`
  /// item 1.
  bool get enableSocketDeliveryGuarantees => _prefs.getBool(_keyEnableSocketDeliveryGuarantees) ?? true;

  Future<void> setEnableSocketDeliveryGuarantees(bool value) async {
    await _prefs.setBool(_keyEnableSocketDeliveryGuarantees, value);
  }

  /// Whether sql.cancel method is enabled for cancelling in-flight queries.
  bool get enableSocketCancelMethod => _prefs.getBool(_keyEnableSocketCancelMethod) ?? true;

  Future<void> setEnableSocketCancelMethod(bool value) async {
    await _prefs.setBool(_keyEnableSocketCancelMethod, value);
  }

  /// Whether to validate RPC request payload against JSON schema at entry.
  bool get enableSocketSchemaValidation => _prefs.getBool(_keyEnableSocketSchemaValidation) ?? true;

  Future<void> setEnableSocketSchemaValidation(bool value) async {
    await _prefs.setBool(_keyEnableSocketSchemaValidation, value);
  }

  /// Validates outgoing `rpc:response` bodies against the RPC contract schema.
  ///
  /// Incoming request validation is still controlled by
  /// `enableSocketSchemaValidation`. When both are enabled, very large outgoing
  /// payloads may skip validation (see
  /// `ConnectionConstants.socketOutgoingContractValidationMaxBytes`).
  bool get enableSocketOutgoingContractValidation => _prefs.getBool(_keyEnableSocketOutgoingContractValidation) ?? true;

  Future<void> setEnableSocketOutgoingContractValidation(bool value) async {
    await _prefs.setBool(_keyEnableSocketOutgoingContractValidation, value);
  }

  /// When true, large payloads passed to the socket message tracer are replaced
  /// by a compact summary to avoid copying huge maps/lists through the callback.
  bool get enableSocketSummarizeLargePayloadLogs => _prefs.getBool(_keyEnableSocketSummarizeLargePayloadLogs) ?? true;

  Future<void> setEnableSocketSummarizeLargePayloadLogs(bool value) async {
    await _prefs.setBool(_keyEnableSocketSummarizeLargePayloadLogs, value);
  }

  /// Whether to cryptographically validate client tokens via JWKS
  /// (issuer, audience, kid, algorithm allowlist).
  bool get enableSocketJwksValidation => _prefs.getBool(_keyEnableSocketJwksValidation) ?? false;

  Future<void> setEnableSocketJwksValidation(bool value) async {
    await _prefs.setBool(_keyEnableSocketJwksValidation, value);
  }

  /// Whether to reject tokens in revoked store for session (no reconnect needed).
  bool get enableSocketRevokedTokenInSession => _prefs.getBool(_keyEnableSocketRevokedTokenInSession) ?? true;

  Future<void> setEnableSocketRevokedTokenInSession(bool value) async {
    await _prefs.setBool(_keyEnableSocketRevokedTokenInSession, value);
  }

  /// Whether to send large query results as ordered chunks (rpc:chunk,
  /// rpc:complete) instead of a single payload.
  ///
  /// Defaulted to `true` so the agent can negotiate streaming with hubs that
  /// advertise `streamingResults`. Streaming is still gated by the negotiated
  /// extension and the hub's `HUB_STREAMING_ROW_THRESHOLD`; small result sets
  /// continue to flow as a single `rpc:response`. Avoids buffering huge
  /// in-memory payloads and improves TTFB for large queries. See
  /// `plug_server/docs/plug_agente/03_performance_roadmap.md` item 2.
  bool get enableSocketStreamingChunks => _prefs.getBool(_keyEnableSocketStreamingChunks) ?? true;

  Future<void> setEnableSocketStreamingChunks(bool value) async {
    await _prefs.setBool(_keyEnableSocketStreamingChunks, value);
  }

  /// Whether to apply backpressure via rpc:stream.pull (client controls
  /// consumption rate).
  ///
  /// Seeded from `.env` (`feature_enable_socket_backpressure`) on first boot when
  /// unset; persisted app prefs in global `settings.json` always override env.
  ///
  /// Defaulted to `true` alongside streaming defaults so large result sets use
  /// rpc:stream.pull credits instead of unbounded passthrough buffering.
  bool get enableSocketBackpressure => _prefs.getBool(_keyEnableSocketBackpressure) ?? true;

  Future<void> setEnableSocketBackpressure(bool value) async {
    await _prefs.setBool(_keyEnableSocketBackpressure, value);
  }

  /// Whether to stream large results directly from DB (reduces memory).
  bool get enableSocketStreamingFromDb => _prefs.getBool(_keyEnableSocketStreamingFromDb) ?? true;

  Future<void> setEnableSocketStreamingFromDb(bool value) async {
    await _prefs.setBool(_keyEnableSocketStreamingFromDb, value);
  }

  /// Whether to persist token management audit trail (create/revoke/revoked).
  bool get enableTokenAudit => _prefs.getBool(_keyEnableTokenAudit) ?? false;

  Future<void> setEnableTokenAudit(bool value) async {
    await _prefs.setBool(_keyEnableTokenAudit, value);
  }

  /// Whether to sign outgoing payloads when a signing key is configured.
  bool get enablePayloadSigning => _prefs.getBool(_keyEnablePayloadSigning) ?? false;

  Future<void> setEnablePayloadSigning(bool value) async {
    await _prefs.setBool(_keyEnablePayloadSigning, value);
  }

  /// Whether inbound transport frames must be signed before the hub negotiates
  /// a mandatory signature policy. After negotiation, the protocol's
  /// `signatureRequired` value is authoritative.
  bool get requireIncomingPayloadSignatures => _prefs.getBool(_keyRequireIncomingPayloadSignatures) ?? false;

  Future<void> setRequireIncomingPayloadSignatures(bool value) async {
    await _prefs.setBool(_keyRequireIncomingPayloadSignatures, value);
  }

  /// Logs final paginated SQL at debug level when the agent rewrites queries
  /// (managed pagination). Off by default; avoid enabling in production with
  /// sensitive data.
  bool get enableOdbcPaginatedSqlDebugLog => _prefs.getBool(_keyEnableOdbcPaginatedSqlDebugLog) ?? false;

  Future<void> setEnableOdbcPaginatedSqlDebugLog(bool value) async {
    await _prefs.setBool(_keyEnableOdbcPaginatedSqlDebugLog, value);
  }

  /// When false, SQL investigation feed is not recorded or shown (reduces exposure of SQL text).
  bool get enableDashboardSqlInvestigationFeed => _prefs.getBool(_keyEnableDashboardSqlInvestigationFeed) ?? true;

  /// Whether eligible drivers may use the adaptive ODBC pool selector.
  bool get enableOdbcExperimentalDriverAdaptivePooling =>
      _prefs.getBool(_keyEnableOdbcExperimentalDriverAdaptivePooling) ?? true;

  Future<void> setEnableOdbcExperimentalDriverAdaptivePooling(bool value) async {
    await _prefs.setBool(_keyEnableOdbcExperimentalDriverAdaptivePooling, value);
  }

  Future<void> setEnableDashboardSqlInvestigationFeed(bool value) async {
    await _prefs.setBool(_keyEnableDashboardSqlInvestigationFeed, value);
  }

  /// When set, overrides the default max failed ticks and env
  /// (`HUB_PERSISTENT_RETRY_MAX_FAILED_TICKS`). `0` = unlimited retries.
  int? get hubPersistentRetryMaxFailedTicksOverride {
    if (!_prefs.containsKey(_keyHubPersistentRetryMaxFailedTicks)) {
      return null;
    }
    return _prefs.getInt(_keyHubPersistentRetryMaxFailedTicks) ?? 0;
  }

  Future<void> setHubPersistentRetryMaxFailedTicksOverride(int? value) async {
    if (value == null) {
      await _prefs.remove(_keyHubPersistentRetryMaxFailedTicks);
    } else {
      await _prefs.setInt(_keyHubPersistentRetryMaxFailedTicks, value);
    }
  }

  /// When set, overrides unreachable-hub budget and env
  /// (`HUB_PERSISTENT_UNREACHABLE_MAX_FAILED_TICKS`). `0` = unlimited.
  int? get hubPersistentUnreachableMaxFailedTicksOverride {
    if (!_prefs.containsKey(_keyHubPersistentUnreachableMaxFailedTicks)) {
      return null;
    }
    return _prefs.getInt(_keyHubPersistentUnreachableMaxFailedTicks) ?? 0;
  }

  Future<void> setHubPersistentUnreachableMaxFailedTicksOverride(int? value) async {
    if (value == null) {
      await _prefs.remove(_keyHubPersistentUnreachableMaxFailedTicks);
    } else {
      await _prefs.setInt(_keyHubPersistentUnreachableMaxFailedTicks, value);
    }
  }

  /// When set, overrides the default persistent retry interval and env
  /// (`HUB_PERSISTENT_RETRY_INTERVAL_SECONDS`). Clamped between 5 and 86400 seconds.
  int? get hubPersistentRetryIntervalSecondsOverride {
    if (!_prefs.containsKey(_keyHubPersistentRetryIntervalSeconds)) {
      return null;
    }
    return _prefs.getInt(_keyHubPersistentRetryIntervalSeconds);
  }

  Future<void> setHubPersistentRetryIntervalSecondsOverride(int? value) async {
    if (value == null) {
      await _prefs.remove(_keyHubPersistentRetryIntervalSeconds);
    } else {
      await _prefs.setInt(_keyHubPersistentRetryIntervalSeconds, value);
    }
  }

  Future<void> resetHubResilienceOverrides() async {
    await _prefs.remove(_keyHubPersistentRetryMaxFailedTicks);
    await _prefs.remove(_keyHubPersistentUnreachableMaxFailedTicks);
    await _prefs.remove(_keyHubPersistentRetryIntervalSeconds);
  }

  /// Whether reconnect recovery may escalate to automatic hard relogin
  /// (logout -> login -> reconnect) when retries keep failing.
  bool get enableHubHardReloginRecovery => _prefs.getBool(_keyEnableHubHardReloginRecovery) ?? true;

  Future<void> setEnableHubHardReloginRecovery(bool value) async {
    await _prefs.setBool(_keyEnableHubHardReloginRecovery, value);
  }

  /// Number of consecutive failed reconnect attempts before escalating to
  /// automatic hard relogin. Clamped in callers to safe bounds.
  int get hubHardReloginFailureThreshold => _prefs.getInt(_keyHubHardReloginFailureThreshold) ?? 3;

  Future<void> setHubHardReloginFailureThreshold(int value) async {
    await _prefs.setInt(_keyHubHardReloginFailureThreshold, value);
  }

  /// Whether the local agent actions subsystem is enabled.
  bool get enableAgentActions => _prefs.getBool(_keyEnableAgentActions) ?? true;

  Future<void> setEnableAgentActions(bool value) async {
    await _prefs.setBool(_keyEnableAgentActions, value);
  }

  /// Whether the Hub may run locally approved saved actions.
  bool get enableRemoteAgentActions => _prefs.getBool(_keyEnableRemoteAgentActions) ?? false;

  Future<void> setEnableRemoteAgentActions(bool value) async {
    await _prefs.setBool(_keyEnableRemoteAgentActions, value);
  }

  /// Whether the Hub may send ad-hoc command actions.
  bool get enableRemoteAdHocAgentActions => _prefs.getBool(_keyEnableRemoteAdHocAgentActions) ?? false;

  Future<void> setEnableRemoteAdHocAgentActions(bool value) async {
    await _prefs.setBool(_keyEnableRemoteAdHocAgentActions, value);
  }

  /// Whether elevated actions may use the Windows elevated runner bridge.
  bool get enableElevatedAgentActions => _prefs.getBool(_keyEnableElevatedAgentActions) ?? false;

  Future<void> setEnableElevatedAgentActions(bool value) async {
    await _prefs.setBool(_keyEnableElevatedAgentActions, value);
  }

  /// When true, each completed `agent.action.*` JSON-RPC call appends one row to
  /// the local Drift audit table (no secrets, no raw command).
  bool get enableAgentActionRemoteAudit => _prefs.getBool(_keyEnableAgentActionRemoteAudit) ?? true;

  Future<void> setEnableAgentActionRemoteAudit(bool value) async {
    await _prefs.setBool(_keyEnableAgentActionRemoteAudit, value);
  }

  /// When true, scheduled/lifecycle/remote action side effects are blocked.
  bool get enableAgentActionsMaintenanceMode => _prefs.getBool(_keyEnableAgentActionsMaintenanceMode) ?? false;

  Future<void> setEnableAgentActionsMaintenanceMode(bool value) async {
    await _prefs.setBool(_keyEnableAgentActionsMaintenanceMode, value);
  }

  /// When true together with [enableAgentActionsMaintenanceMode], manual local UI
  /// executions are blocked as well as remote and scheduled runs.
  bool get enableAgentActionsMaintenanceStrictMode =>
      _prefs.getBool(_keyEnableAgentActionsMaintenanceStrictMode) ?? false;

  Future<void> setEnableAgentActionsMaintenanceStrictMode(bool value) async {
    await _prefs.setBool(_keyEnableAgentActionsMaintenanceStrictMode, value);
  }

  /// When true, dangerous command-line patterns warn in preflight and require
  /// explicit confirmation before local manual run instead of hard blocking.
  bool get enableAgentActionDangerousCommandWarnMode =>
      _prefs.getBool(_keyEnableAgentActionDangerousCommandWarnMode) ?? false;

  Future<void> setEnableAgentActionDangerousCommandWarnMode(bool value) async {
    await _prefs.setBool(_keyEnableAgentActionDangerousCommandWarnMode, value);
  }

  /// When true, read-only JSON-RPC batches may dispatch whitelisted methods in
  /// parallel (bounded pool) after sequential guard evaluation, when the hub
  /// also negotiates `parallelBatchDispatch`.
  /// Parallel dispatch for read-only sql.execute items in JSON-RPC batches.
  /// Negotiation-gated: only activates when the hub also advertises support in
  /// capabilities. Uses a pool-aware semaphore to avoid ODBC oversubscription.
  bool get enableParallelJsonRpcBatchDispatch => _prefs.getBool(_keyEnableParallelJsonRpcBatchDispatch) ?? true;

  Future<void> setEnableParallelJsonRpcBatchDispatch(bool value) async {
    await _prefs.setBool(_keyEnableParallelJsonRpcBatchDispatch, value);
  }

  /// Rollback helper: keeps local actions UI/scheduling but disables Hub-side effects.
  Future<void> disableAgentActionsRemoteRollout() async {
    await setEnableRemoteAgentActions(false);
    await setEnableRemoteAdHocAgentActions(false);
    await setEnableElevatedAgentActions(false);
  }

  /// Resets all feature flags to default values.
  Future<void> resetToDefaults() async {
    await setEnableBinaryPayload(true);
    await setOutboundCompressionMode(OutboundCompressionMode.auto);
    await setCompressionThreshold(4096);
    await setEnableClientTokenAuthorization(true);
    await setEnableClientTokenPolicyIntrospection(true);
    await setEnableSocketApiVersionMeta(true);
    await setEnableSocketNotificationsContract(true);
    await setEnableSocketBatchStrictValidation(true);
    await setEnableSocketIdempotency(false);
    await setEnableSocketTimeoutByStage(false);
    await setEnableSocketDeliveryGuarantees(true);
    await setEnableSocketCancelMethod(true);
    await setEnableSocketSchemaValidation(true);
    await setEnableSocketOutgoingContractValidation(true);
    await setEnableSocketSummarizeLargePayloadLogs(true);
    await setEnableSocketJwksValidation(false);
    await setEnableSocketRevokedTokenInSession(true);
    await setEnableSocketStreamingChunks(true);
    await setEnableSocketBackpressure(true);
    await setEnableSocketStreamingFromDb(true);
    await setEnableTokenAudit(false);
    await setEnablePayloadSigning(false);
    await setRequireIncomingPayloadSignatures(false);
    await setEnableOdbcPaginatedSqlDebugLog(false);
    await setEnableDashboardSqlInvestigationFeed(true);
    await setEnableOdbcExperimentalDriverAdaptivePooling(true);
    await setEnableHubHardReloginRecovery(true);
    await setHubHardReloginFailureThreshold(3);
    await setEnableAgentActions(true);
    await setEnableRemoteAgentActions(false);
    await setEnableRemoteAdHocAgentActions(false);
    await setEnableElevatedAgentActions(false);
    await setEnableAgentActionsMaintenanceMode(false);
    await setEnableAgentActionsMaintenanceStrictMode(false);
    await setEnableAgentActionDangerousCommandWarnMode(false);
    await setEnableAgentActionRemoteAudit(true);
    await setEnableParallelJsonRpcBatchDispatch(true);
    await resetHubResilienceOverrides();
  }
}
