import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:collection/collection.dart';
import 'package:flutter/services.dart';
import 'package:json_schema/json_schema.dart';
import 'package:path/path.dart' as path;
import 'package:plug_agente/core/logger/app_logger.dart';

/// Identifiers of the JSON Schemas bundled under
/// `docs/communication/schemas/*.json` (kept in sync with the directory).
class TransportSchemaIds {
  TransportSchemaIds._();

  static const String payloadFrame = 'payload-frame.schema.json';
  static const String rpcRequest = 'rpc.request.schema.json';
  static const String rpcResponse = 'rpc.response.schema.json';
  static const String rpcError = 'rpc.error.schema.json';
  static const String rpcBatchRequest = 'rpc.batch.request.schema.json';
  static const String rpcBatchResponse = 'rpc.batch.response.schema.json';
  static const String agentRegister = 'agent.register.schema.json';
  static const String agentCapabilities = 'agent.capabilities.schema.json';
  static const String agentReady = 'agent.ready.schema.json';
  static const String agentProfile = 'agent.profile.schema.json';
  static const String paramsSourceSchema = 'rpc.params.source-schema.schema.json';
  static const String resultSourceSchema = 'rpc.result.source-schema.schema.json';
  static const String paramsSqlDescribeQuery = 'rpc.params.sql-describe-query.schema.json';
  static const String resultSqlDescribeQuery = 'rpc.result.sql-describe-query.schema.json';
  static const String paramsSourceDiscovery = 'rpc.params.source-discovery.schema.json';
  static const String resultSourceDiscovery = 'rpc.result.source-discovery.schema.json';
  static const String paramsSqlOperationExecute = 'rpc.params.sql-operation-execute.schema.json';
  static const String paramsSqlOperationReference = 'rpc.params.sql-operation-reference.schema.json';
  static const String resultSqlOperation = 'rpc.result.sql-operation.schema.json';
  static const String paramsSqlExecute = 'rpc.params.sql-execute.schema.json';
  static const String paramsSqlExecuteBatch = 'rpc.params.sql-execute-batch.schema.json';
  static const String paramsSqlBulkInsert = 'rpc.params.sql-bulk-insert.schema.json';
  static const String paramsSqlCancel = 'rpc.params.sql-cancel.schema.json';
  static const String paramsAgentGetProfile = 'rpc.params.agent-get-profile.schema.json';
  static const String paramsAgentGetHealth = 'rpc.params.agent-get-health.schema.json';
  static const String paramsAgentActionGetExecution = 'rpc.params.agent-action-get-execution.schema.json';
  static const String paramsAgentActionRun = 'rpc.params.agent-action-run.schema.json';
  static const String paramsAgentActionValidateRun = 'rpc.params.agent-action-validate-run.schema.json';
  static const String paramsAgentActionCancel = 'rpc.params.agent-action-cancel.schema.json';
  static const String paramsClientTokenGetPolicy = 'rpc.params.client-token-get-policy.schema.json';
  static const String resultSqlExecute = 'rpc.result.sql-execute.schema.json';
  static const String resultSqlExecuteBatch = 'rpc.result.sql-execute-batch.schema.json';
  static const String resultSqlBulkInsert = 'rpc.result.sql-bulk-insert.schema.json';
  static const String resultSqlCancel = 'rpc.result.sql-cancel.schema.json';
  static const String resultAgentGetProfile = 'rpc.result.agent-get-profile.schema.json';
  static const String resultAgentGetHealth = 'rpc.result.agent-get-health.schema.json';
  static const String resultAgentActionGetExecution = 'rpc.result.agent-action-get-execution.schema.json';
  static const String resultAgentActionValidateRun = 'rpc.result.agent-action-validate-run.schema.json';
  static const String resultAgentActionCancel = 'rpc.result.agent-action-cancel.schema.json';
  static const String resultClientTokenGetPolicy = 'rpc.result.client-token-get-policy.schema.json';
  static const String streamChunk = 'rpc.stream.chunk.schema.json';
  static const String streamComplete = 'rpc.stream.complete.schema.json';
  static const String streamPull = 'rpc.stream.pull.schema.json';

