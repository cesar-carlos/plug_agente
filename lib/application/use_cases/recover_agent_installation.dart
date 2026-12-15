import 'package:plug_agente/application/dtos/fetched_agent_hub_profile.dart';
import 'package:plug_agente/domain/entities/auth_token.dart';
import 'package:plug_agente/domain/errors/failures.dart' as domain;
import 'package:result_dart/result_dart.dart';

final class OwnedAgent {
  const OwnedAgent(this.id, this.name, this.document, this.version);
  final String id;
  final String name;
  final String document;
  final int version;
}

final class RecoverySelection {
  const RecoverySelection(this.server, this.username, this.ownerToken, this.agents);
  final String server;
  final String username;
  final String ownerToken;
  final List<OwnedAgent> agents;
}

final class RecoveredAgent {
  const RecoveredAgent(this.token, this.catalog);
  final AuthToken token;
  final FetchedAgentHubProfile catalog;
}

abstract interface class InstallationRecoveryGateway {
  Future<Result<RecoverySelection>> discover(String server, String username, String password);
  Future<Result<RecoveredAgent>> recover(RecoverySelection selection, OwnedAgent agent, String password);
}

domain.Failure recoveryFailure(String code) => domain.ServerFailure.withContext(
  message: 'Installation recovery failed',
  context: {'operation': 'recoverInstallation', 'code': code},
);
