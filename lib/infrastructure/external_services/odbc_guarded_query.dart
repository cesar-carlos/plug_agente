import 'package:odbc_fast/odbc_fast.dart' as odbc;
import 'package:plug_agente/domain/entities/query_request.dart';
import 'package:plug_agente/domain/entities/query_response.dart';
import 'package:plug_agente/domain/errors/failures.dart';
import 'package:plug_agente/domain/protocol/sql_query_guard.dart';

/// Internal operations on the dedicated, already bound business session.
final class OdbcGuardedQuery {
  const OdbcGuardedQuery(this.service, this.id, this.remaining);
  final odbc.OdbcService service;
  final String id;
  final Duration Function() remaining;

  static const readOnlyProbe = "SELECT pg_catalog.current_setting('transaction_read_only') AS mode";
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

  Future<void> _verifyMode() async {
    remaining();
    final proof = (await service.executeQueryNamed(id, readOnlyProbe, const {})).getOrThrow();
    if (!_complete(proof) ||
        proof.rowCount != 1 ||
        proof.columns.length != 1 ||
        proof.rows.single.length != 1 ||
        proof.rows.single.single != 'on') {
      throw ValidationFailure('PostgreSQL read-only mode was not confirmed.');
    }
    remaining();
  }

  Future<QueryResponse> readOnly(Future<QueryResponse> Function() action) async {
    remaining();
    final transaction = (await service.beginTransaction(
      id,
      accessMode: odbc.TransactionAccessMode.readOnly,
    )).getOrThrow();
    try {
      await _verifyMode();
      final response = await action();
      await _verifyMode();
      return response;
    } finally {
      // Even a timed-out request retains its connection until rollback settles.
      (await service.rollbackTransaction(id, transaction)).getOrThrow();
    }
  }

  Future<QueryResponse> describe(QueryRequest request) async {
    remaining();
    final raw = (await service.executeQueryNamed(id, describeSql, {'statement': request.query})).getOrThrow();
    remaining();
    if (!_complete(raw) || raw.columns.length != 10 || raw.rowCount < 1 || raw.rowCount > 1024) {
      throw ValidationFailure('Invalid query description.');
    }
    final columns = <Map<String, dynamic>>[];
    for (final row in raw.rows) {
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
