import 'package:plug_agente/application/dtos/fetched_agent_hub_profile.dart';
import 'package:plug_agente/application/use_cases/fetch_agent_hub_profile.dart';
import 'package:plug_agente/domain/entities/auth_token.dart';
import 'package:plug_agente/domain/repositories/i_installation_recovery.dart';
import 'package:result_dart/result_dart.dart';

export 'package:plug_agente/domain/repositories/i_installation_recovery.dart'
    show OwnedAgent, RecoverySelection, recoveryFailure;

final class RecoveredAgent {
  const RecoveredAgent(this.token, this.catalog);
  final AuthToken token;
  final FetchedAgentHubProfile catalog;
}

abstract interface class InstallationRecoveryGateway {
  Future<Result<RecoverySelection>> discover(String server, String username, String password);
  Future<Result<RecoveredAgent>> recover(
    RecoverySelection selection,
    OwnedAgent agent,
    String password, {
    String? provisionalAgentId,
  });
}

final class RecoverAgentInstallation implements InstallationRecoveryGateway {
  RecoverAgentInstallation(this._port, this._fetch);
  final InstallationRecoveryPort _port;
  final FetchAgentHubProfile _fetch;
  bool _busy = false;

  @override
  Future<Result<RecoverySelection>> discover(String server, String username, String password) =>
      _port.discover(server, username, password);

  @override
  Future<Result<RecoveredAgent>> recover(
    RecoverySelection selection,
    OwnedAgent agent,
    String password, {
    String? provisionalAgentId,
  }) async {
    if (_busy || !selection.agents.contains(agent)) return Failure(recoveryFailure('INSTALLATION_CHANGED'));
    _busy = true;
    try {
      final server = selection.server;
      final id = agent.id;
      // Never rotate an installation before verifying that its catalog can be imported.
      final catalog = await _fetch(serverUrl: server, agentId: id, accessToken: selection.ownerToken);
      if (catalog.isError() || catalog.getOrThrow().profile.document != agent.document) {
        return Failure(recoveryFailure('PROFILE'));
      }
      final candidate = provisionalAgentId != id && selection.provisionalIds.contains(provisionalAgentId)
          ? provisionalAgentId
          : null;
      final session = await _port.activate(selection, agent, password, provisionalAgentId: candidate);
      if (session.isError()) return Failure(session.exceptionOrNull()!);
      final token = session.getOrThrow();
      final latest = await _fetch(serverUrl: server, agentId: id, accessToken: token.token);
      if (latest.isError() || latest.getOrThrow().profile.document != agent.document) {
        return Failure(recoveryFailure('PROFILE'));
      }
      return Success(RecoveredAgent(token, latest.getOrThrow()));
    } finally {
      _busy = false;
    }
  }
}