  static const String paramsAgentActionSendInput = 'rpc.params.agent-action-send-input.schema.json';
  static const String actionIoCapability = 'action-io.capability.schema.json';
  static const String actionIoConfiguration = 'action-io.configuration.schema.json';
  static const String resultAgentActionSendInput = 'rpc.result.agent-action-send-input.schema.json';
  static const String paramsAgentActionCloseInput = 'rpc.params.agent-action-close-input.schema.json';
  static const String resultAgentActionCloseInput = 'rpc.result.agent-action-close-input.schema.json';
  static const String paramsAgentActionGetInputStatus = 'rpc.params.agent-action-get-input-status.schema.json';
  static const String resultAgentActionGetInputStatus = 'rpc.result.agent-action-get-input-status.schema.json';
  static const String paramsAgentActionReadIo = 'rpc.params.agent-action-read-io.schema.json';
  static const String resultAgentActionReadIo = 'rpc.result.agent-action-read-io.schema.json';
  static const String paramsAgentActionListAvailable = 'rpc.params.agent-action-list-available.schema.json';
  static const String paramsAgentActionFindExecution = 'rpc.params.agent-action-find-execution.schema.json';
  static const String resultAgentActionListAvailable = 'rpc.result.agent-action-list-available.schema.json';
  static const String resultAgentActionFindExecution = 'rpc.result.agent-action-find-execution.schema.json';

  static const List<String> all = [
    actionIoCapability,
    actionIoConfiguration,
    paramsAgentActionSendInput,
    resultAgentActionSendInput,
    paramsAgentActionCloseInput,
    resultAgentActionCloseInput,
    paramsAgentActionGetInputStatus,
    resultAgentActionGetInputStatus,
    paramsAgentActionReadIo,
    resultAgentActionReadIo,
    paramsAgentActionListAvailable,
    paramsAgentActionFindExecution,
    resultAgentActionListAvailable,
    resultAgentActionFindExecution,

    payloadFrame,
    rpcRequest,
    rpcResponse,
    rpcError,
    rpcBatchRequest,
    rpcBatchResponse,
    agentRegister,
    agentCapabilities,
    agentReady,
    agentProfile,
    paramsSourceSchema,
    resultSourceSchema,
    paramsSqlDescribeQuery,
    resultSqlDescribeQuery,
    paramsSourceDiscovery,
    resultSourceDiscovery,
    paramsSqlOperationExecute,
    paramsSqlOperationReference,
    resultSqlOperation,
    paramsSqlExecute,
    paramsSqlExecuteBatch,
    paramsSqlBulkInsert,
    paramsSqlCancel,
    paramsAgentGetProfile,
    paramsAgentGetHealth,
    paramsAgentActionGetExecution,
    paramsAgentActionRun,
    paramsAgentActionValidateRun,
    paramsAgentActionCancel,
    paramsClientTokenGetPolicy,
    resultSqlExecute,
    resultSqlExecuteBatch,
    resultSqlBulkInsert,
    resultSqlCancel,
    resultAgentGetProfile,
    resultAgentGetHealth,
    resultAgentActionGetExecution,
    resultAgentActionValidateRun,
    resultAgentActionCancel,
    resultClientTokenGetPolicy,
    streamChunk,
    streamComplete,
    streamPull,
  ];
}

/// Loads JSON Schemas from `docs/communication/schemas/` (asset bundle in
/// production, file system fallback in dev/headless tests). Once loaded each
/// schema is cached and exposed by short identifier (the file name).
///
/// The loader resolves cross-schema `$ref` lookups by registering every
/// loaded schema in a `SchemaRegistry` so references like
/// `./agent.profile.schema.json` resolve without network access.
class TransportSchemaLoader {
  TransportSchemaLoader({
    Future<String> Function(String key)? assetLoader,
    Future<String> Function(String filePath)? fileLoader,
    String Function()? cwdProvider,
  }) : _assetLoader = assetLoader ?? rootBundle.loadString,
       _fileLoader = fileLoader ?? _defaultFileLoader,
       _cwdProvider = cwdProvider ?? _defaultCwdProvider;

