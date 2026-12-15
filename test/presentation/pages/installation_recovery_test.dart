import 'package:fluent_ui/fluent_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:plug_agente/application/dtos/fetched_agent_hub_profile.dart';
import 'package:plug_agente/application/services/agent_register_profile_provider.dart';
import 'package:plug_agente/application/use_cases/list_client_tokens.dart';
import 'package:plug_agente/application/use_cases/recover_agent_installation.dart';
import 'package:plug_agente/application/validation/agent_profile_schema.dart';
import 'package:plug_agente/domain/entities/auth_token.dart';
import 'package:plug_agente/domain/entities/client_token_summary.dart';
import 'package:plug_agente/domain/entities/config.dart';
import 'package:plug_agente/domain/repositories/i_agent_config_repository.dart';
import 'package:plug_agente/domain/repositories/i_hub_session_store.dart';
import 'package:plug_agente/l10n/app_localizations.dart';
import 'package:plug_agente/presentation/pages/websocket_settings/installation_recovery_controller.dart';
import 'package:plug_agente/presentation/pages/websocket_settings/installation_recovery_dialog.dart';
import 'package:plug_agente/presentation/providers/auth_provider.dart';
import 'package:plug_agente/presentation/providers/config_provider.dart';
import 'package:plug_agente/presentation/providers/connection_provider.dart';
import 'package:plug_agente/shared/widgets/common/actions/app_button.dart';
import 'package:plug_agente/shared/widgets/common/feedback/inline_feedback_card.dart';
import 'package:result_dart/result_dart.dart';

class _Gateway extends Mock implements InstallationRecoveryGateway {}

class _Configs extends Mock implements IAgentConfigRepository {}

class _Tokens extends Mock implements ListClientTokens {}

class _Sessions extends Mock implements IHubSessionStore {}

class _Auth extends Mock implements AuthProvider {}

class _Config extends Mock implements ConfigProvider {}

class _Connection extends Mock implements ConnectionProvider {}

