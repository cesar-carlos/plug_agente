import 'dart:async';

import 'package:fluent_ui/fluent_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:plug_agente/application/use_cases/guarded_query_diagnostics.dart';
import 'package:plug_agente/core/config/feature_flags.dart';
import 'package:plug_agente/core/di/service_locator.dart';
import 'package:plug_agente/core/settings/app_settings_store.dart';
import 'package:plug_agente/domain/entities/config.dart';
import 'package:plug_agente/domain/protocol/protocol.dart';
import 'package:plug_agente/domain/repositories/guarded_reader_store.dart';
import 'package:plug_agente/domain/repositories/i_odbc_credential_secret_store.dart';
import 'package:plug_agente/domain/repositories/i_query_config_source.dart';
import 'package:plug_agente/domain/repositories/i_rpc_request_dispatcher.dart';
import 'package:plug_agente/domain/repositories/i_rpc_stream_emitter.dart';
import 'package:plug_agente/domain/repositories/i_transport_client.dart';
import 'package:plug_agente/domain/value_objects/database_driver.dart';
import 'package:plug_agente/domain/value_objects/odbc_credential_secrets.dart';
import 'package:plug_agente/l10n/app_localizations.dart';
import 'package:plug_agente/presentation/pages/config/widgets/guarded_query_section.dart';
import 'package:plug_agente/presentation/pages/database_settings_page.dart';
import 'package:plug_agente/presentation/providers/auth_provider.dart';
import 'package:plug_agente/presentation/providers/config_provider.dart';
import 'package:plug_agente/presentation/providers/connection_provider.dart';
import 'package:provider/provider.dart';
import 'package:result_dart/result_dart.dart';

class _Config extends Mock with ChangeNotifier implements ConfigProvider {}

class _Auth extends Mock with ChangeNotifier implements AuthProvider {}

class _Connection extends Mock with ChangeNotifier implements ConnectionProvider {}

class _Vault extends Fake implements IOdbcCredentialSecretStore {
  final values = <String, OdbcCredentialSecrets>{};
  @override
  bool get isAvailable => true;
  @override
  Future<void> saveSecrets(String id, OdbcCredentialSecrets secrets) async {
    values[id] = secrets;
  }

  @override
  Future<OdbcCredentialSecrets> readSecrets(String id) async => values[id] ?? const OdbcCredentialSecrets();
  @override
  Future<void> deleteSecrets(String id) async {
    values.remove(id);
  }
}

class _Source extends Fake implements IQueryConfigSource {
  _Source(this.config);
  Config config;
  @override
  Future<Result<Config>> resolveActiveConfig() async => Success(config);
}

class _Session extends Fake implements ITransportClient, GuardedQuerySession {
  @override
  bool isConnected = true;
  @override
  String agentId = 'agent';
  @override
  ProtocolConfig? guardedQueryProtocol = const ProtocolConfig(
    protocol: 'jsonrpc-v2',
    encoding: 'json',
    compression: 'none',
    negotiatedExtensions: {'sqlDescribeQuery': 1, 'sqlReadOnly': 1},
  );
}

class _Dispatcher extends Fake implements IRpcRequestDispatcher {
  final calls = <RpcRequest>[];
  Object? result;
  Completer<void>? pending;

  @override
  Future<RpcResponse> dispatch(
    RpcRequest request,
    String agentId, {
    String? clientToken,
    IRpcStreamEmitter? streamEmitter,
    TransportLimits? limits,
    Map<String, dynamic> negotiatedExtensions = const {},
  }) async {
    calls.add(request);
    expect(agentId, 'agent');
    expect(clientToken, 'temporary');
    expect(limits, isNotNull);
    expect(negotiatedExtensions['sqlReadOnly'], 1);
    await pending?.future;
    if (result == null) throw Exception('temporary');
    return RpcResponse.success(id: request.id, result: result);
  }
}

class _BrokenStore extends InMemoryAppSettingsStore {
  @override
  Future<void> setBool(String key, bool value) async {
    await super.setBool(key, value);
    throw Exception('disk');
  }
}

