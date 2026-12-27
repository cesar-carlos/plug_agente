import 'package:plug_agente/core/config/feature_flags.dart';
import 'package:plug_agente/domain/entities/config.dart';
import 'package:plug_agente/domain/errors/failures.dart' as domain;
import 'package:plug_agente/domain/protocol/protocol.dart';
import 'package:plug_agente/domain/protocol/sql_query_guard.dart';
import 'package:plug_agente/domain/repositories/guarded_reader_store.dart';
import 'package:plug_agente/domain/repositories/i_query_config_source.dart';
import 'package:plug_agente/domain/repositories/i_rpc_request_dispatcher.dart';
import 'package:plug_agente/domain/repositories/i_transport_client.dart';
import 'package:plug_agente/domain/validation/guarded_select.dart';
import 'package:plug_agente/domain/value_objects/database_driver.dart';
import 'package:result_dart/result_dart.dart';
import 'package:uuid/uuid.dart';

enum GuardedFeature {
  describe(SqlQueryGuard.describe),
  readOnly(SqlQueryGuard.readOnly);

  const GuardedFeature(this.extension);
  final String extension;

  bool supports(Config? config) =>
      config != null &&
      FeatureFlags.supportsGuard(DatabaseDriver.fromString(config.driverName), describe: this == describe);
}

typedef GuardedProbe = ({List<String> columns, int rows});

/// Runs a fixed probe through the real authorization and query handlers. No
/// network round trip or synthetic negotiation, no business rows in the UI.
class GuardedQueryDiagnostics {
  GuardedQueryDiagnostics(this._flags, this._source, this._transport, this._dispatcher, {GuardedReaderStore? readers})
    : _readers = readers;
  final GuardedReaderStore? _readers;

  final FeatureFlags _flags;
  final IQueryConfigSource _source;
  final ITransportClient _transport;
  final IRpcRequestDispatcher _dispatcher;
  static final _resource = RegExp(r'^[A-Za-z_][A-Za-z_0-9]{0,127}\.[A-Za-z_][A-Za-z_0-9]{0,127}$');

  bool enabled(GuardedFeature feature, Config? selected) =>
      selected != null &&
      _flags.guardedFor(DatabaseDriver.fromString(selected.driverName), describe: feature == GuardedFeature.describe);

  Future<Result<Unit>> changeReader(Config selected, {String? username, String? password}) async {
    final readers = _readers;
    if (readers == null || !GuardedReaderStore.requiredFor(selected)) return _denied('GUARD_READER');
    try {
      final active = (await _source.resolveActiveConfig()).getOrNull();
      if (active == null || !sameTarget(selected, active)) return _denied('GUARD_CONFIG');
      if (username == null && password == null) return await readers.remove(active);
      if (!enabled(GuardedFeature.readOnly, active)) return _denied('GUARD_READER');
      return await readers.save(active, username ?? '', password ?? '');
    } on Object catch (error) {
      return _denied('GUARD_READER', error.runtimeType);
    }
  }

  Future<Result<Unit>> save(GuardedFeature feature, Config? selected, bool value) async {
    if (selected == null || !feature.supports(selected)) return _denied('GUARD_DRIVER');
    return _flags.saveGuardedQuery(
      describe: feature == GuardedFeature.describe,
      enabled: value,
      driver: DatabaseDriver.fromString(selected.driverName),
    );
  }

  ProtocolConfig? _session(GuardedFeature feature, Config selected) {
    final transport = _transport;
    if (!transport.isConnected ||
        transport.agentId != selected.agentId ||
        selected.agentId.isEmpty ||
        transport is! GuardedQuerySession) {
      return null;
    }
    final protocol = (transport as GuardedQuerySession).guardedQueryProtocol;
    if (protocol == null ||
        !protocol.isJsonRpcV2 ||
        !SqlQueryGuard.v1(protocol.negotiatedExtensions[feature.extension])) {
      return null;
    }
    return protocol;
  }

