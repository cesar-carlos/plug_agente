import 'package:plug_agente/domain/entities/config.dart';
import 'package:plug_agente/domain/entities/query_request.dart';
import 'package:plug_agente/domain/entities/query_response.dart';
import 'package:plug_agente/domain/errors/failures.dart' hide Failure;
import 'package:plug_agente/domain/validation/guarded_select.dart';
import 'package:plug_agente/domain/validation/restricted_read.dart';
import 'package:plug_agente/domain/validation/sql_validator.dart';
import 'package:plug_agente/infrastructure/config/database_config.dart';
import 'package:plug_agente/infrastructure/config/database_type.dart';
import 'package:plug_agente/infrastructure/errors/odbc_failure_mapper.dart';
import 'package:plug_agente/infrastructure/external_services/odbc_gateway_query_preparation.dart';
import 'package:plug_agente/infrastructure/external_services/odbc_guarded_query.dart';
import 'package:plug_agente/infrastructure/external_services/odbc_query_response_factory.dart';
import 'package:plug_agente/infrastructure/external_services/odbc_restricted_reader.dart';
import 'package:plug_agente/infrastructure/external_services/odbc_source_discovery.dart';
import 'package:plug_agente/infrastructure/external_services/odbc_source_schema.dart';
import 'package:result_dart/result_dart.dart';

/// Read-only, bounded materialization. No pool, cached rows, DB stream or retry.
class OdbcVerifiedQuery {
  const OdbcVerifiedQuery(this.sessions, {this.preparedDescription, this.requiredDialect, this.restrictedUser});
  final PreparedDescription? preparedDescription;
  final OdbcSourceDiscovery sessions;
  final String? requiredDialect;
  final String? restrictedUser;
  Future<Result<QueryResponse>> execute(QueryRequest request, Config config, String database, Duration timeout) async {
    final expected = request.expectedSource;
    final protection = request.protection;
    final describe = protection == QueryProtection.describe;
    if ((expected == null && (protection == null || request.expectedStructure != null)) ||
        protection != null &&
            (config.agentId.isEmpty || config.agentId != request.agentId || !GuardedSelect.accepts(request.query)) ||
        describe && request.pagination != null) {
      return Failure(ValidationFailure('Unsupported guarded query.'));
    }
    String? description;
    if (describe) {
      try {
        description = RestrictedRead.descriptionSql(request.query, request.parameters);
      } on ValidationFailure catch (error) {
        return Failure(error);
      }
    }
    if (request.expectMultipleResults || !SqlValidator.isReadOnlyQuery(request.query)) {
      return Failure(ValidationFailure('Verified query requires a single read-only result.'));
    }
    return sessions.withConnection(
      config,
      database,
      (id, remaining) async {
        final started = DateTime.now();
        final proof = await OdbcSourceDiscovery.inspectConnection(sessions.service, id, config, database);
        expected?.verify(proof);
        final metadata = preparedDescription;
        if (requiredDialect != null && requiredDialect != proof.dialect ||
            describe &&
                !const {'mssql', 'sybase'}.contains(proof.dialect) &&
                (proof.dialect != 'postgres' || metadata == null || !await metadata.supports(id))) {
          throw ValidationFailure('Guard unavailable on this engine.');
        }
        RestrictedRead? plan;
        if (protection == QueryProtection.readOnly && proof.dialect != 'postgres') {
          if (restrictedUser == null ||
              restrictedUser != config.username ||
              restrictedUser!.isEmpty ||
              requiredDialect != proof.dialect ||
              (request.pagination != null && !request.guardedPagination) ||
              request.preserveSql) {
            throw ValidationFailure('Restricted reader required.');
          }
          plan = RestrictedRead.parse(request.query, proof.dialect, request.parameters, pagination: request.pagination);
        }
        final guard = OdbcGuardedQuery(sessions.service, id, remaining);
        Future<QueryResponse> run() async {
          remaining();
          if (request.expectedStructure case final structure?) {
            await OdbcSourceSchema(sessions).verifyColumns(id, structure, proof.dialect, remaining);
            remaining();
          }
          Future<void> confirmSource() async {
            remaining();
            final current = await OdbcSourceDiscovery.inspectConnection(sessions.service, id, config, database);
            expected?.verify(current);
            if (current.identityHash != proof.identityHash || current.dialect != proof.dialect) {
              throw ValidationFailure('Physical source changed.');
            }
            remaining();
            if (request.expectedStructure case final structure?) {
              await OdbcSourceSchema(sessions).verifyColumns(id, structure, proof.dialect, remaining);
              remaining();
            }
          }

          if (describe) {
            final response = proof.dialect == 'postgres'
                ? await guard.postgresColumns(request, metadata!.describe, description!)
                : await guard.describe(request, proof.dialect, description!);
            await confirmSource();
            return response;
          }
          // Firebird pagination is compiled by MCP; never route it through T-SQL.
          if (proof.dialect == 'firebird' && request.pagination != null) {
            throw ValidationFailure('Firebird verified queries require explicit trained pagination SQL.');
          }
          final db = DatabaseConfig(
            driverName: '',
            username: '',
            password: '',
            database: database,
            server: '',
            port: 0,
            databaseType: switch (proof.dialect) {
              'postgres' => DatabaseType.postgresql,
              'sybase' => DatabaseType.sybaseAnywhere,
              _ => DatabaseType.sqlServer,
            },
          );
          final invalid = OdbcGatewayQueryPreparation.validatePaginationForDatabase(request, db.databaseType);
          if (invalid != null) throw invalid;
          final prepared = plan == null ? OdbcGatewayQueryPreparation.prepareQueryExecution(request, db) : null;
          remaining();
          final executed = await sessions.service.executeQueryNamed(
            id,
            plan?.sql ?? prepared!.sql,
            plan?.bindings ?? prepared?.parameters ?? const {},
          );
          if (executed.isError()) {
            throw OdbcFailureMapper.mapQueryError(executed.exceptionOrNull()!, operation: 'query');
          }
          final result = executed.getOrThrow();
          if (result.additionalResults.isNotEmpty ||
              result.refCursorResults.isNotEmpty ||
              result.rows.length != result.rowCount) {
            throw ValidationFailure('Incomplete or multiple verified query results are refused.');
          }
          await confirmSource();
          try {
            return OdbcQueryResponseFactory.fromSingleResult(request, result, startedAt: started);
          } on Object catch (error) {
            // SQL and final guards already ran; a response failure is not SQL syntax.
            throw DatabaseFailure.withContext(
              code: 'QUERY_RESPONSE_UNAVAILABLE',
              message: 'The verified query response could not be materialized.',
              cause: error,
              context: const {'retryable': false},
            );
          }
        }

        if (plan != null) {
          final reader = OdbcRestrictedReader(sessions.service, id, remaining);
          (String, String)? initial;
          return guard.readOnly(
            run,
            prove: () async {
              final proofNow = await reader.prove(proof.dialect, config.username, plan!);
              if (initial != null && proofNow != initial) throw ValidationFailure('Reader or table changed.');
              initial = proofNow;
            },
          );
        }
        return protection == QueryProtection.readOnly || describe && proof.dialect == 'postgres'
            ? guard.readOnly(run)
            : run();
      },
      timeout: timeout,
      maxResultBufferBytes: 16 * 1024 * 1024,
    );
  }
}
