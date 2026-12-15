import 'package:plug_agente/application/services/agent_register_profile_provider.dart';
import 'package:plug_agente/application/use_cases/list_client_tokens.dart';
import 'package:plug_agente/application/use_cases/recover_agent_installation.dart';
import 'package:plug_agente/application/validation/config_validator.dart';
import 'package:plug_agente/core/logger/app_logger.dart';
import 'package:plug_agente/core/utils/url_utils.dart';
import 'package:plug_agente/domain/entities/config.dart';
import 'package:plug_agente/domain/repositories/i_agent_config_repository.dart';
import 'package:plug_agente/domain/repositories/i_hub_session_store.dart';
import 'package:plug_agente/presentation/providers/auth_provider.dart';
import 'package:plug_agente/presentation/providers/config_provider.dart';
import 'package:plug_agente/presentation/providers/connection_provider.dart';
import 'package:result_dart/result_dart.dart';

class InstallationRecoveryController {
  InstallationRecoveryController(
    this.gateway,
    this._configs,
    this._listClientTokens,
    this._sessions,
    this._snapshots,
    this._config,
    this._auth,
    this._connection,
  );
  final InstallationRecoveryGateway gateway;
  final IAgentConfigRepository _configs;
  final ListClientTokens _listClientTokens;
  final IHubSessionStore _sessions;
  final AgentRegisterProfileProvider _snapshots;
  final ConfigProvider _config;
  final AuthProvider _auth;
  final ConnectionProvider _connection;
  bool _busy = false;

  /// Only nominate the current installation. The server checks creation proof,
  /// dependencies and disconnected state after the recovered agent registers.
  Future<String?> _cleanupCandidate(
    Config previous,
    List<Config> rows,
    RecoverySelection selection,
    OwnedAgent agent,
  ) async {
    final id = previous.agentId;
    final normalizedId = id.trim().toLowerCase();
    if (normalizedId == agent.id.toLowerCase() ||
        !selection.provisionalIds.contains(id) ||
        previous.hubProfileVersion != null ||
        normalizeServerUrl(hubHttpBaseUrl(previous.serverUrl)) != selection.server) {
      return null;
    }
    final references = rows.where((c) => c.agentId.trim().toLowerCase() == normalizedId);
    if (references.length != 1 ||
        references.single.id != previous.id ||
        references.single.hubProfileVersion != null ||
        normalizeServerUrl(hubHttpBaseUrl(references.single.serverUrl)) != selection.server) {
      return null;
    }
    try {
      final tokens = await _listClientTokens();
      if (tokens.isError()) {
        AppLogger.warning('Could not verify local client token bindings. Keeping provisional agent.');
        return null;
      }
      for (final token in tokens.getOrThrow()) {
        final tokenId = token.agentId?.trim();
        if (tokenId == null || tokenId.isEmpty || tokenId.toLowerCase() == normalizedId) {
          return null;
        }
      }
      return id;
    } on Exception catch (error) {
      AppLogger.warning('Skipping provisional cleanup after client token lookup failed (${error.runtimeType}).');
      return null;
    }
  }

  Future<Result<void>> confirm(Config previous, RecoverySelection selection, OwnedAgent agent, String password) async {
    if (_busy ||
        _config.isLoading ||
        !identical(previous, _config.currentConfig) ||
        !selection.agents.contains(agent) ||
        _auth.status == AuthStatus.authenticating) {
      return Failure(recoveryFailure('INSTALLATION_CHANGED'));
    }
    _busy = true;
    try {
      final document = previous.cnaeCnpjCpf.replaceAll(RegExp(r'\D'), '');
      final switchingHub = normalizeServerUrl(hubHttpBaseUrl(previous.serverUrl)) != selection.server;
      final hasSession =
          previous.authToken != null ||
          previous.refreshToken != null ||
          previous.authPassword != null ||
          previous.hubProfileVersion != null ||
          _auth.isAuthenticatedForConfig(previous.id);
      if ((switchingHub && hasSession) ||
          (document.isNotEmpty && document != agent.document) ||
          (previous.agentId != agent.id &&
              (previous.hubProfileVersion != null || selection.agents.any((a) => a.id == previous.agentId))) ||
          (previous.agentId == agent.id && _connection.isConnected)) {
        return Failure(recoveryFailure('CONFIG'));
      }
      final rows = await _configs.getAllMetadata();
      if (rows.isError() ||
          rows.getOrThrow().any(
            (c) =>
                c.id != previous.id &&
                c.agentId == agent.id &&
                normalizeServerUrl(hubHttpBaseUrl(c.serverUrl)) == selection.server,
          )) {
        return Failure(recoveryFailure('CONFIG'));
      }
      if (!identical(previous, _config.currentConfig) || _config.isLoading) {
        return Failure(recoveryFailure('CONFIG'));
      }
      if (ConfigValidator().validate(previous, forPersistence: true).isError()) {
        return Failure(recoveryFailure('DATABASE'));
      }
      final provisionalId = await _cleanupCandidate(previous, rows.getOrThrow(), selection, agent);
      if (!identical(previous, _config.currentConfig) || _config.isLoading) {
        return Failure(recoveryFailure('CONFIG'));
      }
      final result = await gateway.recover(selection, agent, password, provisionalAgentId: provisionalId);
      if (result.isError()) return Failure(result.exceptionOrNull()!);
      if (!identical(previous, _config.currentConfig)) return Failure(recoveryFailure('CONFIG'));
      final recovered = result.getOrThrow();
      final catalog = recovered.catalog;
      final updated = catalog.profile
          .applyToConfig(previous)
          .copyWith(
            serverUrl: selection.server,
            agentId: agent.id,
            authUsername: selection.username,
            authPassword: null,
            authToken: null,
            refreshToken: null,
            hubProfileVersion: catalog.profileVersion,
            hubProfileUpdatedAt: catalog.profileUpdatedAt,
            updatedAt: DateTime.now(),
          );
      await _connection.disconnect();
      await _auth.logout(configId: previous.id);
      if (!identical(previous, _config.currentConfig) || _config.isLoading) {
        return Failure(recoveryFailure('CONFIG'));
      }
      final clear = await _sessions.deleteAllSecrets(previous.id);
      if (clear.isError()) return Failure(recoveryFailure('STORAGE'));
      final saved = await _config.saveRecoveredConfig(previous, updated);
      if (saved.isError()) return Failure(recoveryFailure('STORAGE'));
      _snapshots.clearCache();
      final stored = await _sessions.writeSessionTokens(updated.id, recovered.token);
      if (stored.isError()) return Failure(recoveryFailure('STORAGE'));
      _auth.restoreToken(recovered.token, configId: updated.id, silent: true);
      final connected = await _connection.connect(
        updated.serverUrl,
        agent.id,
        configId: updated.id,
        authToken: recovered.token.token,
      );
      if (connected.isError()) return Failure(recoveryFailure('CONNECT'));
      return const Success(unit);
    } on Exception catch (e) {
      return Failure(recoveryFailure('LOCAL_${e.runtimeType}'));
    } finally {
      _busy = false;
    }
  }
}