  static bool sameTarget(Config? selected, Config? active) {
    if (selected == null || active == null) return selected == null && active == null;
    return selected.sameProfileTarget(active) &&
        selected.driverName == active.driverName &&
        selected.odbcDriverName == active.odbcDriverName &&
        selected.host == active.host &&
        selected.port == active.port &&
        selected.username == active.username &&
        (selected.password ?? '') == (active.password ?? '') &&
        selected.databaseName == active.databaseName;
  }

  Future<bool> _matchesActive(Config selected) async =>
      selected.databaseName.trim().isNotEmpty &&
      sameTarget(selected, (await _source.resolveActiveConfig()).getOrNull());

  Future<Result<GuardedProbe>> run(
    GuardedFeature feature,
    Config selected, {
    required String table,
    required String token,
  }) async {
    if (!feature.supports(selected) || !enabled(feature, selected)) return _denied('GUARD_DRIVER');
    final describe = feature == GuardedFeature.describe;
    if (!_resource.hasMatch(table) || token.trim().isEmpty) return _denied('GUARD_INPUT');
    final separate = GuardedReaderStore.requiredFor(selected);
    final sql = describe
        ? 'SELECT * FROM $table'
        : separate
        ? 'SELECT TOP 1 1 AS plug_probe FROM $table'
        : 'SELECT 1 AS plug_probe FROM $table LIMIT 1';
    if (!GuardedSelect.accepts(sql)) return _denied('GUARD_INPUT');
    try {
      if (!await _matchesActive(selected)) return _denied('GUARD_CONFIG');
      if (!describe && separate) {
        final active = (await _source.resolveActiveConfig()).getOrNull();
        if (active == null || !sameTarget(selected, active) || (await _readers?.resolve(active))?.isSuccess() != true) {
          return _denied('GUARD_READER');
        }
      }
      final session = _session(feature, selected);
      if (session == null) return _denied('GUARD_SESSION');
      final request = RpcRequest(
        jsonrpc: '2.0',
        id: const Uuid().v4(),
        method: describe ? SqlQueryGuard.describeMethod : 'sql.execute',
        params: <String, dynamic>{
          'client_token': token,
          'database': selected.databaseName,
          'sql': sql,
          if (describe) 'contractVersion': 1 else 'options': <String, dynamic>{'read_only': true, 'max_rows': 1},
        },
      );
      final response = await _dispatcher.dispatch(
        request,
        selected.agentId,
        clientToken: token,
        negotiatedExtensions: session.negotiatedExtensions,
        limits: session.effectiveLimits,
      );
      if (!await _matchesActive(selected)) return _denied('GUARD_CONFIG');
      if (!enabled(feature, selected) || !identical(session, _session(feature, selected))) {
        return _denied('GUARD_SESSION');
      }
      final result = response.result;
      if (response.id != request.id || response.error != null || result is! Map) return _denied('GUARD_RESULT');
      if (describe) {
        final columns = result['column_metadata'];
        if (result.length != 2 ||
            !SqlQueryGuard.v1(result['contractVersion']) ||
            columns is! List ||
            !SqlQueryGuard.validColumns(columns)) {
          return _denied('GUARD_RESULT');
        }
        return Success((
          columns: [
            for (final col in columns.cast<Map<Object?, Object?>>())
              [
                col['name'],
                col['native_type'] ?? (col['odbc_type'] != null ? 'ODBC ${col['odbc_type']}' : null),
              ].whereType<String>().join(' · '),
          ],
          rows: 0,
        ));
      }
      final rows = result['rows'];
      if (rows is! List ||
          rows.length > 1 ||
          result['row_count'] is! int ||
          result['row_count'] != rows.length ||
          result['truncated'] != false ||
          result['affected_rows'] != null ||
          rows.any((row) => row is! Map || row.length != 1 || row.values.single != 1)) {
        return _denied('GUARD_RESULT');
      }
      return Success((columns: const <String>[], rows: rows.length));
    } on Object catch (error) {
      return _denied('GUARD_RESULT', error.runtimeType);
    }
  }

  Result<T> _denied<T extends Object>(String code, [Type? cause]) => Failure(
    domain.ValidationFailure.withContext(
      code: code,
      message: 'Protected SQL diagnostic refused.',
      context: {if (cause != null) 'type': cause.toString()},
    ),
  );
}
