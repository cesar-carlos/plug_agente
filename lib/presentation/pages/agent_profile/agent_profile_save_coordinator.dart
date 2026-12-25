import 'package:flutter/foundation.dart';
import 'package:plug_agente/application/dtos/agent_profile_hub_sync_result.dart';
import 'package:plug_agente/application/dtos/fetched_agent_hub_profile.dart';
import 'package:plug_agente/application/services/agent_register_profile_provider.dart';
import 'package:plug_agente/application/use_cases/fetch_agent_hub_profile.dart';
import 'package:plug_agente/application/use_cases/sync_agent_profile_with_hub.dart';
import 'package:plug_agente/application/validation/agent_profile_schema.dart';
import 'package:plug_agente/application/validation/agent_profile_validation_messages.dart';
import 'package:plug_agente/domain/entities/config.dart';
import 'package:plug_agente/domain/errors/failure_extensions.dart';
import 'package:plug_agente/domain/errors/failures.dart';
import 'package:plug_agente/l10n/app_localizations.dart';
import 'package:plug_agente/presentation/mappers/agent_profile_validation_messages_l10n.dart';
import 'package:plug_agente/presentation/mappers/hub_auth_failure_l10n.dart';
import 'package:plug_agente/presentation/pages/agent_profile/agent_profile_comparison.dart';
import 'package:plug_agente/presentation/pages/agent_profile/agent_profile_save_outcome.dart';
import 'package:plug_agente/presentation/providers/auth_provider.dart';
import 'package:plug_agente/presentation/providers/config_provider.dart';
import 'package:plug_agente/presentation/providers/connection_provider.dart';
import 'package:result_dart/result_dart.dart' as result;

/// Orchestrates local persistence and optional hub catalog sync for agent profile.
///
/// Hub catalog is also sent on Socket.IO connect via `agent.register` snapshot;
/// REST PATCH here is for explicit save while authenticated and connected.
class AgentProfileSaveCoordinator {
  AgentProfileSaveCoordinator({
    required ConfigProvider configProvider,
    required AuthProvider authProvider,
    required ConnectionProvider connectionProvider,
    required SyncAgentProfileWithHub syncAgentProfileWithHub,
    required FetchAgentHubProfile fetchAgentHubProfile,
    required AgentRegisterProfileProvider registerProfileProvider,
  }) : _configProvider = configProvider,
       _authProvider = authProvider,
       _connectionProvider = connectionProvider,
       _syncAgentProfileWithHub = syncAgentProfileWithHub,
       _fetchAgentHubProfile = fetchAgentHubProfile,
       _registerProfileProvider = registerProfileProvider;

  final ConfigProvider _configProvider;
  final AuthProvider _authProvider;
  final ConnectionProvider _connectionProvider;
  final SyncAgentProfileWithHub _syncAgentProfileWithHub;
  final FetchAgentHubProfile _fetchAgentHubProfile;
  final AgentRegisterProfileProvider _registerProfileProvider;

  Future<AgentProfileSaveOutcome> save(
    AgentProfile profile, {
    AgentProfileValidationMessages? validationMessages,
    AppLocalizations? localizations,
  }) async {
    _configProvider.updateAgentProfile(profile);
    final saveResult = await _configProvider.saveConfig();

    if (saveResult.isError()) {
      return AgentProfileSaveLocalFailure(
        errorMessage: saveResult.exceptionOrNull()!.toDisplayMessage(),
      );
    }

    _registerProfileProvider.clearCache();
    return _syncAfterLocalSave(
      profile,
      validationMessages: validationMessages,
      localizations: localizations,
    );
  }

  /// Retries hub PATCH only (local profile already saved).
  Future<AgentProfileSaveOutcome> retryHubSync(
    AgentProfile profile, {
    AgentProfileValidationMessages? validationMessages,
    AppLocalizations? localizations,
  }) {
    return _syncAfterLocalSave(
      profile,
      validationMessages: validationMessages,
      localizations: localizations,
    );
  }

  bool _current(Config expected) =>
      !_configProvider.isLoading && (_configProvider.currentConfig?.sameProfileSnapshot(expected) ?? false);

