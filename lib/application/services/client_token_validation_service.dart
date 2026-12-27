import 'package:plug_agente/domain/entities/client_token_policy.dart';
import 'package:plug_agente/domain/errors/failures.dart' as domain;
import 'package:plug_agente/domain/repositories/i_authorization_policy_resolver.dart';
import 'package:plug_agente/domain/services/client_token_lifetime_validator.dart';
import 'package:result_dart/result_dart.dart';

class ClientTokenValidationService {
  ClientTokenValidationService(this._resolver, {DateTime Function()? now}) : _now = now ?? DateTime.now;

  final IAuthorizationPolicyResolver _resolver;
  final DateTime Function() _now;

  Future<Result<ClientTokenPolicy>> validateLive(String token) async {
    final resolver = _resolver;
    if (resolver is! ILiveAuthorizationPolicyResolver || token.trim().isEmpty) {
      return Failure(domain.ConfigurationFailure('Current client policy unavailable.'));
    }
    final result = await resolver.resolveLivePolicy(token);
    return result.fold((policy) => ClientTokenLifetimeValidator.validate(policy, now: _now()), Failure.new);
  }

  Future<Result<ClientTokenPolicy>> validate(String token) async {
    if (token.trim().isEmpty) {
      return Failure(
        domain.ConfigurationFailure.withContext(
          message: 'Client token is required',
          context: {
            'authentication': true,
          },
        ),
      );
    }

    final result = await _resolver.resolvePolicy(token);
    return result.fold((policy) => ClientTokenLifetimeValidator.validate(policy, now: _now()), Failure.new);
  }
}
