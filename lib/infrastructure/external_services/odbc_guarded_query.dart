import 'package:odbc_fast/odbc_fast.dart' as odbc;
import 'package:plug_agente/domain/entities/query_request.dart';
import 'package:plug_agente/domain/entities/query_response.dart';
import 'package:plug_agente/domain/errors/failures.dart';
import 'package:plug_agente/domain/protocol/sql_query_guard.dart';

// Prepared SQL types are signed ODBC codes, not result-encoding discriminants.
extension on odbc.PreparedColumnMetadata {
  Map<String, dynamic> toWire() {
    final code = sqlType;
    if (code != null && (code < -32768 || code > 32767)) {
      throw ValidationFailure('Invalid ODBC SQL type.');
    }
    return {
      'name': name,
      'ordinal': ordinal,
      if (code != null && code != 0) ...{'odbc_type': code, 'type_system': 'odbc'},
      'native_type': ?nativeType,
      'nullable': ?nullable,
      'size': ?size,
      'precision': ?precision,
      'scale': ?scale,
    };
  }
}

typedef DescribePrepared = Future<List<odbc.PreparedColumnMetadata>> Function(String connection, String sql);
typedef PreparedDescription = ({Future<bool> Function(String connection) supports, DescribePrepared describe});

/// Internal operations on the dedicated, already bound business session.
final class OdbcGuardedQuery {
  const OdbcGuardedQuery(this.service, this.id, this.remaining);
  final odbc.OdbcService service;
  final String id;
  final Duration Function() remaining;

  static const _sessionReadOnly = "SELECT pg_catalog.set_config('default_transaction_read_only', 'on', false) AS mode";
  static const readOnlyProbe = "SELECT pg_catalog.current_setting('transaction_read_only') AS mode";
  static const anywhereSql = '''
SELECT q.column_number, q.name, q.domain_name_with_size, q.domain_name,
       CAST(q.nulls_allowed AS INTEGER), q.declared_width, q.scale,
       CAST(q.is_added_key_column AS INTEGER), COUNT(*) OVER ()
FROM dbo.sa_describe_query(CAST(:statement AS LONG VARCHAR), 0) AS q
ORDER BY q.column_number''';
  static const describeSql = '''
SELECT column_ordinal, name, system_type_name, CAST(is_nullable AS int),
       CAST(max_length AS int), CAST([precision] AS int), CAST(scale AS int),
       error_number, CAST(is_hidden AS int), COUNT(*) OVER ()
FROM sys.dm_exec_describe_first_result_set(CAST(:statement AS nvarchar(max)), NULL, 0)
ORDER BY column_ordinal''';

  static bool _complete(odbc.QueryResult result) =>
      result.additionalResults.isEmpty &&
      result.refCursorResults.isEmpty &&
      result.outputParamValues.isEmpty &&
      result.rows.length == result.rowCount;

  Future<void> _verifyMode([String sql = readOnlyProbe]) async {
    remaining();
    final proof = (await service.executeQueryNamed(id, sql, const {})).getOrThrow();
    if (!_complete(proof) ||
        proof.rowCount != 1 ||
        proof.columns.length != 1 ||
        proof.rows.single.length != 1 ||
        proof.rows.single.single != 'on') {
      throw ValidationFailure('PostgreSQL read-only mode was not confirmed.');
    }
    remaining();
  }

  Future<QueryResponse> readOnly(Future<QueryResponse> Function() action, {Future<void> Function()? prove}) async {
    // psqlODBC can wrap SET TRANSACTION in a savepoint. Set the default
    // on this dedicated connection and still verify the actual transaction twice.
    if (prove == null) await _verifyMode(_sessionReadOnly);
    final verify = prove ?? _verifyMode;
    remaining();
    final transaction = (await service.beginTransaction(
      id,
      accessMode: odbc.TransactionAccessMode.readOnly,
    )).getOrThrow();
    try {
      await verify();
      final response = await action();
      await verify();
      return response;
    } finally {
      // Even a timed-out request retains its connection until rollback settles.
      (await service.rollbackTransaction(id, transaction)).getOrThrow();
    }
  }

