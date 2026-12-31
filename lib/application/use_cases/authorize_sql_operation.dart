import 'package:plug_agente/application/services/client_token_validation_service.dart';
import 'package:plug_agente/application/services/sql_operation_classifier.dart';
import 'package:plug_agente/core/constants/authorization_context_constants.dart';
import 'package:plug_agente/core/utils/client_token_credential.dart';
import 'package:plug_agente/core/utils/prepared_sql.dart';
import 'package:plug_agente/domain/entities/client_token_policy.dart';
import 'package:plug_agente/domain/errors/failures.dart' as domain;
import 'package:plug_agente/domain/repositories/i_authorization_cache_metrics.dart';
import 'package:plug_agente/domain/repositories/i_authorization_decision_cache.dart';
import 'package:plug_agente/domain/services/client_token_lifetime_validator.dart';
import 'package:plug_agente/domain/value_objects/client_permission_set.dart';
import 'package:plug_agente/domain/value_objects/database_resource.dart';
import 'package:result_dart/result_dart.dart';

const int _kMaxResourceNamesInTechnicalMessage = 20;

class AuthorizeSqlOperation {
  AuthorizeSqlOperation(
    this._classifier,
    this._tokenValidationService, {
    IAuthorizationDecisionCache? decisionCache,
    IAuthorizationCacheMetrics? cacheMetrics,
    Duration decisionTtl = const Duration(seconds: 30),
    DateTime Function()? now,
  }) : _now = now ?? DateTime.now,
       _decisionCache = decisionCache,
       _cacheMetrics = cacheMetrics,
       _decisionTtl = decisionTtl;

  final SqlOperationClassifier _classifier;
  final ClientTokenValidationService _tokenValidationService;
  final IAuthorizationDecisionCache? _decisionCache;
  final IAuthorizationCacheMetrics? _cacheMetrics;
  final Duration _decisionTtl;
  final DateTime Function() _now;

