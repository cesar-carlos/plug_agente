import 'package:fluent_ui/fluent_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:plug_agente/application/dtos/agent_profile_hub_sync_result.dart';
import 'package:plug_agente/application/dtos/fetched_agent_hub_profile.dart';
import 'package:plug_agente/application/services/agent_profile_lookup_gateways.dart';
import 'package:plug_agente/application/services/agent_register_profile_provider.dart';
import 'package:plug_agente/application/use_cases/fetch_agent_hub_profile.dart';
import 'package:plug_agente/application/use_cases/lookup_agent_cep.dart';
import 'package:plug_agente/application/use_cases/lookup_agent_cnpj.dart';
import 'package:plug_agente/application/use_cases/sync_agent_profile_with_hub.dart';
import 'package:plug_agente/application/validation/agent_profile_schema.dart';
import 'package:plug_agente/application/validation/agent_profile_validation_messages.dart';
import 'package:plug_agente/core/di/service_locator.dart';
import 'package:plug_agente/core/runtime/runtime_capabilities.dart';
import 'package:plug_agente/domain/entities/auth_token.dart';
import 'package:plug_agente/domain/entities/config.dart';
import 'package:plug_agente/domain/errors/failures.dart' as domain;
import 'package:plug_agente/l10n/app_localizations.dart';
import 'package:plug_agente/presentation/pages/agent_profile/agent_profile_comparison.dart';
import 'package:plug_agente/presentation/pages/agent_profile_page.dart';
import 'package:plug_agente/presentation/providers/auth_provider.dart';
import 'package:plug_agente/presentation/providers/config_provider.dart';
import 'package:plug_agente/presentation/providers/connection_provider.dart';
import 'package:provider/provider.dart';
import 'package:result_dart/result_dart.dart';

class MockConfigProvider extends Mock with ChangeNotifier implements ConfigProvider {}

class MockConnectionProvider extends Mock with ChangeNotifier implements ConnectionProvider {}

class MockAuthProvider extends Mock with ChangeNotifier implements AuthProvider {}

class MockSyncAgentProfileWithHub extends Mock implements SyncAgentProfileWithHub {}

class MockFetchAgentHubProfile extends Mock implements FetchAgentHubProfile {}

class MockOpenCnpjLookup extends Mock implements IOpenCnpjLookup {}

class MockViaCepLookup extends Mock implements IViaCepLookup {}

class FakeAgentProfile extends Fake implements AgentProfile {}

