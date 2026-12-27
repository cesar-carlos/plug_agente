import 'package:plug_agente/application/rpc/sql_execute_result_mapper.dart';
import 'package:plug_agente/application/rpc/sql_rpc_handler_support.dart';
import 'package:plug_agente/application/rpc/sql_rpc_odbc_budget_runner.dart';
import 'package:plug_agente/application/services/query_normalizer_service.dart';
import 'package:plug_agente/core/constants/rpc_sql_budget_constants.dart';
import 'package:plug_agente/core/logger/app_logger.dart';
import 'package:plug_agente/core/utils/sql_row_truncation.dart';
import 'package:plug_agente/domain/entities/query_request.dart';
import 'package:plug_agente/domain/protocol/protocol.dart';
import 'package:plug_agente/domain/protocol/sql_query_guard.dart';

RpcResponse guardedQueryDenied(RpcRequest request) => RpcResponse.error(
  id: request.id,
  error: RpcError(
    code: -32000,
    message: 'Guarded query unavailable or refused.',
    data: RpcErrorCode.buildErrorData(
      code: -32000,
      technicalMessage: 'Guarded query unavailable or refused.',
      correlationId: request.meta?.requestId ?? request.id?.toString(),
      retryable: false,
      extra: {
        'failure_code': request.method == SqlQueryGuard.describeMethod
            ? 'SQL_DESCRIBE_UNAVAILABLE'
            : 'SQL_READ_ONLY_UNAVAILABLE',
      },
    ),
  ),
);

/// No result cache, automatic streaming promotion, retry or legacy fallback.
class GuardedQueryHandler {
  const GuardedQueryHandler(this.support, this.budget, this.normalizer);
  final SqlRpcMethodHandlerSupport support;
  final SqlRpcOdbcBudgetRunner budget;
  final QueryNormalizerService normalizer;

  Future<RpcResponse> run(
    RpcRequest request,
    QueryRequest query, {
    required String token,
    required String database,
    required DateTime deadline,
    required int timeoutMs,
    required int maxRows,
    required TransportLimits limits,
    required Map<String, dynamic> extensions,
  }) async {
    final describe = query.protection == QueryProtection.describe;
    final authorize = support.guardedAuthorization;
    if (authorize == null) return guardedQueryDenied(request);
    Future<bool> authorized() async {
      for (final sql in [query.query, ...?query.expectedStructure?.authorizationSql()]) {
        final remaining = deadline.difference(DateTime.now());
        if (remaining <= Duration.zero) return false;
        const stage = RpcSqlBudgetConstants.defaultAuthorizationStageBudget;
        final result = await authorize(
          token: token,
          sql: sql,
          requestDatabase: database,
          requestId: query.sourceRpcRequestId,
          method: 'sql.execute.verified',
          expectedAgentId: query.agentId,
        ).timeout(remaining < stage ? remaining : stage);
        if (result.isError()) return false;
      }
      return true;
    }

    try {
      if (!await authorized()) return guardedQueryDenied(request);
      final result = await budget.executeQuery(
        query,
        database: database,
        requestId: query.sourceRpcRequestId,
        deadline: deadline,
        timeoutMs: timeoutMs,
        effectiveMaxRows: describe ? null : maxRows,
        transportLimits: limits,
        negotiatedExtensions: extensions,
      );
      if (result.isError() || !await authorized()) return guardedQueryDenied(request);
      final response = result.getOrThrow();
      if (response.items.isNotEmpty ||
          response.resultSets.isNotEmpty ||
          response.affectedRows != null ||
          response.error != null) {
        return guardedQueryDenied(request);
      }
      if (describe) {
        if (response.data.isNotEmpty ||
            response.wasTruncated ||
            response.pagination != null ||
            !SqlQueryGuard.validColumns(response.columnMetadata)) {
          return guardedQueryDenied(request);
        }
        return RpcResponse.success(
          id: request.id,
          result: <String, dynamic>{'contractVersion': 1, 'column_metadata': response.columnMetadata},
        );
      }
      final normalized = await normalizer.normalizeAsync(response, sqlHandlingMode: query.sqlHandlingMode);
      final rows = truncateSqlResultRows(normalized.data, maxRows);
      return RpcResponse.success(
        id: request.id,
        result: const SqlExecuteResultMapper().buildExecuteResultData(
          normalized,
          startedAt: query.timestamp,
          finishedAt: normalized.timestamp,
          limitedRows: rows,
          wasTruncated: rows.length != normalized.data.length,
          sqlHandlingMode: query.sqlHandlingMode,
          effectiveMaxRows: maxRows,
          verifiedSource: true,
        ),
      );
    } on Object catch (error) {
      AppLogger.warning('Guarded query refused (${error.runtimeType}).');
      return guardedQueryDenied(request);
    }
  }
}