  Future<Result<void>> call({
    required String token,
    required String sql,
    String? requestDatabase,
    String? requestId,
    String? method,
    PreparedSql? preparedSql,
    String? expectedAgentId,
  }) async {
    // Multi-result requests authorize split fragments without a prepared
    // statement. Only the complete individual sql.execute may opt in.
    final classificationResult = preparedSql == null || preparedSql.raw != sql
        ? _classifier.classify(sql)
        : _classifier.classifyPrepared(
            preparedSql,
            allowCalculatedSelect: method == 'sql.execute' && expectedAgentId == null,
          );
    return classificationResult.fold(
      (classification) async {
        final tokenHash = hashClientCredentialToken(token);
        final normalizedRequestDatabase = _normalizeDatabaseName(
          requestDatabase,
        );
        final resources = classification.resources;
        final decisionKeys = resources
            .map(
              (resource) => _decisionCacheKey(
                tokenHash: tokenHash,
                operation: resource.operation.name,
                resource: resource.normalizedName,
                requestDatabase: normalizedRequestDatabase,
              ),
            )
            .toList(growable: false);

        final exactResource = expectedAgentId != null || method == 'sql.operation.execute';
        if (expectedAgentId != null &&
            (expectedAgentId.isEmpty || resources.isEmpty || method != 'sql.execute.verified')) {
          return Failure(
            domain.ValidationFailure('Guarded reads require an identified agent and authorized resources.'),
          );
        }
        final cache = method == 'sql.execute.verified' || exactResource || classification.isCalculatedSelect
            ? null
            : _decisionCache;
        final cacheRevision = cache?.revision;
        final missIndices = <int>[];
        final deniedAccesses = <ClassifiedSqlResource>{};
        final reasonByDeniedName = <String, String>{};
        String? clientIdFromCache;

        for (var i = 0; i < resources.length; i++) {
          final access = resources[i];
          final name = access.normalizedName;
          if (cache == null) {
            missIndices.add(i);
            continue;
          }
          final entry = cache.get(decisionKeys[i]);
          _cacheMetrics?.recordDecisionCacheLookup(hit: entry != null);
          if (entry == null) {
            missIndices.add(i);
            continue;
          }
          if (entry.allowed) {
            continue;
          }
          deniedAccesses.add(access);
          if (clientIdFromCache == null && entry.clientId != null && entry.clientId!.isNotEmpty) {
            clientIdFromCache = entry.clientId;
          }
          _recordReasonForName(
            reasonByDeniedName: reasonByDeniedName,
            name: name,
            reason: entry.reason ?? AuthorizationContextConstants.missingPermissionReason,
          );
        }

        if (missIndices.isEmpty && !classification.isCalculatedSelect) {
          if (deniedAccesses.isEmpty) {
            return const Success(unit);
          }
          return Failure(
            _buildAuthorizationFailure(
              classification: classification,
              policy: null,
              deniedAccesses: deniedAccesses,
              reasonByDeniedName: reasonByDeniedName,
              clientIdFromCache: clientIdFromCache,
            ),
          );
        }

        final policyResult = expectedAgentId == null
            ? await _tokenValidationService.validate(token)
            : await _tokenValidationService.validateLive(token);
        if (cache != null && cache.revision != cacheRevision) {
          return call(
            token: token,
            sql: sql,
            requestDatabase: requestDatabase,
            requestId: requestId,
            method: method,
            preparedSql: preparedSql,
          );
        }
        return policyResult.fold(
          (policy) {
            if (method == 'sql.execute.verified' &&
                (policy.isRevoked ||
                    policy.payloadDatabaseConstraint == null ||
                    (expectedAgentId != null && policy.agentId != expectedAgentId))) {
              return Failure(
                domain.DatabaseFailure.withContext(
                  code: 'AUTHORIZATION_DENIED',
                  message: 'Verified source requires active policy with a mandatory database.',
                ),
              );
            }
            final lifetime = ClientTokenLifetimeValidator.validate(policy, now: _now());
            if (lifetime.isError()) return Failure(lifetime.exceptionOrNull()!);
            final databaseConstraintFailure = _validateDatabaseConstraint(
              policy: policy,
              requestDatabase: normalizedRequestDatabase,
              classification: classification,
            );
            if (databaseConstraintFailure != null) {
              final reason = databaseConstraintFailure.context['reason'] as String?;
              for (final i in missIndices) {
                _cacheDecision(
                  key: decisionKeys[i],
                  allowed: false,
                  clientId: policy.clientId,
                  credentialExpiresAt: policy.credentialExpiresAt,
                  reason: reason,
                  requestId: requestId,
                  method: method,
                );
              }
              return Failure(databaseConstraintFailure);
            }

            if (classification.isCalculatedSelect) {
              return _authorizeCalculation(policy);
            }
            if (_canShortCircuitGlobalAllow(policy, classification)) {
              for (final i in missIndices) {
                _cacheDecision(
                  key: decisionKeys[i],
                  allowed: true,
                  clientId: policy.clientId,
                  credentialExpiresAt: policy.credentialExpiresAt,
                  requestId: requestId,
                  method: method,
                );
              }
              if (deniedAccesses.isEmpty) {
                return const Success(unit);
              }
              return Failure(
                _buildAuthorizationFailure(
                  classification: classification,
                  policy: policy,
                  deniedAccesses: deniedAccesses,
                  reasonByDeniedName: reasonByDeniedName,
                  clientIdFromCache: clientIdFromCache,
                ),
              );
            }

            for (final i in missIndices) {
              final access = resources[i];
              final allowed = policy.isAllowed(
                operation: access.operation,
                resource: access.resource,
                exactResource: exactResource,
              );
              if (allowed) {
                _cacheDecision(
                  key: decisionKeys[i],
                  allowed: true,
                  clientId: policy.clientId,
                  credentialExpiresAt: policy.credentialExpiresAt,
                  requestId: requestId,
                  method: method,
                );
              } else {
                final name = access.normalizedName;
                final reason = policy.isRevoked
                    ? AuthorizationContextConstants.tokenRevokedReason
                    : AuthorizationContextConstants.missingPermissionReason;
                _cacheDecision(
                  key: decisionKeys[i],
                  allowed: false,
                  clientId: policy.clientId,
                  credentialExpiresAt: policy.credentialExpiresAt,
                  reason: reason,
                  requestId: requestId,
                  method: method,
                );
                deniedAccesses.add(access);
                _recordReasonForName(
                  reasonByDeniedName: reasonByDeniedName,
                  name: name,
                  reason: reason,
                );
              }
            }
            if (deniedAccesses.isEmpty) {
              return const Success(unit);
            }
            return Failure(
              _buildAuthorizationFailure(
                classification: classification,
                policy: policy,
                deniedAccesses: deniedAccesses,
                reasonByDeniedName: reasonByDeniedName,
                clientIdFromCache: clientIdFromCache,
              ),
            );
          },
          (failure) {
            final error = failure is domain.Failure
                ? failure
                : domain.ConfigurationFailure.withContext(
                    message: failure.toString(),
                    context: const {
                      'authorization': true,
                      'reason': AuthorizationContextConstants.unexpectedFailureTypeReason,
                    },
                  );
            if (_canCacheTokenResolverFailure(error)) {
              for (final i in missIndices) {
                _cacheDecision(
                  key: decisionKeys[i],
                  allowed: false,
                  clientId: error.context['client_id'] as String?,
                  reason: error.context['reason'] as String?,
                  requestId: requestId,
                  method: method,
                );
              }
            }
            return Failure(error);
          },
        );
      },
      (failure) async {
        return Failure(_buildUnsupportedSqlFailure(failure));
      },
    );
  }

