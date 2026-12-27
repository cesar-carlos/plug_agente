import 'package:plug_agente/application/use_cases/authorize_sql_operation.dart';
import 'package:plug_agente/core/utils/prepared_sql.dart';
import 'package:plug_agente/domain/errors/failures.dart' as domain;
import 'package:plug_agente/domain/protocol/protocol.dart';
import 'package:result_dart/result_dart.dart';

typedef SqlRpcInvalidParams =
    RpcResponse Function(
      RpcRequest request,
      String detail, {
      String? rpcReason,
      Map<String, dynamic> extraFields,
    });

typedef SqlRpcConsumeIdempotentCache =
    Future<RpcResponse?> Function(
      RpcRequest request,
      String? idempotencyKey,
      String idempotencyFingerprint,
    );

typedef SqlRpcStoreIdempotentSuccess =
    Future<void> Function({
      required RpcRequest request,
      required String? idempotencyKey,
      required String idempotencyFingerprint,
      required RpcResponse response,
    });

typedef SqlRpcRunIdempotentExecution =
    Future<RpcResponse> Function({
      required RpcRequest request,
      required String? idempotencyKey,
      required String idempotencyFingerprint,
      required Future<RpcResponse> Function() execute,
      bool idempotentCachePrefetched,
    });

typedef SqlRpcAuthorizeWithBudget =
    Future<Result<void>> Function({
      required String token,
      required String sql,
      required String? requestDatabase,
      required String? requestId,
      required String method,
      required DateTime? deadline,
      PreparedSql? preparedSql,
    });

typedef SqlRpcEffectiveStageTimeout =
    Duration? Function({
      required DateTime? deadline,
      required Duration stageBudget,
    });

class SqlRpcMethodHandlerSupport {
  const SqlRpcMethodHandlerSupport({
    required this.invalidParams,
    required this.methodNotFound,
    required this.executionNotFound,
    required this.consumeIdempotentCacheIfAny,
    required this.storeIdempotentSuccessIfApplicable,
    required this.runIdempotentExecution,
    required this.buildMissingClientTokenFailure,
    required this.authorizeWithBudget,
    required this.effectiveStageTimeout,
    this.guardedAuthorization,
  });

  final SqlRpcInvalidParams invalidParams;
  final RpcResponse Function(RpcRequest request) methodNotFound;
  final RpcResponse Function(RpcRequest request) executionNotFound;
  final SqlRpcConsumeIdempotentCache consumeIdempotentCacheIfAny;
  final SqlRpcStoreIdempotentSuccess storeIdempotentSuccessIfApplicable;
  final SqlRpcRunIdempotentExecution runIdempotentExecution;
  final domain.ConfigurationFailure Function() buildMissingClientTokenFailure;
  final SqlRpcAuthorizeWithBudget authorizeWithBudget;
  final AuthorizeSqlOperation? guardedAuthorization;
  final SqlRpcEffectiveStageTimeout effectiveStageTimeout;
}