  Future<result.Result<FetchedAgentHubProfile>> _catalog(Config expected, AppLocalizations l) async {
    final local = await _configProvider.verifyProfileSnapshot(expected);
    if (local.isError()) return result.Failure(local.exceptionOrNull()!);
    if (!_current(expected)) return result.Failure(ProfileVersionConflictFailure(l.agentProfileChanged));
    final credentials = _readSyncCredentials();
    if (credentials == null) return result.Failure(ConfigurationFailure(l.agentProfileUnavailable));
    final response = await _fetchAgentHubProfile(
      serverUrl: credentials.serverUrl,
      agentId: credentials.agentId,
      accessToken: credentials.accessToken,
      configId: credentials.configId,
      validationMessages: agentProfileValidationMessages(l),
    );
    if (response.isError()) {
      _surfaceHubAuthFailureIfNeeded(_asFailure(response.exceptionOrNull()!), l);
      return response;
    }
    if (!_current(expected) || response.getOrThrow().profileVersion < (expected.hubProfileVersion ?? 0)) {
      return result.Failure(ProfileVersionConflictFailure(l.agentProfileChanged));
    }
    return response;
  }

  Future<result.Result<AgentProfileComparison>> compare(
    Config expected,
    ProfileValues draft,
    AppLocalizations l,
  ) async {
    final fetched = await _catalog(expected, l);
    return fetched.map((catalog) => AgentProfileComparison(expected, draft, catalog));
  }

  Future<result.Result<AgentProfile>> reconcile(
    AgentProfileComparison comparison,
    Map<ProfileField, ProfileSource> choices,
    AppLocalizations l, {
    required bool Function() draftUnchanged,
  }) async {
    final expected = comparison.expected;
    final changed = ProfileVersionConflictFailure(l.agentProfileChanged);
    if (!_current(expected) ||
        !draftUnchanged() ||
        choices.length != comparison.differences.length ||
        !comparison.differences.every(choices.containsKey)) {
      return result.Failure(changed);
    }
    final selected = validateProfileValues(comparison.selected(choices), agentProfileValidationMessages(l));
    if (selected.isError()) return selected;
    final profile = selected.getOrThrow();
    final values = profileValues(profile);
    final merge = !mapEquals(values, comparison.hub);
    var version = comparison.catalog.profileVersion;
    final uncertain = ServerFailure(l.agentProfileUnconfirmed);
    if (merge) {
      final local = await _configProvider.verifyProfileSnapshot(expected);
      if (local.isError()) return result.Failure(local.exceptionOrNull()!);
      if (!_current(expected) || !draftUnchanged()) return result.Failure(changed);
      final credentials = _readSyncCredentials();
      if (credentials == null) return result.Failure(ConfigurationFailure(l.agentProfileUnavailable));
      if (!_connectionProvider.isConnected) return result.Failure(ConfigurationFailure(l.agentProfileOffline));
      final sync = await _syncAgentProfileWithHub(
        profile: profile,
        serverUrl: credentials.serverUrl,
        agentId: credentials.agentId,
        accessToken: credentials.accessToken,
        configId: credentials.configId,
        isHubConnected: true,
        expectedProfileVersion: version,
      );
      if (sync is AgentProfileHubSyncPushFailed) {
        _surfaceHubAuthFailureIfNeeded(sync.failure, l);
        return result.Failure(sync.failure.isTransient ? uncertain : sync.failure);
      }
      if (sync is! AgentProfileHubSyncSucceeded || sync.profileVersion <= version) {
        return result.Failure(uncertain);
      }
      version = sync.profileVersion;
    }
    // A read-only choice needs a fresh confirmation. After a PATCH bind
    // the returned revision to its actual catalog content before storing it.
    final checked = await _catalog(expected, l);
    if (checked.isError()) return result.Failure(merge ? uncertain : checked.exceptionOrNull()!);
    final current = checked.getOrThrow();
    if (current.profileVersion != version || !mapEquals(profileValues(current.profile), values) || !draftUnchanged()) {
      return result.Failure(merge ? uncertain : changed);
    }
    final saved = await _configProvider.persistComparedProfile(
      expected,
      current.profile,
      version,
      current.profileUpdatedAt,
    );
    _registerProfileProvider.clearCache();
    if (saved.isError()) {
      final error = saved.exceptionOrNull()!;
      if (error is Failure) error.log(operation: 'persistComparedProfile');
      return result.Failure(merge ? uncertain : error);
    }
    return result.Success(current.profile);
  }