  Result<void> _authorizeCalculation(ClientTokenPolicy policy) {
    if (!policy.isRevoked && policy.allTables && policy.allViews && policy.globalPermissions.canRead) {
      return const Success(unit);
    }
    return Failure(
      domain.ConfigurationFailure.withContext(
        message: 'Authorization denied for calculated SELECT',
        context: {
          'authorization': true,
          'reason': policy.isRevoked
              ? AuthorizationContextConstants.tokenRevokedReason
              : AuthorizationContextConstants.missingPermissionReason,
          'client_id': policy.clientId,
          'operation': SqlOperation.read.name,
          'user_message': policy.isRevoked
              ? 'Token revogado. Gere um novo token para continuar.'
              : 'Consultas calculadas sem tabelas exigem permissão de leitura global de tabelas e views.',
        },
      ),
    );
  }

  bool _canShortCircuitGlobalAllow(
    ClientTokenPolicy policy,
    SqlOperationClassification classification,
  ) {
    if (policy.isRevoked || !policy.usesGlobalScope) {
      return false;
    }
    for (final access in classification.resources) {
      if (!policy.globalPermissions.allows(access.operation)) {
        return false;
      }
      final supported = switch (access.resourceType) {
        DatabaseResourceType.table => policy.allTables,
        DatabaseResourceType.view => policy.allViews,
        DatabaseResourceType.unknown => policy.allTables || policy.allViews,
      };
      if (!supported) {
        return false;
      }
    }
    return true;
  }

  void _recordReasonForName({
    required Map<String, String> reasonByDeniedName,
    required String name,
    required String reason,
  }) {
    final existing = reasonByDeniedName[name];
    if (existing == AuthorizationContextConstants.tokenRevokedReason ||
        reason == AuthorizationContextConstants.tokenRevokedReason) {
      reasonByDeniedName[name] = AuthorizationContextConstants.tokenRevokedReason;
      return;
    }
    if (existing == null) {
      reasonByDeniedName[name] = reason;
    }
  }

  domain.ConfigurationFailure _buildAuthorizationFailure({
    required SqlOperationClassification classification,
    required ClientTokenPolicy? policy,
    required Set<ClassifiedSqlResource> deniedAccesses,
    required Map<String, String> reasonByDeniedName,
    String? clientIdFromCache,
  }) {
    final sortedAccesses = deniedAccesses.toList()
      ..sort((left, right) {
        final byName = left.normalizedName.compareTo(right.normalizedName);
        if (byName != 0) {
          return byName;
        }
        return left.operation.name.compareTo(right.operation.name);
      });
    final sortedNames = sortedAccesses.map((access) => access.normalizedName).toSet().toList()..sort();
    final topReason = _resolveTopLevelReason(
      reasonByDeniedName: reasonByDeniedName,
      policy: policy,
    );
    final clientId = _resolveClientId(
      policy: policy,
      clientIdFromCache: clientIdFromCache,
    );
    final primary = sortedAccesses.first;
    final opName = primary.operation.name;
    final resourceList = _formatNameListForMessage(sortedNames);
    final userMessage = switch (topReason) {
      AuthorizationContextConstants.tokenRevokedReason =>
        'Token revogado. Gere um novo token para continuar. Recursos na consulta: $resourceList.',
      AuthorizationContextConstants.databaseRequiredReason =>
        'Este token exige que a request informe o database configurado no payload antes de ${_operationLabel(classification.operation)}: $resourceList.',
      AuthorizationContextConstants.databaseMismatchReason =>
        'O database enviado na request nao corresponde ao database configurado no token para ${_operationLabel(classification.operation)}: $resourceList.',
      _ => _userMessageForMissingPermission(sortedAccesses),
    };

    return domain.ConfigurationFailure.withContext(
      message: _formatTechnicalMessage(sortedAccesses),
      context: {
        'authorization': true,
        'reason': topReason,
        'client_id': ?clientId,
        'operation': opName,
        'resource': primary.normalizedName,
        'denied_resources': sortedNames,
        'user_message': userMessage,
      },
    );
  }

