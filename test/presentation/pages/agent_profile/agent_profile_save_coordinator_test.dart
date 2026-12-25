import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart' show Locale;
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:plug_agente/application/dtos/agent_profile_hub_sync_result.dart';
import 'package:plug_agente/application/dtos/fetched_agent_hub_profile.dart';
import 'package:plug_agente/application/services/agent_register_profile_provider.dart';
import 'package:plug_agente/application/use_cases/fetch_agent_hub_profile.dart';
import 'package:plug_agente/application/use_cases/sync_agent_profile_with_hub.dart';
import 'package:plug_agente/application/validation/agent_profile_schema.dart';
import 'package:plug_agente/application/validation/agent_profile_validation_messages.dart';
import 'package:plug_agente/domain/entities/auth_token.dart';
import 'package:plug_agente/domain/entities/config.dart';
import 'package:plug_agente/domain/errors/failures.dart' as domain;
import 'package:plug_agente/l10n/app_localizations.dart';
import 'package:plug_agente/presentation/pages/agent_profile/agent_profile_comparison.dart';
import 'package:plug_agente/presentation/pages/agent_profile/agent_profile_save_coordinator.dart';
import 'package:plug_agente/presentation/pages/agent_profile/agent_profile_save_outcome.dart';
import 'package:plug_agente/presentation/providers/auth_provider.dart';
import 'package:plug_agente/presentation/providers/config_provider.dart';
import 'package:plug_agente/presentation/providers/connection_provider.dart';
import 'package:result_dart/result_dart.dart';

class _MockConfigProvider extends Mock with ChangeNotifier implements ConfigProvider {}

class _MockAuthProvider extends Mock with ChangeNotifier implements AuthProvider {}

class _MockConnectionProvider extends Mock with ChangeNotifier implements ConnectionProvider {}

class _MockSyncAgentProfileWithHub extends Mock implements SyncAgentProfileWithHub {}

class _MockFetchAgentHubProfile extends Mock implements FetchAgentHubProfile {}

class _MockRegistration extends Mock implements AgentRegisterProfileProvider {}

class _FakeAgentProfile extends Fake implements AgentProfile {}