  Future<AgentProfileSaveOutcome> _syncAfterLocalSave(
    AgentProfile profile, {
    AgentProfileValidationMessages? validationMessages,
    AppLocalizations? localizations,
  }) async {
    final credentials = _readSyncCredentials();
    if (credentials == null) {
      return const AgentProfileSaveLocalOnly();
    }

    final syncResult = await _syncAgentProfileWithHub(
      profile: profile,
      serverUrl: credentials.serverUrl,
      agentId: credentials.agentId,
      accessToken: credentials.accessToken,
      isHubConnected: _connectionProvider.isConnected,
      expectedProfileVersion: credentials.hubProfileVersion,
      configId: credentials.configId,
    );

    return _mapSyncResult(syncResult, profile, localizations: localizations);
  }

  Future<AgentProfileSaveOutcome> _mapSyncResult(
    AgentProfileHubSyncResult syncResult,
    AgentProfile profile, {
    AppLocalizations? localizations,
  }) async {
    switch (syncResult) {
      case AgentProfileHubSyncSkipped():
        return const AgentProfileSaveLocalOnly();
      case AgentProfileHubSyncPushFailed(:final failure):
        _surfaceHubAuthFailureIfNeeded(failure, localizations);
        return AgentProfileSaveHubPartialFailure(
          hubErrorMessage: _hubErrorMessage(failure, localizations),
          failure: failure,
          profile: profile,
        );
      case AgentProfileHubSyncSucceeded(
        profileVersion: final version,
        profileUpdatedAt: final updatedAt,
      ):
        final persistResult = await _configProvider.persistHubProfileCatalogSync(
          profileVersion: version,
          profileUpdatedAtIso: updatedAt,
        );
        if (persistResult.isError()) {
          return AgentProfileSaveHubCatalogPersistFailure(
            message: persistResult.exceptionOrNull()!.toDisplayMessage(),
            profile: profile,
          );
        }
        _registerProfileProvider.clearCache();
        return const AgentProfileSaveSynced();
      case AgentProfileHubReloaded(profile: final reloaded):
        return AgentProfileSaveReloadedFromHub(profile: reloaded);
      case AgentProfileHubSyncCatalogPersistFailed():
        return AgentProfileSaveHubCatalogPersistFailure(
          message: syncResult.persistErrorMessage,
          profile: profile,
        );
    }
  }

  _SyncCredentials? _readSyncCredentials() {
    final savedConfig = _configProvider.currentConfig;
    if (savedConfig == null) {
      return null;
    }

    final accessToken = _resolveAccessToken(savedConfig.id, savedConfig.authToken);
    if (accessToken.isEmpty || savedConfig.serverUrl.trim().isEmpty || savedConfig.agentId.trim().isEmpty) {
      return null;
    }

    return _SyncCredentials(
      configId: savedConfig.id,
      serverUrl: savedConfig.serverUrl,
      agentId: savedConfig.agentId,
      accessToken: accessToken,
      hubProfileVersion: savedConfig.hubProfileVersion,
    );
  }

  void _surfaceHubAuthFailureIfNeeded(Failure failure, AppLocalizations? localizations) {
    if (!isHubSessionAuthFailure(failure)) {
      return;
    }
    final message = localizations == null ? failure.message : hubAuthFailureDisplayMessage(failure, localizations);
    _authProvider.setRecoveryError(message);
  }

  String _hubErrorMessage(Failure failure, AppLocalizations? localizations) {
    if (localizations == null) {
      return failure.message;
    }
    return hubAuthFailureDisplayMessage(failure, localizations);
  }

  String _resolveAccessToken(String? configId, String? configStoredToken) {
    final headerToken = _authProvider.currentTokenForConfig(configId)?.token.trim();
    if (headerToken != null && headerToken.isNotEmpty) {
      return headerToken;
    }
    return configStoredToken?.trim() ?? '';
  }

  Failure _asFailure(Object error) {
    if (error is Failure) {
      return error;
    }
    return ServerFailure.withContext(
      message: 'Failed to save agent profile',
      cause: error,
      context: const {'operation': 'saveAgentProfile'},
    );
  }
}

class _SyncCredentials {
  const _SyncCredentials({
    required this.serverUrl,
    required this.agentId,
    required this.accessToken,
    this.configId,
    this.hubProfileVersion,
  });

  final String? configId;
  final String serverUrl;
  final String agentId;
  final String accessToken;
  final int? hubProfileVersion;
}