  String _userMessageForMissingPermission(List<ClassifiedSqlResource> deniedAccesses) {
    final namesByOperation = <SqlOperation, List<String>>{};
    for (final access in deniedAccesses) {
      namesByOperation.putIfAbsent(access.operation, () => <String>[]).add(access.normalizedName);
    }
    final parts = <String>[];
    for (final operation in SqlOperation.values) {
      final names = namesByOperation[operation];
      if (names == null || names.isEmpty) {
        continue;
      }
      final unique = names.toSet().toList()..sort();
      parts.add('Acesso negado para ${_operationLabel(operation)} nos recursos: ${unique.join(', ')}.');
    }
    return parts.join(' ');
  }

  String _resolveTopLevelReason({
    required Map<String, String> reasonByDeniedName,
    required ClientTokenPolicy? policy,
  }) {
    if (policy != null && policy.isRevoked) {
      return AuthorizationContextConstants.tokenRevokedReason;
    }
    for (final reason in reasonByDeniedName.values) {
      if (reason == AuthorizationContextConstants.tokenRevokedReason) {
        return AuthorizationContextConstants.tokenRevokedReason;
      }
      if (reason == AuthorizationContextConstants.databaseRequiredReason ||
          reason == AuthorizationContextConstants.databaseMismatchReason) {
        return reason;
      }
    }
    return AuthorizationContextConstants.missingPermissionReason;
  }

  String? _resolveClientId({
    required ClientTokenPolicy? policy,
    String? clientIdFromCache,
  }) {
    if (policy != null && policy.clientId.isNotEmpty) {
      return policy.clientId;
    }
    if (clientIdFromCache != null && clientIdFromCache.isNotEmpty) {
      return clientIdFromCache;
    }
    return null;
  }

  String _formatNameListForMessage(List<String> sorted) {
    return sorted.join(', ');
  }

  String _formatTechnicalMessage(List<ClassifiedSqlResource> deniedAccesses) {
    if (deniedAccesses.isEmpty) {
      return 'Authorization denied';
    }
    final namesByOperation = <SqlOperation, List<String>>{};
    for (final access in deniedAccesses) {
      namesByOperation.putIfAbsent(access.operation, () => <String>[]).add(access.normalizedName);
    }
    final parts = <String>[];
    for (final operation in SqlOperation.values) {
      final names = namesByOperation[operation];
      if (names == null || names.isEmpty) {
        continue;
      }
      final unique = names.toSet().toList()..sort();
      if (unique.length <= _kMaxResourceNamesInTechnicalMessage) {
        parts.add('${operation.name} on ${unique.join(', ')}');
        continue;
      }
      final head = unique.take(_kMaxResourceNamesInTechnicalMessage).join(', ');
      final rest = unique.length - _kMaxResourceNamesInTechnicalMessage;
      parts.add('${operation.name} on $head (+$rest more)');
    }
    return 'Authorization denied for ${parts.join('; ')}';
  }

  void _cacheDecision({
    required String key,
    required bool allowed,
    String? clientId,
    String? reason,
    String? requestId,
    String? method,
    DateTime? credentialExpiresAt,
  }) {
    final cache = _decisionCache;
    if (cache == null || method == 'sql.operation.execute' || method == 'sql.execute.verified') {
      return;
    }
    final now = _now();
    var expiresAt = now.add(_decisionTtl);
    if (credentialExpiresAt != null && credentialExpiresAt.isBefore(expiresAt)) {
      expiresAt = credentialExpiresAt;
    }
    if (!now.isBefore(expiresAt)) return;
    cache.put(
      key,
      AuthorizationDecisionCacheEntry(
        allowed: allowed,
        clientId: clientId,
        reason: reason,
        requestId: requestId,
        method: method,
        expiresAt: expiresAt,
      ),
    );
  }

  String _decisionCacheKey({
    required String tokenHash,
    required String operation,
    required String resource,
    required String? requestDatabase,
  }) {
    if (requestDatabase == null) {
      return '$tokenHash|$operation|$resource';
    }
    return '$tokenHash|$operation|db:$requestDatabase|$resource';
  }