  static const String _assetPrefix = 'docs/communication/schemas/';

  final Future<String> Function(String key) _assetLoader;
  final Future<String> Function(String filePath) _fileLoader;
  final String Function() _cwdProvider;

  final Map<String, JsonSchema> _schemas = {};
  Future<void>? _loadAllFuture;

  /// Loads every schema in [TransportSchemaIds.all]. Idempotent: subsequent
  /// calls reuse the same future. Failures for individual schemas are logged
  /// and leave that schema unavailable. Runtime validation refuses payloads
  /// requiring an unavailable schema; unrelated schemas remain usable.
  Future<void> loadAll() {
    return _loadAllFuture ??= _loadAllInternal();
  }

  /// Returns the loaded schema for [id] or `null` when it hasn't been loaded
  /// (either because [loadAll] hasn't been awaited or because the asset
  /// failed to load).
  JsonSchema? get(String id) => _schemas[id];

  Iterable<String> get loadedIds => _schemas.keys;

  Future<void> _loadAllInternal() async {
    // First pass: read all source bytes so we can resolve local `$ref`s
    // synchronously via a [RefProvider]. Done in a separate pass because
    // [JsonSchema.create] needs the provider to be ready before it inspects
    // schemas that reference siblings (e.g. rpc.response -> rpc.error).
    final rawById = <String, Object>{};
    for (final id in TransportSchemaIds.all) {
      try {
        final content = await _readSchemaContent(id);
        rawById[id] = jsonDecode(content) as Object;
      } on Object catch (e, stack) {
        AppLogger.warning('Failed to read JSON Schema $id: $e', e, stack);
      }
    }
    final refProvider = RefProvider.sync((ref) {
      final segment = Uri.tryParse(ref)?.pathSegments.lastOrNull;
      if (segment == null) return null;
      final raw = rawById[segment];
      if (raw is Map<String, dynamic>) return raw;
      return null;
    });

    final pending = <String>[];
    for (final entry in rawById.entries) {
      try {
        final schema = JsonSchema.create(entry.value, refProvider: refProvider);
        _schemas[entry.key] = schema;
      } on Object catch (e, stack) {
        AppLogger.warning(
          'Failed to compile JSON Schema ${entry.key}: $e',
          e,
          stack,
        );
        pending.add(entry.key);
      }
    }
    if (pending.isNotEmpty) {
      AppLogger.warning(
        'Skipped ${pending.length} schemas during boot: ${pending.join(', ')}',
      );
    }
    _warmupHotSchemas();
  }

  /// Exercises the `validate(payload)` path on the schemas hit by every inbound
  /// and outbound RPC frame so any one-time initialization inside the
  /// `json_schema` package is paid at boot, not on the first request after
  /// reconnect. The result of each call is intentionally discarded — the goal
  /// is wall-clock warmup, not validation correctness. See
  /// `plug_server/docs/plug_agente/03_performance_roadmap.md` item 9.
  void _warmupHotSchemas() {
    const hotSchemaIds = <String>[
      TransportSchemaIds.payloadFrame,
      TransportSchemaIds.rpcRequest,
      TransportSchemaIds.rpcResponse,
      TransportSchemaIds.rpcError,
      TransportSchemaIds.rpcBatchRequest,
      TransportSchemaIds.rpcBatchResponse,
    ];
    for (final id in hotSchemaIds) {
      final schema = _schemas[id];
      if (schema == null) continue;
      try {
        schema.validate(const <String, dynamic>{});
      } on Object {
        // Warmup is best-effort; failures (expected for required-field schemas)
        // do not affect runtime correctness.
      }
    }
  }

  Future<String> _readSchemaContent(String id) async {
    try {
      return await _assetLoader('$_assetPrefix$id');
    } on Object {
      final filePath = path.join(
        _cwdProvider(),
        'docs',
        'communication',
        'schemas',
        id,
      );
      return _fileLoader(filePath);
    }
  }

  static Future<String> _defaultFileLoader(String filePath) {
    return File(filePath).readAsString();
  }

  static String _defaultCwdProvider() => Directory.current.path;
}