  Map<String, dynamic> _anywhereColumn(List<dynamic> row, int count) {
    if (row.length != 9 ||
        row[7] != 0 ||
        row[8] != count ||
        row[2] is! String ||
        row[3] is! String ||
        row[4] != 0 && row[4] != 1 ||
        row[5] is! int ||
        row[6] is! int) {
      throw ValidationFailure('Incomplete SQL Anywhere description.');
    }
    final type = (row[3] as String).toLowerCase();
    final width = row[5] as int;
    final scale = row[6] as int;
    final numeric = const {'numeric', 'decimal'}.contains(type);
    if (type.trim().isEmpty || width < 0 || scale < 0 || numeric && (width == 0 || scale > width)) {
      throw ValidationFailure('Invalid SQL Anywhere column dimensions.');
    }
    return {
      'ordinal': row[0],
      'name': row[1],
      'native_type': row[2],
      'nullable': row[4] == 1,
      if (numeric) ...{'precision': width, 'scale': scale},
      if (const {'char', 'varchar', 'nchar', 'nvarchar', 'binary', 'varbinary'}.contains(type)) 'size': width,
    };
  }

  static const postgresTimeout =
      "SELECT CASE WHEN pg_catalog.set_config('statement_timeout', :budget, true) IS NOT NULL THEN 1 ELSE 0 END";

  Future<QueryResponse> postgresColumns(
    QueryRequest request,
    DescribePrepared prepare,
    String statement,
  ) async {
    final budget = remaining().inMilliseconds;
    if (budget <= 0) throw ValidationFailure('Description budget exhausted.');
    final timeout = (await service.executeQueryNamed(id, postgresTimeout, {'budget': budget.toString()})).getOrThrow();
    if (!_complete(timeout) ||
        timeout.rowCount != 1 ||
        timeout.columns.length != 1 ||
        timeout.rows.single.length != 1 ||
        timeout.rows.single.single != 1) {
      throw ValidationFailure('Could not confirm PostgreSQL description timeout.');
    }
    remaining();
    final columns = await prepare(id, statement);
    remaining();
    if (columns.length > SqlQueryGuard.maxColumns) throw ValidationFailure('Too many result columns.');
    return _response(request, [for (final column in columns) column.toWire()]);
  }

  Future<QueryResponse> describe(QueryRequest request, String dialect, String description) async {
    final statement = switch (dialect) {
      'mssql' => describeSql,
      'sybase' => anywhereSql,
      _ => throw ValidationFailure('Unsupported description engine.'),
    };
    remaining();
    final raw = (await service.executeQueryNamed(id, statement, {'statement': description})).getOrThrow();
    remaining();
    if (!_complete(raw) ||
        raw.columns.length != (dialect == 'sybase' ? 9 : 10) ||
        raw.rowCount < 1 ||
        raw.rowCount > SqlQueryGuard.maxColumns) {
      throw ValidationFailure('Invalid query description.');
    }
    final columns = <Map<String, dynamic>>[];
    for (final row in raw.rows) {
      if (dialect == 'sybase') {
        columns.add(_anywhereColumn(row, raw.rowCount));
        continue;
      }
      if (row.length != 10 ||
          row[7] != null ||
          row[8] != 0 ||
          row[9] != raw.rowCount ||
          row[3] != 0 && row[3] != 1 ||
          row[4] is! int ||
          (row[4] as int) < -1) {
        throw ValidationFailure('Incomplete query description.');
      }
      columns.add({
        'ordinal': row[0], 'name': row[1],
        if (row[2] != null) 'native_type': row[2],
        // SQL Server also reports 1 when nullability cannot be determined.
        if (row[3] == 0) 'nullable': false,
        if (row[4] != -1) 'size': row[4],
        if (row[5] != null) 'precision': row[5],
        if (row[6] != null) 'scale': row[6],
      });
    }
    return _response(request, columns);
  }

  QueryResponse _response(QueryRequest request, List<Map<String, dynamic>> columns) {
    if (!SqlQueryGuard.validColumns(columns)) throw ValidationFailure('Invalid result metadata.');
    return QueryResponse(
      id: request.id,
      requestId: request.id,
      agentId: request.agentId,
      timestamp: DateTime.now(),
      data: const [],
      columnMetadata: columns,
    );
  }
}