void main() {
  const server = 'https://hub.example';
  const email = 'owner@example.test';
  const agent = OwnedAgent('original', 'Example', '59261947000107', 0);
  const selection = RecoverySelection(server, email, 'owner', [agent]);
  const token = AuthToken(token: 'fresh', refreshToken: 'new');
  const catalog = FetchedAgentHubProfile(
    profile: AgentProfile(
      name: 'Example',
      tradeName: 'Example',
      document: '59261947000107',
      documentType: 'cnpj',
      mobile: '65992865050',
      email: email,
      address: AgentProfileAddress(
        street: 'A',
        number: '1',
        district: 'B',
        postalCode: '78300096',
        city: 'City',
        state: 'MT',
      ),
    ),
    profileVersion: 6,
    profileUpdatedAt: '2026-01-01T00:00:00Z',
  );
  final previous = Config(
    id: 'cfg',
    agentId: 'provisional',
    authToken: 'old',
    refreshToken: 'expired',
    authPassword: 'previous-password',
    serverUrl: server,
    driverName: 'SQL Server',
    odbcDriverName: 'ODBC Driver 17 for SQL Server',
    connectionString: '',
    username: 'operator',
    databaseName: 'testdb',
    host: 'localhost',
    port: 1433,
    createdAt: DateTime.utc(2026),
    updatedAt: DateTime.utc(2026),
  );
  late _Gateway gateway;
  late _Configs configs;
  late _Sessions sessions;
  late _Tokens tokens;
  late _Connection connection;
  late _Auth auth;
  late _Config config;
  late InstallationRecoveryController controller;
  setUpAll(() => registerFallbackValue(previous.copyWith(id: 'fallback')));
  setUp(() {
    gateway = _Gateway();
    configs = _Configs();
    tokens = _Tokens();
    sessions = _Sessions();
    connection = _Connection();
    auth = _Auth();
    config = _Config();
    controller = InstallationRecoveryController(
      gateway,
      configs,
      tokens,
      sessions,
      AgentRegisterProfileProvider(),
      config,
      auth,
      connection,
    );
    when(() => config.isLoading).thenReturn(false);
    when(() => config.currentConfig).thenReturn(previous);
    when(() => auth.status).thenReturn(AuthStatus.authenticated);
    when(() => configs.getAllMetadata()).thenAnswer((_) async => Success([previous]));
    when(() => gateway.discover(server, email, 'test')).thenAnswer((_) async => const Success(selection));
    when(
      () => gateway.recover(selection, agent, 'test'),
    ).thenAnswer((_) async => const Success(RecoveredAgent(token, catalog)));
    when(() => connection.disconnect()).thenAnswer((_) async {});
    when(() => auth.logout(configId: 'cfg')).thenAnswer((_) async {});
    when(() => sessions.deleteAllSecrets('cfg')).thenAnswer((_) async => const Success(unit));
    when(
      () => config.saveRecoveredConfig(previous, any()),
    ).thenAnswer((i) async => Success(i.positionalArguments.last as Config));
    when(() => sessions.writeSessionTokens('cfg', token)).thenAnswer((_) async => const Success(unit));
    when(
      () => connection.connect(server, agent.id, configId: 'cfg', authToken: 'fresh'),
    ).thenAnswer((_) async => const Success(unit));
  });

  const withStub = RecoverySelection(server, email, 'owner', [agent], provisionalIds: {'provisional'});
  test('only nominates this local stub and disconnects it before reconnecting', () async {
    when(() => tokens()).thenAnswer((_) async => const Success(<ClientTokenSummary>[]));
    when(
      () => gateway.recover(withStub, agent, 'test', provisionalAgentId: 'provisional'),
    ).thenAnswer((_) async => const Success(RecoveredAgent(token, catalog)));
    expect((await controller.confirm(previous, withStub, agent, 'test')).isSuccess(), isTrue);
    verifyInOrder([
      () => gateway.recover(withStub, agent, 'test', provisionalAgentId: 'provisional'),
      () => connection.disconnect(),
      () => connection.connect(server, agent.id, configId: 'cfg', authToken: 'fresh'),
    ]);
  });

  for (final reason in ['another config', 'token', 'unscoped token', 'lookup failed']) {
    test('preserves provisional record on $reason without blocking recovery', () async {
      if (reason == 'another config') {
        when(
          () => configs.getAllMetadata(),
        ).thenAnswer(
          (_) async => Success([previous, previous.copyWith(id: 'another', agentId: previous.agentId.toUpperCase())]),
        );
      } else if (reason == 'token' || reason == 'unscoped token') {
        when(() => tokens()).thenAnswer(
          (_) async => Success([
            ClientTokenSummary(
              id: 'token',
              agentId: reason == 'token' ? previous.agentId.toUpperCase() : null,
              clientId: 'client',
              createdAt: DateTime.utc(2026),
              isRevoked: false,
              allTables: false,
              allViews: false,
              rules: const [],
            ),
          ]),
        );
      } else {
        when(() => tokens()).thenAnswer((_) async => Failure(recoveryFailure('LOOKUP')));
      }
      when(
        () => gateway.recover(withStub, agent, 'test'),
      ).thenAnswer((_) async => const Success(RecoveredAgent(token, catalog)));
      expect((await controller.confirm(previous, withStub, agent, 'test')).isSuccess(), isTrue);
      verify(() => gateway.recover(withStub, agent, 'test')).called(1);
    });
  }

  test('replaces only the selected profile, clears old authorization and connects using fresh token', () async {
    final result = await controller.confirm(previous, selection, agent, 'test');
    expect(result.isSuccess(), isTrue, reason: result.exceptionOrNull()?.toString());
    final saved = verify(() => config.saveRecoveredConfig(previous, captureAny())).captured.single as Config;
    expect(saved.agentId, agent.id);
    expect(saved.hubProfileVersion, 6);
    expect(saved.hubProfileUpdatedAt, catalog.profileUpdatedAt);
    expect(saved.cnaeCnpjCpf, agent.document);
    expect(saved.authPassword, isNull);
    expect(saved.refreshToken, isNull);
    expect(saved.authToken, isNull);
    expect(saved.databaseName, previous.databaseName);
    verifyInOrder([
      () => connection.disconnect(),
      () => sessions.deleteAllSecrets('cfg'),
      () => sessions.writeSessionTokens('cfg', token),
      () => auth.restoreToken(token, configId: 'cfg', silent: true),
      () => connection.connect(server, agent.id, configId: 'cfg', authToken: 'fresh'),
    ]);
  });

  test('refuses a second local configuration for the same target before changing server', () async {
    when(
      () => configs.getAllMetadata(),
    ).thenAnswer((_) async => Success([previous.copyWith(id: 'other', agentId: agent.id)]));
    expect((await controller.confirm(previous, selection, agent, 'test')).isError(), isTrue);
    verifyNever(() => gateway.recover(selection, agent, 'test'));
    verifyNever(() => connection.disconnect());
  });

  test('rejected recovery leaves local identity and session untouched', () async {
    when(
      () => gateway.recover(selection, agent, 'test'),
    ).thenAnswer((_) async => Failure(recoveryFailure('SESSION_ACTIVE')));
    expect((await controller.confirm(previous, selection, agent, 'test')).isError(), isTrue);
    verifyNever(() => connection.disconnect());
    verifyNever(() => sessions.deleteAllSecrets('cfg'));
    verifyNever(() => config.saveRecoveredConfig(previous, any()));
  });

  Future<void> openSelection(WidgetTester tester, {String language = 'en'}) async {
    await tester.binding.setSurfaceSize(const Size(1100, 900));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      FluentApp(
        locale: Locale(language),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Builder(
          builder: (context) => Button(
            onPressed: () {
              showDialog<bool>(
                context: context,
                builder: (_) => InstallationRecoveryDialog(controller: controller, previous: previous, server: server),
              );
            },
            child: const Text('Open'),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Open'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(EditableText).first, email);
    await tester.enterText(find.byType(EditableText).last, 'test');
    await tester.pumpAndSettle();
    await tester.tap(find.text(language == 'pt' ? 'Buscar agentes' : 'Find agents'));
    await tester.pumpAndSettle();
  }

  testWidgets('warns before possible automatic cleanup of the current provisional ID', (tester) async {
    when(() => gateway.discover(server, email, 'test')).thenAnswer((_) async => const Success(withStub));
    await openSelection(tester, language: 'pt');
    final warning = tester.widget<InlineFeedbackCard>(find.byType(InlineFeedbackCard));
    expect(warning.message, contains('cadastro provisório'));
    expect(warning.message, contains('vínculos ou dependências'));
    await tester.tap(find.text('Cancelar'));
    await tester.pumpAndSettle();
    verifyNever(() => gateway.recover(withStub, agent, 'test', provisionalAgentId: 'provisional'));
  });

  testWidgets('warns about wrong company and online agent before recovery and allows cancellation', (tester) async {
    await openSelection(tester, language: 'pt');
    final warning = tester.widget<InlineFeedbackCard>(find.byType(InlineFeedbackCard));
    expect(warning.severity, InfoBarSeverity.warning);
    expect(warning.message, contains('empresa errada'));
    expect(warning.message, contains('instalação anterior perderá o acesso'));
    expect(warning.message, contains('conectado'));
    expect(warning.message, isNot(contains('cadastro provisório')));
    expect(find.textContaining('59.261.947/0001-07'), findsOneWidget);
    expect(find.text('localhost / testdb'), findsOneWidget);
    await tester.tap(find.text('Cancelar'));
    await tester.pumpAndSettle();
    verifyNever(() => gateway.recover(selection, agent, 'test'));
  });

  testWidgets('online agent warning does not suggest disconnecting an unknown installation', (tester) async {
    when(
      () => gateway.recover(selection, agent, 'test'),
    ).thenAnswer((_) async => Failure(recoveryFailure('SESSION_ACTIVE')));
    await openSelection(tester, language: 'pt');
    await tester.ensureVisible(find.byType(RadioButton<OwnedAgent>));
    await tester.tap(find.byType(RadioButton<OwnedAgent>));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Confirmar recuperação'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Recuperação bloqueada'), findsOneWidget);
    expect(find.textContaining('suporte'), findsOneWidget);
    verifyNever(() => connection.disconnect());
  });

  testWidgets('owner must select and confirm even for a single match', (tester) async {
    await openSelection(tester);
    final confirm = find.widgetWithText(AppButton, 'Confirm recovery');
    expect(tester.widget<AppButton>(confirm).onPressed, isNull);
    await tester.tap(find.byType(RadioButton<OwnedAgent>));
    await tester.pumpAndSettle();
    verifyNever(() => gateway.recover(selection, agent, 'test'));
    await tester.tap(confirm);
    await tester.pumpAndSettle();
    verify(() => gateway.recover(selection, agent, 'test')).called(1);
    expect(find.byType(InstallationRecoveryDialog), findsNothing);
  });
}