void main() {
  final sql = Config(
    id: 'config',
    agentId: 'agent',
    driverName: 'SQL Server',
    odbcDriverName: 'ODBC',
    connectionString: '',
    username: 'user',
    databaseName: 'fixture',
    host: 'example.test',
    port: 1433,
    createdAt: DateTime.utc(2026),
    updatedAt: DateTime.utc(2026),
  );
  final pg = sql.copyWith(driverName: 'PostgreSQL', port: 5432);
  final anywhere = sql.copyWith(driverName: 'SQL Anywhere');
  const description = {
    'contractVersion': 1,
    'column_metadata': [
      {'name': 'id', 'ordinal': 1, 'native_type': 'int'},
    ],
  };
  const read = {
    'rows': [
      {'plug_probe': 1},
    ],
    'row_count': 1,
    'truncated': false,
  };
  late _Session session;
  late _Dispatcher dispatcher;
  late _Source source;
  late InMemoryAppSettingsStore store;
  late GuardedQueryDiagnostics diagnostics;

  setUp(() {
    store = InMemoryAppSettingsStore();
    session = _Session();
    dispatcher = _Dispatcher();
    source = _Source(sql);
    diagnostics = GuardedQueryDiagnostics(FeatureFlags(store), source, session, dispatcher);
  });

  Future<void> show(WidgetTester tester, Config selected) async {
    await tester.pumpWidget(
      FluentApp(
        locale: const Locale('pt'),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: GuardedQuerySection(selected: selected, diagnostics: diagnostics),
      ),
    );
    await tester.pumpAndSettle();
  }

  Future<void> tap(WidgetTester tester, Finder finder) async {
    await tester.ensureVisible(finder);
    await tester.tap(finder);
    await tester.pumpAndSettle();
  }

  final toggles = find.byType(ToggleSwitch);
  final fields = find.byType(TextBox);

  Future<void> fill(WidgetTester tester, String table) async {
    await tester.enterText(fields.first, table);
    await tester.enterText(fields.last, 'temporary');
    await tester.pump();
  }

  testWidgets('opens the protected tab on the database settings page with the selected driver', (tester) async {
    final config = _Config();
    final connection = _Connection();
    final auth = _Auth();
    when(() => config.isLoading).thenReturn(false);
    when(() => config.error).thenReturn('');
    when(() => config.currentConfig).thenReturn(pg);
    when(() => connection.status).thenReturn(ConnectionStatus.disconnected);
    when(() => connection.isCheckingDriver).thenReturn(false);
    when(() => connection.isDbConnected).thenReturn(false);
    when(() => auth.status).thenReturn(AuthStatus.unauthenticated);
    when(() => auth.error).thenReturn('');
    getIt.registerSingleton<GuardedQueryDiagnostics>(diagnostics);
    addTearDown(() => getIt.unregister<GuardedQueryDiagnostics>());
    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider<ConfigProvider>.value(value: config),
          ChangeNotifierProvider<ConnectionProvider>.value(value: connection),
          ChangeNotifierProvider<AuthProvider>.value(value: auth),
        ],
        child: const FluentApp(
          locale: Locale('pt'),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: DatabaseSettingsPage(),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tap(tester, find.text('SQL protegido'));
    expect(find.text('PostgreSQL · fixture'), findsOneWidget);
    expect(tester.widget<ToggleSwitch>(toggles.last).onChanged, isNotNull);
    expect(tester.widget<ToggleSwitch>(toggles.first).onChanged, isNotNull);
    expect(find.textContaining('psqlODBC Unicode'), findsOneWidget);
  });

  testWidgets('describes only the selected SQL Server table and forgets token', (tester) async {
    await tester.binding.setSurfaceSize(const Size(460, 560));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await show(tester, sql);
    expect(find.text('Compatível com SQL Server'), findsOneWidget);
    expect(tester.widget<ToggleSwitch>(toggles.last).onChanged, isNotNull);
    expect(fields, findsNothing);
    await tap(tester, toggles.first);
    expect(FeatureFlags(store).enableSqlDescribeQuery, isTrue);
    expect(FeatureFlags(store).enableSqlReadOnly, isFalse);
    expect(FeatureFlags(store).enableSqlOperations, isFalse);
    expect(tester.widget<TextBox>(fields.last).obscureText, isTrue);
    dispatcher.result = description;
    await fill(tester, 'dbo.orders');
    await tap(tester, find.text('Testar descrição'));
    final call = dispatcher.calls.single;
    expect(call.method, 'sql.describeQuery');
    expect(call.id, isNotNull);
    expect(call.params, {
      'sql': 'SELECT * FROM dbo.orders',
      'database': 'fixture',
      'client_token': 'temporary',
      'contractVersion': 1,
    });
    expect(find.text('id · int'), findsOneWidget);
    expect(tester.widget<TextBox>(fields.last).controller!.text, isEmpty);
    expect(store.getKeys(), {'feature_enable_sql_describe_query'});
    await show(tester, anywhere);
    expect(find.text('id · int'), findsNothing);
    expect(fields, findsNothing);
    expect(FeatureFlags(store).guardedFor(DatabaseDriver.sqlAnywhere, describe: true), isFalse);
    await tap(tester, toggles.first);
    expect(FeatureFlags(store).guardedFor(DatabaseDriver.sqlAnywhere, describe: true), isTrue);
    await tap(tester, toggles.first);
    expect(FeatureFlags(store).guardedFor(DatabaseDriver.sqlServer, describe: true), isTrue);
    expect(FeatureFlags(store).guardedFor(DatabaseDriver.sqlAnywhere, describe: true), isFalse);
    expect(tester.widget<ToggleSwitch>(toggles.first).onChanged, isNotNull);
    expect(tester.widget<ToggleSwitch>(toggles.last).onChanged, isNotNull);
  });

  test('reader vault rejects privileged accounts, attribute injection and target drift', () async {
    final vault = _Vault();
    final readers = GuardedReaderStore(vault);
    for (final user in ['user', 'DBA', 'sa', 'dbo', 'SYS', 'x;UID=other']) {
      expect((await readers.save(anywhere, user, 'secret')).isError(), isTrue);
    }
    expect((await readers.save(anywhere, 'reader', 'bad;DBN=other')).isError(), isTrue);
    expect(vault.values, isEmpty);
    expect((await readers.save(anywhere, 'reader', 'secret')).isSuccess(), isTrue);
    expect((await readers.resolve(anywhere)).getOrThrow().username, 'reader');
    for (final changed in [
      pg,
      sql,
      anywhere.copyWith(host: 'other'),
      anywhere.copyWith(serverUrl: 'different'),
      anywhere.copyWith(databaseName: 'other'),
      anywhere.copyWith(agentId: 'different'),
    ]) {
      expect((await readers.resolve(changed)).isError(), isTrue);
    }
    expect((await readers.remove(anywhere)).isSuccess(), isTrue);
    expect((await readers.resolve(anywhere)).isError(), isTrue);
  });
  for (final config in [sql, anywhere]) {
    testWidgets('both operations on ${config.driverName} share only the table and require a separate reader', (
      tester,
    ) async {
      await tester.binding.setSurfaceSize(const Size(460, 560));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final vault = _Vault();
      source.config = config;
      diagnostics = GuardedQueryDiagnostics(
        FeatureFlags(store),
        source,
        session,
        dispatcher,
        readers: GuardedReaderStore(vault),
      );
      await show(tester, config);
      await tap(tester, toggles.first);
      await tap(tester, toggles.last);
      expect(fields, findsNWidgets(4));
      expect(tester.widget<TextBox>(fields.at(1)).obscureText, isTrue);
      Future<void> probe(String title) async {
        await tester.enterText(fields.at(2), 'app.orders');
        await tester.enterText(fields.last, 'temporary');
        await tap(tester, find.text(title));
      }

      await probe('Testar leitura');
      expect(dispatcher.calls, isEmpty);
      await tester.enterText(fields.first, 'reader');
      await tester.enterText(fields.at(1), 'local-secret');
      await tap(tester, find.text('Salvar conta'));
      expect(tester.widget<TextBox>(fields.at(1)).controller!.text, isEmpty);
      expect(vault.values, hasLength(1));
      dispatcher.result = read;
      await probe('Testar leitura');
      expect((dispatcher.calls.single.params as Map)['sql'], 'SELECT TOP 1 1 AS plug_probe FROM app.orders');
      expect(find.textContaining('Rollback concluído'), findsOneWidget);
      dispatcher.result = description;
      await probe('Testar descrição');
      expect((dispatcher.calls.last.params as Map)['sql'], 'SELECT * FROM app.orders');
      expect(dispatcher.calls.last.params.toString(), isNot(contains('local-secret')));
      expect(store.getKeys().length, 2);
      await tap(tester, find.text('Remover conta'));
      expect(vault.values, isEmpty);
    });
  }

  testWidgets('PostgreSQL requires a fresh opt-in and describes using the authorized metadata probe', (tester) async {
    const key = 'feature_enable_sql_describe_query_postgreSQL';
    await store.setBool(key, true);
    source.config = pg;
    await show(tester, pg);
    final flags = FeatureFlags(store);
    expect(flags.enableSqlDescribeQuery, isFalse);
    expect(flags.guardedFor(DatabaseDriver.postgreSQL, describe: true), isFalse);
    expect(
      (await diagnostics.run(GuardedFeature.describe, pg, table: 'public.fixture', token: 'local')).isError(),
      isTrue,
    );
    expect(dispatcher.calls, isEmpty);
    expect(tester.widget<ToggleSwitch>(toggles.first).checked, isFalse);
    expect(find.text('Testar descrição'), findsNothing);
    await tap(tester, toggles.first);
    expect(FeatureFlags(store).guardedFor(DatabaseDriver.postgreSQL, describe: true), isTrue);
    expect(flags.enableSqlDescribeQuery, isTrue);
    expect(flags.guardedFor(DatabaseDriver.sqlServer, describe: true), isFalse);
    expect(flags.enableSqlReadOnly, isFalse);
    expect(flags.enableSqlOperations, isFalse);
    dispatcher.result = const {
      'contractVersion': 1,
      'column_metadata': [
        {'name': 'item', 'ordinal': 1, 'type_system': 'odbc', 'odbc_type': 4},
      ],
    };
    await fill(tester, 'public.fixture');
    await tap(tester, find.text('Testar descrição'));
    expect(dispatcher.calls.single.method, 'sql.describeQuery');
    expect(dispatcher.calls.single.params, {
      'sql': 'SELECT * FROM public.fixture',
      'database': 'fixture',
      'client_token': 'temporary',
      'contractVersion': 1,
    });
    expect(find.text('item · ODBC 4'), findsOneWidget);
    expect(tester.widget<TextBox>(fields.last).controller!.text, isEmpty);
    await tap(tester, toggles.first);
    expect(flags.enableSqlDescribeQuery, isFalse);
    expect(store.getBool(key), isTrue);
  });

  testWidgets('PostgreSQL uses bounded read without business rows', (tester) async {
    source.config = pg;
    await show(tester, pg);
    expect(tester.widget<ToggleSwitch>(toggles.first).onChanged, isNotNull);
    await tap(tester, toggles.last);
    await fill(tester, 'public.orders');
    dispatcher.result = read;
    await tap(tester, find.text('Testar leitura'));
    expect(find.textContaining('Rollback concluído'), findsOneWidget);
    final call = dispatcher.calls.single;
    expect(call.method, 'sql.execute');
    expect(call.params, {
      'sql': 'SELECT 1 AS plug_probe FROM public.orders LIMIT 1',
      'database': 'fixture',
      'client_token': 'temporary',
      'options': {'read_only': true, 'max_rows': 1},
    });
    expect(tester.takeException(), isNull);
  });

  testWidgets('invalid input and unavailable handshake never call the dispatcher', (tester) async {
    await show(tester, sql);
    await tap(tester, toggles.first);
    await fill(tester, 'dbo.orders JOIN x');
    await tap(tester, find.text('Testar descrição'));
    expect(find.textContaining('sem aspas'), findsOneWidget);
    session.guardedQueryProtocol = null;
    await fill(tester, 'dbo.orders');
    await tap(tester, find.text('Testar descrição'));
    expect(find.textContaining('não negociado'), findsOneWidget);
    expect(dispatcher.calls, isEmpty);
  });

  testWidgets('failed save restores disabled preference and reports it', (tester) async {
    store = _BrokenStore();
    diagnostics = GuardedQueryDiagnostics(FeatureFlags(store), source, session, dispatcher);
    await show(tester, pg);
    await tap(tester, toggles.last);
    expect(find.textContaining('Não foi possível salvar'), findsOneWidget);
    expect(store.getKeys(), isEmpty);
    expect(fields, findsNothing);
  });

  testWidgets('never shows stale success when changing target during a probe', (tester) async {
    await show(tester, sql);
    await tap(tester, toggles.first);
    await fill(tester, 'dbo.orders');
    dispatcher.result = description;
    dispatcher.pending = Completer<void>();
    final button = find.text('Testar descrição');
    await tester.ensureVisible(button);
    await tester.tap(button);
    await tester.pump();
    expect(tester.widget<ToggleSwitch>(toggles.first).onChanged, isNull);
    await tester.pumpWidget(
      FluentApp(
        locale: const Locale('pt'),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: GuardedQuerySection(selected: anywhere, diagnostics: diagnostics),
      ),
    );
    dispatcher.pending!.complete();
    await tester.pumpAndSettle();
    expect(find.text('id · int'), findsNothing);
    expect(dispatcher.calls, hasLength(1));
  });

  test('wrong driver, changed configuration and mismatched sessions are blocked', () async {
    const feature = GuardedFeature.describe;
    expect((await diagnostics.save(feature, sql.copyWith(driverName: 'unknown'), true)).isError(), isTrue);
    await diagnostics.save(feature, sql, true);
    Future<Result<GuardedProbe>> run(Config selected) =>
        diagnostics.run(feature, selected, table: 'dbo.orders', token: 'temporary');
    for (final target in [
      pg,
      anywhere,
      sql.copyWith(host: 'other'),
      sql.copyWith(agentId: 'other'),
      sql.copyWith(databaseName: 'other'),
      sql.copyWith(password: 'changed'),
    ]) {
      expect((await run(target)).isError(), isTrue);
    }
    session.agentId = 'different';
    expect((await run(sql)).isError(), isTrue);
    session.agentId = 'agent';
    session.isConnected = false;
    expect((await run(sql)).isError(), isTrue);
    expect(dispatcher.calls, isEmpty);
  });

  test('failed or malformed results are never retried or exposed', () async {
    await diagnostics.save(GuardedFeature.describe, sql, true);
    await diagnostics.save(GuardedFeature.readOnly, pg, true);
    for (final result in [
      null,
      {...description, 'rows': <Object>[]},
      {...description, 'contractVersion': 2},
    ]) {
      dispatcher.result = result;
      final response = await diagnostics.run(GuardedFeature.describe, sql, table: 'dbo.orders', token: 'temporary');
      expect(response.isError(), isTrue);
      expect(response.exceptionOrNull().toString(), isNot(contains('temporary')));
    }
    source.config = pg;
    dispatcher.result = {...read, 'affected_rows': 1};
    final response = await diagnostics.run(GuardedFeature.readOnly, pg, table: 'public.orders', token: 'temporary');
    expect(response.isError(), isTrue);
    expect(dispatcher.calls, hasLength(4));
  });
}