  String _operationLabel(SqlOperation operation) {
    return switch (operation) {
      SqlOperation.read => 'consultar',
      SqlOperation.insert => 'inserir',
      SqlOperation.update => 'alterar',
      SqlOperation.delete => 'excluir',
      SqlOperation.ddl => 'executar DDL',
    };
  }

  domain.ConfigurationFailure? _validateDatabaseConstraint({
    required ClientTokenPolicy policy,
    required String? requestDatabase,
    required SqlOperationClassification classification,
  }) {
    final expectedDatabase = policy.payloadDatabaseConstraint;
    if (expectedDatabase == null) {
      return null;
    }

    if (requestDatabase == null) {
      return domain.ConfigurationFailure.withContext(
        message: 'Authorization denied: database is required and must match token payload.database',
        context: {
          'authorization': true,
          'reason': AuthorizationContextConstants.databaseRequiredReason,
          'client_id': policy.clientId,
          'operation': classification.operation.name,
          if (classification.resources.isNotEmpty) 'resource': classification.resources.first.normalizedName,
          'denied_resources': classification.resources
              .map((resource) => resource.normalizedName)
              .toList(growable: false),
          'expected_database': expectedDatabase,
          'user_message': 'Este token exige que a request informe o database "$expectedDatabase".',
        },
      );
    }

    if (requestDatabase == expectedDatabase) {
      return null;
    }

    return domain.ConfigurationFailure.withContext(
      message:
          'Authorization denied: request database "$requestDatabase" does not match token payload.database "$expectedDatabase"',
      context: {
        'authorization': true,
        'reason': AuthorizationContextConstants.databaseMismatchReason,
        'client_id': policy.clientId,
        'operation': classification.operation.name,
        if (classification.resources.isNotEmpty) 'resource': classification.resources.first.normalizedName,
        'denied_resources': classification.resources.map((resource) => resource.normalizedName).toList(growable: false),
        'expected_database': expectedDatabase,
        'request_database': requestDatabase,
        'user_message':
            'Este token esta restrito ao database "$expectedDatabase". Database recebido: "$requestDatabase".',
      },
    );
  }

  bool _canCacheTokenResolverFailure(domain.Failure failure) {
    final reason = failure.context['reason'];
    if (failure is domain.NetworkFailure ||
        reason == AuthorizationContextConstants.tokenExpiredReason ||
        reason == AuthorizationContextConstants.tokenNotYetValidReason) {
      return false;
    }
    if (failure.context['authorization'] == true) return true;
    return !failure.isTransient;
  }

  domain.ConfigurationFailure _buildUnsupportedSqlFailure(Object failure) {
    final original = failure is domain.Failure ? failure : null;
    final classificationReason = original?.context['reason'] as String?;
    return domain.ConfigurationFailure.withContext(
      message: original?.message ?? 'Authorization denied: unsupported SQL classification',
      cause: original,
      context: {
        'authorization': true,
        'reason': AuthorizationContextConstants.unsupportedSqlReason,
        'user_message': _userMessageForClassification(classificationReason),
        'classification_reason': ?classificationReason,
      },
    );
  }

  String _userMessageForClassification(String? classificationReason) {
    return switch (classificationReason) {
      SqlClassificationReasons.emptySql => 'Comando SQL vazio. Envie uma consulta valida.',
      SqlClassificationReasons.multipleStatements =>
        'Varios comandos SQL na mesma requisicao nao sao suportados para autorizacao. Envie um comando por vez.',
      SqlClassificationReasons.unsupportedOperation =>
        'Comando SQL nao suportado para autorizacao. Revise a consulta enviada.',
      SqlClassificationReasons.noTargetResources =>
        'Nao foi possivel identificar as tabelas da consulta para autorizacao. Revise a consulta enviada.',
      SqlClassificationReasons.nestingLimit =>
        'A consulta tem subconsultas demais para autorizacao. Simplifique o aninhamento.',
      SqlClassificationReasons.unclosedConstruct =>
        'A consulta tem aspas ou parenteses sem fechamento. Revise o SQL enviado.',
      _ => 'Comando SQL nao suportado para autorizacao. Revise a consulta enviada.',
    };
  }

  String? _normalizeDatabaseName(String? rawValue) {
    final normalized = rawValue?.trim().toLowerCase();
    if (normalized == null || normalized.isEmpty) {
      return null;
    }
    return normalized;
  }
}