void main() {
  late AppLocalizations ptL10n;

  setUpAll(() async {
    registerFallbackValue(FakeAgentProfile());
    registerFallbackValue(AgentProfileValidationMessages.english);
    ptL10n = await AppLocalizations.delegate.load(const Locale('pt'));
  });

  group('AgentProfilePage', () {
    late MockConfigProvider mockConfigProvider;
    late MockConnectionProvider mockConnectionProvider;
    late MockAuthProvider mockAuthProvider;
    late MockSyncAgentProfileWithHub mockSyncWithHub;
    late LookupAgentCnpj lookupCnpj;
    late LookupAgentCep lookupCep;

    setUp(() async {
      await getIt.reset();
      getIt.registerSingleton<RuntimeCapabilities>(RuntimeCapabilities.full());
      getIt.registerSingleton<AgentRegisterProfileProvider>(
        AgentRegisterProfileProvider(),
      );
      mockSyncWithHub = MockSyncAgentProfileWithHub();
      getIt.registerSingleton<SyncAgentProfileWithHub>(mockSyncWithHub);
      getIt.registerSingleton<FetchAgentHubProfile>(MockFetchAgentHubProfile());

      mockConfigProvider = MockConfigProvider();
      mockConnectionProvider = MockConnectionProvider();
      mockAuthProvider = MockAuthProvider();
      lookupCnpj = LookupAgentCnpj(MockOpenCnpjLookup());
      lookupCep = LookupAgentCep(MockViaCepLookup());

      when(() => mockConfigProvider.currentConfig).thenReturn(_sampleConfig);
      when(() => mockConfigProvider.isLoading).thenReturn(false);
      when(() => mockConfigProvider.error).thenReturn('');
      when(() => mockConfigProvider.loadConfigById(any())).thenAnswer((_) async {});
      when(
        () => mockConfigProvider.saveConfig(),
      ).thenAnswer((_) async => Success(_sampleConfig));
      when(() => mockConfigProvider.updateAgentProfile(any())).thenReturn(null);
      when(() => mockConfigProvider.clearError()).thenReturn(null);
      when(
        () => mockConfigProvider.persistHubProfileCatalogSync(
          profileVersion: any(named: 'profileVersion'),
          profileUpdatedAtIso: any(named: 'profileUpdatedAtIso'),
        ),
      ).thenAnswer((_) async => const Success(unit));
      when(() => mockConnectionProvider.isConnected).thenReturn(false);
      when(() => mockAuthProvider.currentToken).thenReturn(null);
      when(() => mockAuthProvider.currentTokenForConfig(any())).thenReturn(null);
    });

    tearDown(() async {
      await getIt.reset();
    });

    final local = _sampleConfig.copyWith(hubProfileVersion: 8);
    final remote = local.copyWith(nome: 'Server Ltd', observacao: '', hubProfileVersion: 9);

    Future<void> openComparison(
      WidgetTester tester, {
      bool conflict = false,
      bool retry = false,
      bool stale = false,
    }) async {
      await tester.binding.setSurfaceSize(const Size(1024, 760));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      when(() => mockConfigProvider.currentConfig).thenReturn(local);
      when(() => mockConfigProvider.verifyProfileSnapshot(local)).thenAnswer((_) async => const Success(unit));
      when(
        () => mockAuthProvider.currentTokenForConfig(local.id),
      ).thenReturn(const AuthToken(token: 'token', refreshToken: 'refresh'));
      when(() => mockConnectionProvider.isConnected).thenReturn(true);
      var calls = 0;
      when(
        () => getIt<FetchAgentHubProfile>()(
          serverUrl: local.serverUrl,
          agentId: local.agentId,
          accessToken: 'token',
          configId: local.id,
          validationMessages: any(named: 'validationMessages'),
        ),
      ).thenAnswer((_) async {
        calls++;
        return Success(
          FetchedAgentHubProfile(
            profile: AgentProfile.fromConfig(remote).getOrThrow(),
            profileVersion: stale && calls > 1 ? 10 : 9,
            profileUpdatedAt: 'current',
          ),
        );
      });
      when(
        () => mockConfigProvider.persistComparedProfile(local, any(), 9, 'current'),
      ).thenAnswer((_) async => const Success(unit));
      if (conflict) {
        var attempts = 0;
        when(
          () => mockSyncWithHub(
            profile: any(named: 'profile'),
            serverUrl: local.serverUrl,
            agentId: local.agentId,
            accessToken: 'token',
            configId: local.id,
            isHubConnected: true,
            expectedProfileVersion: 8,
          ),
        ).thenAnswer(
          (_) async => AgentProfileHubSyncPushFailed(
            retry && attempts++ == 0
                ? domain.NetworkFailure('offline')
                : domain.ProfileVersionConflictFailure('conflict'),
          ),
        );
      }
      await tester.pumpWidget(
        _buildWidget(mockConfigProvider, mockConnectionProvider, mockAuthProvider, lookupCnpj, lookupCep),
      );
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(EditableText).first, 'Draft Ltd');
      await tester.pumpAndSettle();
      if (conflict) {
        await tester.tap(find.text(ptL10n.agentProfileActionSave).first);
        await tester.pumpAndSettle();
        if (retry) {
          await tester.tap(find.text(ptL10n.agentProfileActionRetrySync));
          await tester.pumpAndSettle();
        }
        expect(find.text(ptL10n.agentProfileConflict), findsOneWidget);
      }
      await tester.tap(find.text(ptL10n.agentProfileCompare).last);
      await tester.pumpAndSettle();
      expect(find.textContaining('Versão 8'), findsOneWidget);
      expect(find.textContaining('Versão 9'), findsOneWidget);
      expect(find.text(ptL10n.agentProfileEmpty), findsOneWidget);
      expect(find.text('Draft Ltd'), findsWidgets);
      expect(find.text('Server Ltd'), findsOneWidget);
    }

    Future<void> reviewHub(WidgetTester tester) async {
      for (final field in [ProfileField.name, ProfileField.notes]) {
        await tester.tap(find.byKey(ValueKey((field, ProfileSource.hub))));
        await tester.pumpAndSettle();
      }
      await tester.tap(find.text(ptL10n.agentProfileReview));
      await tester.pumpAndSettle();
      expect(find.text(ptL10n.agentProfileApplyLocal), findsOneWidget);
      expect(find.text(ptL10n.agentProfileClear), findsOneWidget);
    }

    testWidgets('requires choices and lets the user cancel a reviewed draft without saving', (tester) async {
      await openComparison(tester);
      final review = find.widgetWithText(FilledButton, ptL10n.agentProfileReview);
      expect(tester.widget<FilledButton>(review).onPressed, isNull);
      await reviewHub(tester);
      await tester.tap(find.text(ptL10n.btnCancel));
      await tester.pumpAndSettle();
      expect(tester.widget<EditableText>(find.byType(EditableText).first).controller.text, 'Draft Ltd');
      verifyNever(() => mockConfigProvider.saveConfig());
      verifyNever(() => mockConfigProvider.persistComparedProfile(local, any(), 9, 'current'));
      verifyZeroInteractions(mockSyncWithHub);
    });

    testWidgets('checks server-only choices again and clears optional notes without PATCH', (tester) async {
      await openComparison(tester);
      await reviewHub(tester);
      await tester.tap(find.text(ptL10n.agentProfileConfirm));
      await tester.pumpAndSettle();
      final saved =
          verify(() => mockConfigProvider.persistComparedProfile(local, captureAny(), 9, 'current')).captured.single
              as AgentProfile;
      expect(saved.name, 'Server Ltd');
      expect(saved.notes, isNull);
      expect(saved.phone, local.telefone);
      expect(find.text(ptL10n.agentProfileDone), findsOneWidget);
      verifyZeroInteractions(mockSyncWithHub);
    });

    testWidgets('preserves the draft when the hub changes after comparison', (tester) async {
      await openComparison(tester, stale: true);
      await reviewHub(tester);
      await tester.tap(find.text(ptL10n.agentProfileConfirm));
      await tester.pumpAndSettle();
      expect(find.text(ptL10n.agentProfileChanged), findsOneWidget);
      expect(tester.widget<EditableText>(find.byType(EditableText).first).controller.text, 'Draft Ltd');
      verifyNever(() => mockConfigProvider.persistComparedProfile(local, any(), 9, 'current'));
      verifyZeroInteractions(mockSyncWithHub);
    });

    testWidgets('opens comparison from a version conflict without overwriting the local profile', (tester) async {
      await openComparison(tester, conflict: true);
      await tester.tap(find.text(ptL10n.btnCancel));
      await tester.pumpAndSettle();
      verify(() => mockConfigProvider.saveConfig()).called(1);
      verifyNever(() => mockConfigProvider.persistComparedProfile(local, any(), 9, 'current'));
    });

    testWidgets('opens comparison after a transient retry hits a version conflict', (tester) async {
      await openComparison(tester, conflict: true, retry: true);
      await tester.tap(find.text(ptL10n.btnCancel));
      await tester.pumpAndSettle();
      verify(() => mockConfigProvider.saveConfig()).called(1);
    });

    testWidgets('a merge uses version 9 once and requires a new comparison after another conflict', (tester) async {
      await openComparison(tester);
      when(
        () => mockSyncWithHub(
          profile: any(named: 'profile'),
          serverUrl: local.serverUrl,
          agentId: local.agentId,
          accessToken: 'token',
          configId: local.id,
          isHubConnected: true,
          expectedProfileVersion: 9,
        ),
      ).thenAnswer((_) async => AgentProfileHubSyncPushFailed(domain.ProfileVersionConflictFailure('concurrent')));
      await tester.tap(find.byKey(const ValueKey((ProfileField.name, ProfileSource.draft))));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey((ProfileField.notes, ProfileSource.hub))));
      await tester.pumpAndSettle();
      await tester.tap(find.text(ptL10n.agentProfileReview));
      await tester.pumpAndSettle();
      expect(find.text(ptL10n.agentProfileApplyBoth), findsOneWidget);
      await tester.tap(find.text(ptL10n.agentProfileConfirm));
      await tester.pumpAndSettle();
      expect(find.text(ptL10n.agentProfileChanged), findsOneWidget);
      expect(find.text(ptL10n.agentProfileActionRetrySync), findsNothing);
      final sent =
          verify(
                () => mockSyncWithHub(
                  profile: captureAny(named: 'profile'),
                  serverUrl: local.serverUrl,
                  agentId: local.agentId,
                  accessToken: 'token',
                  configId: local.id,
                  isHubConnected: true,
                  expectedProfileVersion: 9,
                ),
              ).captured.single
              as AgentProfile;
      expect(sent.name, 'Draft Ltd');
      expect(sent.notes, isNull);
      expect(sent.phone, local.telefone);
      verifyNever(() => mockConfigProvider.persistComparedProfile(local, any(), 9, 'current'));
      expect(tester.widget<EditableText>(find.byType(EditableText).first).controller.text, 'Draft Ltd');
    });

    testWidgets('reports missing authentication without replacing unsaved edits', (tester) async {
      when(() => mockConfigProvider.verifyProfileSnapshot(_sampleConfig)).thenAnswer((_) async => const Success(unit));
      await tester.pumpWidget(
        _buildWidget(mockConfigProvider, mockConnectionProvider, mockAuthProvider, lookupCnpj, lookupCep),
      );
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(EditableText).first, 'Unsent');
      await tester.tap(find.text(ptL10n.agentProfileCompare));
      await tester.pumpAndSettle();
      expect(find.text(ptL10n.agentProfileUnavailable), findsOneWidget);
      expect(tester.widget<EditableText>(find.byType(EditableText).first).controller.text, 'Unsent');
      verifyZeroInteractions(getIt<FetchAgentHubProfile>());
      verifyZeroInteractions(mockSyncWithHub);
    });

    testWidgets('offers comparison directly on the profile page', (tester) async {
      await tester.pumpWidget(
        _buildWidget(mockConfigProvider, mockConnectionProvider, mockAuthProvider, lookupCnpj, lookupCep),
      );
      await tester.pumpAndSettle();
      expect(find.text('Comparar com o servidor'), findsOneWidget);
    });

    testWidgets('shows identity section when config is loaded', (tester) async {
      await tester.binding.setSurfaceSize(const Size(1400, 1000));
      await tester.pumpWidget(
        _buildWidget(
          mockConfigProvider,
          mockConnectionProvider,
          mockAuthProvider,
          lookupCnpj,
          lookupCep,
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text(ptL10n.navAgentProfile), findsOneWidget);
      expect(find.text(ptL10n.agentProfileFormSectionTitle), findsOneWidget);
      expect(find.text(ptL10n.agentProfileActionSave), findsWidgets);
    });

    testWidgets('saves profile when tapping save button', (tester) async {
      await tester.binding.setSurfaceSize(const Size(1400, 1000));
      await tester.pumpWidget(
        _buildWidget(
          mockConfigProvider,
          mockConnectionProvider,
          mockAuthProvider,
          lookupCnpj,
          lookupCep,
        ),
      );
      await tester.pumpAndSettle();

      final saveButton = find.text(ptL10n.agentProfileActionSave).last;
      await tester.ensureVisible(saveButton);
      await tester.tap(saveButton);
      await tester.pump(const Duration(milliseconds: 200));
      await tester.pumpAndSettle();

      verify(() => mockConfigProvider.updateAgentProfile(any())).called(1);
      verify(() => mockConfigProvider.saveConfig()).called(1);
    });

    testWidgets('syncs profile when connected and hub sync succeeds', (tester) async {
      when(() => mockConnectionProvider.isConnected).thenReturn(true);
      when(() => mockAuthProvider.currentTokenForConfig('config-1')).thenReturn(
        const AuthToken(token: 'session-token', refreshToken: 'r1'),
      );
      when(
        () => mockSyncWithHub.call(
          profile: any(named: 'profile'),
          serverUrl: any(named: 'serverUrl'),
          agentId: any(named: 'agentId'),
          accessToken: any(named: 'accessToken'),
          isHubConnected: true,
          expectedProfileVersion: any(named: 'expectedProfileVersion'),
          configId: any(named: 'configId'),
        ),
      ).thenAnswer(
        (_) async => const AgentProfileHubSyncSucceeded(
          profileVersion: 4,
          profileUpdatedAt: '2026-05-29T20:00:00.000Z',
        ),
      );

      await tester.binding.setSurfaceSize(const Size(1400, 1000));
      await tester.pumpWidget(
        _buildWidget(
          mockConfigProvider,
          mockConnectionProvider,
          mockAuthProvider,
          lookupCnpj,
          lookupCep,
        ),
      );
      await tester.pumpAndSettle();

      final saveButton = find.text(ptL10n.agentProfileActionSave).last;
      await tester.ensureVisible(saveButton);
      await tester.tap(saveButton);
      await tester.pump(const Duration(milliseconds: 200));
      await tester.pumpAndSettle();

      verify(
        () => mockSyncWithHub.call(
          serverUrl: _sampleConfig.serverUrl,
          agentId: _sampleConfig.agentId,
          accessToken: 'session-token',
          isHubConnected: true,
          profile: any(named: 'profile'),
          expectedProfileVersion: any(named: 'expectedProfileVersion'),
          configId: 'config-1',
        ),
      ).called(1);
      expect(find.text(ptL10n.agentProfileSaveSuccessSynced), findsOneWidget);
    });

    testWidgets('shows partial failure when hub sync fails after local save', (tester) async {
      when(() => mockConnectionProvider.isConnected).thenReturn(true);
      when(() => mockAuthProvider.currentTokenForConfig('config-1')).thenReturn(
        const AuthToken(token: 'session-token', refreshToken: 'r1'),
      );
      when(
        () => mockSyncWithHub.call(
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
          domain.NetworkFailure('hub offline'),
        ),
      );

      await tester.binding.setSurfaceSize(const Size(1400, 1000));
      await tester.pumpWidget(
        _buildWidget(
          mockConfigProvider,
          mockConnectionProvider,
          mockAuthProvider,
          lookupCnpj,
          lookupCep,
        ),
      );
      await tester.pumpAndSettle();

      final saveButton = find.text(ptL10n.agentProfileActionSave).last;
      await tester.ensureVisible(saveButton);
      await tester.tap(saveButton);
      await tester.pump(const Duration(milliseconds: 200));
      await tester.pumpAndSettle();

      expect(find.text(ptL10n.agentProfileHubSavePartialTitle), findsOneWidget);
      expect(find.textContaining('hub offline'), findsOneWidget);
      expect(find.text(ptL10n.agentProfileActionRetrySync), findsOneWidget);
    });

    testWidgets(
      'does not sync profile with a token from another config',
      (tester) async {
        when(() => mockConnectionProvider.isConnected).thenReturn(true);
        when(
          () => mockAuthProvider.currentToken,
        ).thenReturn(const AuthToken(token: 'foreign-token', refreshToken: 'r1'));
        when(() => mockAuthProvider.currentTokenForConfig('config-1')).thenReturn(null);

        await tester.binding.setSurfaceSize(const Size(1400, 1000));
        await tester.pumpWidget(
          _buildWidget(
            mockConfigProvider,
            mockConnectionProvider,
            mockAuthProvider,
            lookupCnpj,
            lookupCep,
          ),
        );
        await tester.pumpAndSettle();

        final saveButton = find.text(ptL10n.agentProfileActionSave).last;
        await tester.ensureVisible(saveButton);
        await tester.tap(saveButton);
        await tester.pump(const Duration(milliseconds: 200));
        await tester.pumpAndSettle();

        verifyNever(
          () => mockSyncWithHub.call(
            profile: any(named: 'profile'),
            serverUrl: any(named: 'serverUrl'),
            agentId: any(named: 'agentId'),
            accessToken: any(named: 'accessToken'),
            isHubConnected: any(named: 'isHubConnected'),
            expectedProfileVersion: any(named: 'expectedProfileVersion'),
            configId: any(named: 'configId'),
          ),
        );
      },
    );
  });
}

Widget _buildWidget(
  ConfigProvider configProvider,
  ConnectionProvider connectionProvider,
  AuthProvider authProvider,
  LookupAgentCnpj lookupCnpj,
  LookupAgentCep lookupCep,
) {
  return FluentApp(
    locale: const Locale('pt'),
    localizationsDelegates: AppLocalizations.localizationsDelegates,
    supportedLocales: AppLocalizations.supportedLocales,
    home: MultiProvider(
      providers: [
        ChangeNotifierProvider<ConfigProvider>.value(value: configProvider),
        ChangeNotifierProvider<ConnectionProvider>.value(value: connectionProvider),
        ChangeNotifierProvider<AuthProvider>.value(value: authProvider),
      ],
      child: AgentProfilePage(
        lookupAgentCnpj: lookupCnpj,
        lookupAgentCep: lookupCep,
      ),
    ),
  );
}

final Config _sampleConfig = Config(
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