void main() {
  late _MockConfigProvider configProvider;
  late _MockAuthProvider authProvider;
  late _MockConnectionProvider connectionProvider;
  late _MockSyncAgentProfileWithHub syncWithHub;
  late _MockFetchAgentHubProfile fetchFromHub;
  late AgentRegisterProfileProvider registerProvider;
  late AgentProfileSaveCoordinator coordinator;

  setUpAll(() {
    registerFallbackValue(_FakeAgentProfile());
    registerFallbackValue(AgentProfileValidationMessages.english);
  });

  setUp(() {
    configProvider = _MockConfigProvider();
    authProvider = _MockAuthProvider();
    connectionProvider = _MockConnectionProvider();
    syncWithHub = _MockSyncAgentProfileWithHub();
    fetchFromHub = _MockFetchAgentHubProfile();
    registerProvider = _MockRegistration();
    coordinator = AgentProfileSaveCoordinator(
      configProvider: configProvider,
      authProvider: authProvider,
      connectionProvider: connectionProvider,
      syncAgentProfileWithHub: syncWithHub,
      fetchAgentHubProfile: fetchFromHub,
      registerProfileProvider: registerProvider,
    );

    when(() => configProvider.updateAgentProfile(any())).thenReturn(null);
    when(() => connectionProvider.isConnected).thenReturn(true);
  });

  AgentProfile buildProfile() {
    return AgentProfile.fromConfig(_baseConfig).getOrThrow();
  }

  group('catalog comparison', () {
    final base = _baseConfig.copyWith(hubProfileVersion: 8);
    final server = base.copyWith(nome: 'Server', telefone: '', observacao: 'server note');
    final merged = server.copyWith(nome: 'Draft');
    final draft = profileValues(AgentProfile.fromConfig(base).getOrThrow())..[ProfileField.name] = 'Draft';
    final choices = {
      ProfileField.name: ProfileSource.draft,
      ProfileField.phone: ProfileSource.hub,
      ProfileField.notes: ProfileSource.hub,
    };
    late AppLocalizations l;
    late AgentProfileComparison comparison;
    late Config current;
    late Config returned;
    late int revision;
    late int patches;
    late AgentProfileHubSyncResult ack;
    late bool failStorage;
    late bool failGet;
    late List<AgentProfile> writes;

    setUp(() async {
      l = await AppLocalizations.delegate.load(const Locale('pt'));
      current = base;
      returned = server;
      revision = 9;
      patches = 0;
      ack = const AgentProfileHubSyncSucceeded(profileVersion: 10, profileUpdatedAt: 'ack');
      failGet = false;
      failStorage = false;
      writes = [];
      when(() => configProvider.isLoading).thenReturn(false);
      when(() => configProvider.verifyProfileSnapshot(base)).thenAnswer((_) async => const Success(unit));
      when(() => configProvider.currentConfig).thenAnswer((_) => current);
      when(
        () => authProvider.currentTokenForConfig(base.id),
      ).thenReturn(const AuthToken(token: 'active', refreshToken: 'r'));
      when(
        () => fetchFromHub(
          serverUrl: base.serverUrl,
          agentId: base.agentId,
          configId: base.id,
          accessToken: 'active',
          validationMessages: any(named: 'validationMessages'),
        ),
      ).thenAnswer((_) async {
        if (failGet) return Failure(domain.NetworkFailure('read failed'));
        return Success(
          FetchedAgentHubProfile(
            profile: AgentProfile.fromConfig(returned).getOrThrow(),
            profileVersion: revision,
            profileUpdatedAt: 'verified',
          ),
        );
      });
      when(
        () => syncWithHub(
          profile: any(named: 'profile'),
          serverUrl: base.serverUrl,
          agentId: base.agentId,
          accessToken: 'active',
          configId: base.id,
          expectedProfileVersion: 9,
          isHubConnected: true,
        ),
      ).thenAnswer((invocation) async {
        patches++;
        final profile = invocation.namedArguments[#profile] as AgentProfile;
        expect(profileValues(profile), profileValues(AgentProfile.fromConfig(merged).getOrThrow()));
        return ack;
      });
      when(() => configProvider.persistComparedProfile(base, any(), 10, 'verified')).thenAnswer((invocation) async {
        if (failStorage) return Failure(domain.DatabaseFailure('disk failure'));
        writes.add(invocation.positionalArguments[1] as AgentProfile);
        return const Success(unit);
      });
      comparison = (await coordinator.compare(base, draft, l)).getOrThrow();
      expect(comparison.differences, choices.keys.toList());
      verifyNever(() => registerProvider.clearCache());
    });

    Future<Result<AgentProfile>> apply() => coordinator.reconcile(comparison, choices, l, draftUnchanged: () => true);

    test('does not treat masks as edits or drop local optional values', () async {
      final masked = profileValues(buildProfile())
        ..[ProfileField.phone] = '(11) 3456-7890'
        ..[ProfileField.document] = '11.222.333/0001-81'
        ..[ProfileField.mobile] = '(11) 98765-4321'
        ..[ProfileField.postalCode] = '01001-000'
        ..[ProfileField.email] = base.email.toUpperCase()
        ..[ProfileField.state] = 'sp';
      returned = base;
      final matching = (await coordinator.compare(base, masked, l)).getOrThrow();
      expect(matching.differences, isEmpty);
      returned = server;
      final updated = (await coordinator.compare(base, masked, l)).getOrThrow();
      expect(updated.differences, [ProfileField.name, ProfileField.phone, ProfileField.notes]);
      final selected = updated.selected({
        ProfileField.name: ProfileSource.hub,
        ProfileField.phone: ProfileSource.draft,
        ProfileField.notes: ProfileSource.draft,
      });
      final value = validateProfileValues(selected, AgentProfileValidationMessages.english).getOrThrow();
      expect(value.name, server.nome);
      expect(value.phone, base.telefone);
      expect(value.notes, base.observacao);
    });

    test('a missing session blocks both comparison and merge', () async {
      when(() => authProvider.currentTokenForConfig(base.id)).thenReturn(null);
      clearInteractions(fetchFromHub);
      expect((await coordinator.compare(base, draft, l)).exceptionOrNull(), isA<domain.ConfigurationFailure>());
      expect((await apply()).exceptionOrNull(), isA<domain.ConfigurationFailure>());
      verifyZeroInteractions(fetchFromHub);
      verifyZeroInteractions(syncWithHub);
    });

    test('refuses an older catalog and blocks offline merges', () async {
      revision = 7;
      expect(
        (await coordinator.compare(base, draft, l)).exceptionOrNull(),
        isA<domain.ProfileVersionConflictFailure>(),
      );
      when(() => connectionProvider.isConnected).thenReturn(false);
      expect((await apply()).exceptionOrNull(), isA<domain.ConfigurationFailure>());
      verifyZeroInteractions(syncWithHub);
      expect(writes, isEmpty);
    });

    test('rejects the same version with changed content after server-only confirmation', () async {
      returned = server.copyWith(telefone: '1134569999');
      final res = await coordinator.reconcile(
        comparison,
        {for (final f in comparison.differences) f: ProfileSource.hub},
        l,
        draftUnchanged: () => true,
      );
      expect(res.exceptionOrNull(), isA<domain.ProfileVersionConflictFailure>());
      verifyZeroInteractions(syncWithHub);
      expect(writes, isEmpty);
    });

    test('no retry or local write after ambiguous transport or stale acknowledgment', () async {
      for (final response in [
        const AgentProfileHubSyncSucceeded(profileVersion: 9),
        AgentProfileHubSyncPushFailed(domain.NetworkFailure('timeout')),
      ]) {
        ack = response;
        final res = await apply();
        expect(
          res.exceptionOrNull(),
          isA<domain.ServerFailure>().having((f) => f.message, 'message', l.agentProfileUnconfirmed),
        );
      }
      expect(patches, 2);
      expect(writes, isEmpty);
      verifyNever(() => registerProvider.clearCache());
    });

    test('stores only the verified version and content and invalidates registration', () async {
      revision = 10;
      returned = merged;
      final profile = (await apply()).getOrThrow();
      expect(patches, 1);
      expect(writes.single, same(profile));
      expect(profile.phone, isNull);
      expect(profile.notes, 'server note');
      verify(() => registerProvider.clearCache()).called(1);
      verifyNever(() => configProvider.saveConfig());
      verifyNever(() => configProvider.updateAgentProfile(any()));
    });

    test('blocks target, profile, draft or selection changes before PATCH', () async {
      for (final other in [
        base.copyWith(agentId: 'different'),
        base.copyWith(id: 'other'),
        base.copyWith(serverUrl: 'https://other.example.com'),
        base.copyWith(hubProfileVersion: 9),
        base.copyWith(nome: 'Changed'),
      ]) {
        current = other;
        expect((await apply()).exceptionOrNull(), isA<domain.ProfileVersionConflictFailure>());
      }
      current = base;
      expect((await coordinator.reconcile(comparison, choices, l, draftUnchanged: () => false)).isError(), isTrue);
      expect((await coordinator.reconcile(comparison, {}, l, draftUnchanged: () => true)).isError(), isTrue);
      verifyZeroInteractions(syncWithHub);
      expect(writes, isEmpty);
    });

    test('does not send requests after the stored target changed outside the form', () async {
      when(
        () => configProvider.verifyProfileSnapshot(base),
      ).thenAnswer((_) async => Failure(domain.ProfileVersionConflictFailure('changed')));
      clearInteractions(fetchFromHub);
      expect((await apply()).exceptionOrNull(), isA<domain.ProfileVersionConflictFailure>());
      expect(
        (await coordinator.compare(base, draft, l)).exceptionOrNull(),
        isA<domain.ProfileVersionConflictFailure>(),
      );
      verifyZeroInteractions(syncWithHub);
      verifyZeroInteractions(fetchFromHub);
    });

    test('rejects invalid merged drafts before any write', () async {
      comparison = (await coordinator.compare(base, {...draft, ProfileField.name: ''}, l)).getOrThrow();
      expect((await apply()).isError(), isTrue);
      verifyZeroInteractions(syncWithHub);
      expect(writes, isEmpty);
    });

    for (final problem in ['version', 'content', 'get', 'storage']) {
      test('does not publish or retry after a failed $problem check', () async {
        returned = problem == 'content' ? server : merged;
        revision = problem == 'version' ? 11 : 10;
        failGet = problem == 'get';
        failStorage = problem == 'storage';
        final response = await apply();
        expect(
          response.exceptionOrNull(),
          isA<domain.ServerFailure>().having((f) => f.message, 'message', l.agentProfileUnconfirmed),
        );
        expect(writes, isEmpty);
        expect(patches, 1);
        verifyNever(() => configProvider.updateAgentProfile(any()));
        verifyNever(() => configProvider.saveConfig());
      });
    }
  });

  test('returns local failure when saveConfig fails', () async {
    when(() => configProvider.saveConfig()).thenAnswer(
      (_) async => Failure(domain.ValidationFailure('local save error')),
    );

    final outcome = await coordinator.save(buildProfile());

    expect(outcome, isA<AgentProfileSaveLocalFailure>());
    verifyNever(
      () => syncWithHub.call(
        profile: any(named: 'profile'),
        serverUrl: any(named: 'serverUrl'),
        agentId: any(named: 'agentId'),
        accessToken: any(named: 'accessToken'),
        isHubConnected: any(named: 'isHubConnected'),
        expectedProfileVersion: any(named: 'expectedProfileVersion'),
        configId: any(named: 'configId'),
      ),
    );
  });

  test('returns local only when hub is not connected', () async {
    when(() => connectionProvider.isConnected).thenReturn(false);
    when(() => configProvider.saveConfig()).thenAnswer(
      (_) async => Success(_baseConfig),
    );
    when(() => configProvider.currentConfig).thenReturn(_baseConfig);
    when(() => authProvider.currentTokenForConfig(_baseConfig.id)).thenReturn(
      const AuthToken(token: 'token-1', refreshToken: 'r1'),
    );
    when(
      () => syncWithHub.call(
        profile: any(named: 'profile'),
        serverUrl: any(named: 'serverUrl'),
        agentId: any(named: 'agentId'),
        accessToken: any(named: 'accessToken'),
        isHubConnected: false,
        expectedProfileVersion: any(named: 'expectedProfileVersion'),
        configId: any(named: 'configId'),
      ),
    ).thenAnswer(
      (_) async => const AgentProfileHubSyncSkipped(AgentProfileHubSyncSkipReason.hubNotConnected),
    );

    final outcome = await coordinator.save(buildProfile());

    expect(outcome, isA<AgentProfileSaveLocalOnly>());
    verify(
      () => syncWithHub.call(
        profile: any(named: 'profile'),
        isHubConnected: false,
        serverUrl: any(named: 'serverUrl'),
        agentId: any(named: 'agentId'),
        accessToken: any(named: 'accessToken'),
        expectedProfileVersion: any(named: 'expectedProfileVersion'),
        configId: any(named: 'configId'),
      ),
    ).called(1);
  });

  test('returns local only outcome when there is no auth token', () async {
    when(() => configProvider.saveConfig()).thenAnswer(
      (_) async => Success(_baseConfig),
    );
    when(() => configProvider.currentConfig).thenReturn(_baseConfig);
    when(() => authProvider.currentTokenForConfig(any())).thenReturn(null);

    final outcome = await coordinator.save(buildProfile());

    expect(outcome, isA<AgentProfileSaveLocalOnly>());
  });

  test('returns synced outcome when push succeeds and hub catalog is persisted', () async {
    when(() => configProvider.saveConfig()).thenAnswer(
      (_) async => Success(_baseConfig),
    );
    when(() => configProvider.currentConfig).thenReturn(_baseConfig);
    when(() => authProvider.currentTokenForConfig(_baseConfig.id)).thenReturn(
      const AuthToken(token: 'token-1', refreshToken: 'r1'),
    );
    when(
      () => syncWithHub.call(
        profile: any(named: 'profile'),
        serverUrl: any(named: 'serverUrl'),
        agentId: any(named: 'agentId'),
        accessToken: any(named: 'accessToken'),
        isHubConnected: any(named: 'isHubConnected'),
        expectedProfileVersion: any(named: 'expectedProfileVersion'),
        configId: any(named: 'configId'),
      ),
    ).thenAnswer(
      (_) async => const AgentProfileHubSyncSucceeded(
        profileVersion: 7,
        profileUpdatedAt: '2026-05-27T11:00:00Z',
      ),
    );
    when(
      () => configProvider.persistHubProfileCatalogSync(
        profileVersion: any(named: 'profileVersion'),
        profileUpdatedAtIso: any(named: 'profileUpdatedAtIso'),
      ),
    ).thenAnswer((_) async => const Success(unit));

    final outcome = await coordinator.save(buildProfile());

    expect(outcome, isA<AgentProfileSaveSynced>());
    verify(
      () => syncWithHub.call(
        profile: any(named: 'profile'),
        serverUrl: _baseConfig.serverUrl,
        agentId: _baseConfig.agentId,
        accessToken: 'token-1',
        isHubConnected: true,
        expectedProfileVersion: any(named: 'expectedProfileVersion'),
        configId: _baseConfig.id,
      ),
    ).called(1);
  });

  test('returns catalog persist failure when hub push succeeds but persist fails', () async {
    when(() => configProvider.saveConfig()).thenAnswer(
      (_) async => Success(_baseConfig),
    );
    when(() => configProvider.currentConfig).thenReturn(_baseConfig);
    when(() => authProvider.currentTokenForConfig(_baseConfig.id)).thenReturn(
      const AuthToken(token: 'token-1', refreshToken: 'r1'),
    );
    when(
      () => syncWithHub.call(
        profile: any(named: 'profile'),
        serverUrl: any(named: 'serverUrl'),
        agentId: any(named: 'agentId'),
        accessToken: any(named: 'accessToken'),
        isHubConnected: any(named: 'isHubConnected'),
        expectedProfileVersion: any(named: 'expectedProfileVersion'),
        configId: any(named: 'configId'),
      ),
    ).thenAnswer(
      (_) async => const AgentProfileHubSyncSucceeded(profileVersion: 9),
    );
    when(
      () => configProvider.persistHubProfileCatalogSync(
        profileVersion: any(named: 'profileVersion'),
        profileUpdatedAtIso: any(named: 'profileUpdatedAtIso'),
      ),
    ).thenAnswer(
      (_) async => Failure(domain.ValidationFailure('persist failed')),
    );

    final profile = buildProfile();
    final outcome = await coordinator.save(profile);

    expect(outcome, isA<AgentProfileSaveHubCatalogPersistFailure>());
    expect((outcome as AgentProfileSaveHubCatalogPersistFailure).profile, profile);
  });

  test('returns hub partial failure with conflict failure when push returns 409', () async {
    when(() => configProvider.saveConfig()).thenAnswer(
      (_) async => Success(_baseConfig),
    );
    when(() => configProvider.currentConfig).thenReturn(_baseConfig);
    when(() => authProvider.currentTokenForConfig(_baseConfig.id)).thenReturn(
      const AuthToken(token: 'token-1', refreshToken: 'r1'),
    );
    when(
      () => syncWithHub.call(
        profile: any(named: 'profile'),
        serverUrl: any(named: 'serverUrl'),
        agentId: any(named: 'agentId'),
        accessToken: any(named: 'accessToken'),
        isHubConnected: any(named: 'isHubConnected'),
        expectedProfileVersion: any(named: 'expectedProfileVersion'),
        configId: any(named: 'configId'),
      ),
    ).thenAnswer(
      (_) async => AgentProfileHubSyncPushFailed(
        domain.ProfileVersionConflictFailure('version conflict'),
      ),
    );

    final outcome = await coordinator.save(buildProfile());

    expect(outcome, isA<AgentProfileSaveHubPartialFailure>());
    final partial = outcome as AgentProfileSaveHubPartialFailure;
    expect(partial.isVersionConflict, isTrue);
    expect(partial.failure, isA<domain.ProfileVersionConflictFailure>());
  });

  test('returns hub partial failure when push fails after local save', () async {
    when(() => configProvider.saveConfig()).thenAnswer(
      (_) async => Success(_baseConfig),
    );
    when(() => configProvider.currentConfig).thenReturn(_baseConfig);
    when(() => authProvider.currentTokenForConfig(_baseConfig.id)).thenReturn(
      const AuthToken(token: 'token-1', refreshToken: 'r1'),
    );
    when(
      () => syncWithHub.call(
        profile: any(named: 'profile'),
        serverUrl: any(named: 'serverUrl'),
        agentId: any(named: 'agentId'),
        accessToken: any(named: 'accessToken'),
        isHubConnected: any(named: 'isHubConnected'),
        expectedProfileVersion: any(named: 'expectedProfileVersion'),
        configId: any(named: 'configId'),
      ),
    ).thenAnswer(
      (_) async => AgentProfileHubSyncPushFailed(
        domain.NetworkFailure('hub unreachable'),
      ),
    );

    final outcome = await coordinator.save(buildProfile());

    expect(outcome, isA<AgentProfileSaveHubPartialFailure>());
    verifyNever(
      () => configProvider.persistHubProfileCatalogSync(
        profileVersion: any(named: 'profileVersion'),
        profileUpdatedAtIso: any(named: 'profileUpdatedAtIso'),
      ),
    );
  });
}

final Config _baseConfig = Config(
  id: 'config-1',
  agentId: 'agent-1',
  serverUrl: 'https://hub.example.com',
  driverName: 'SQL Server',
  odbcDriverName: 'ODBC Driver 17 for SQL Server',
  connectionString: '',
  username: 'sa',
  password: 'secret',
  databaseName: 'plug',
  host: 'localhost',
  port: 1433,
  nome: 'ACME LTDA',
  nomeFantasia: 'ACME',
  cnaeCnpjCpf: '11222333000181',
  telefone: '1134567890',
  celular: '11987654321',
  email: 'contato@acme.com',
  endereco: 'Rua A',
  numeroEndereco: '100',
  bairro: 'Centro',
  cep: '01001000',
  nomeMunicipio: 'São Paulo',
  ufMunicipio: 'SP',
  observacao: 'Observação inicial',
  createdAt: DateTime.utc(2025),
  updatedAt: DateTime.utc(2025),
);
