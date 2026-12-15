import 'package:dio/dio.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:plug_agente/application/use_cases/fetch_agent_hub_profile.dart';
import 'package:plug_agente/application/use_cases/recover_agent_installation.dart';
import 'package:plug_agente/domain/errors/failures.dart' as domain;
import 'package:plug_agente/domain/value_objects/auth_credentials.dart';
import 'package:plug_agente/infrastructure/backup/flutter_secure_storage_backup_secrets_port.dart';
import 'package:plug_agente/infrastructure/external_services/agent_hub_profile_rest_client.dart';
import 'package:plug_agente/infrastructure/external_services/auth_client.dart';
import 'package:plug_agente/infrastructure/external_services/installation_recovery_client.dart';
import 'package:plug_agente/infrastructure/stores/installation_credential_store.dart';

class _Storage extends Mock implements FlutterSecureStorage {}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const server = 'https://hub.example';
  const id = '3183a9f2-429b-46d6-a339-3580e5e5cb31';
  const email = 'owner@example.test';
  const password = 'test-pass';
  const profile = {
    'agentId': id,
    'name': 'Example LTDA',
    'tradeName': 'Example',
    'document': '59261947000107',
    'documentType': 'cnpj',
    'mobile': '65992865050',
    'email': 'a@b.com',
    'address': {
      'street': 'Av Brasil',
      'number': '130',
      'district': 'Centro',
      'postalCode': '78300096',
      'city': 'City',
      'state': 'MT',
    },
    'profileVersion': 6,
    'status': 'active',
  };
  late InstallationCredentialStore store;
  late RecoverAgentInstallation client;
  RecoverAgentInstallation createRecovery(Dio dio, InstallationCredentialStore store) => RecoverAgentInstallation(
    InstallationRecoveryClient(dio, store),
    FetchAgentHubProfile(AgentHubProfileRestClient(dio)),
  );
  late Dio dio;
  late List<String> paths;
  late Map<String, dynamic> submitted;
  late Map<String, dynamic> login;
  int? version;
  String? failure;
  var timeout = false;
  var refuseLogin = false;
  var wrongId = false;
  var brokenProfile = false;

  setUp(() {
    FlutterSecureStorage.setMockInitialValues({});
    store = InstallationCredentialStore();
    version = 0;
    failure = null;
    timeout = false;
    refuseLogin = false;
    brokenProfile = false;
    wrongId = false;
    paths = [];
    submitted = {};
    login = {};
    dio = Dio();
    dio.interceptors.add(
      InterceptorsWrapper(
        onRequest: (o, h) async {
          final path = o.uri.path;
          paths.add(path);
          void reply(Map<String, dynamic> body) =>
              h.resolve(Response<dynamic>(requestOptions: o, statusCode: 200, data: body));
          void reject(int status, String code) => h.reject(
            DioException(
              requestOptions: o,
              type: DioExceptionType.badResponse,
              response: Response<dynamic>(requestOptions: o, statusCode: status, data: {'code': code}),
            ),
          );
          switch (path) {
            case '/api/v1/auth/login':
              expect(o.data, {'email': email, 'password': password});
              reply({'accessToken': 'owner'});
            case '/api/v1/me/agents':
              expect(o.headers['Authorization'], 'Bearer owner');
              reply({
                'agents': [
                  {...profile, 'installationVersion': ?version},
                  {...profile, 'installationVersion': 0, 'status': 'inactive'},
                ],
              });
            case '/api/v1/agents/catalog/$id':
              reply({
                'agent': brokenProfile ? <String, dynamic>{} : {...profile, if (wrongId) 'agentId': 'wrong'},
              });
            case '/api/v1/agents/$id/recover-installation':
              submitted = Map<String, dynamic>.from(o.data as Map);
              final stored = (await store.read(server, id, pending: true)).getOrThrow().value!;
              expect(stored.secret, submitted['installationSecret']);
              expect(o.followRedirects, isFalse);
              expect(o.headers['Authorization'], 'Bearer owner');
              expect(submitted['expectedInstallationVersion'], version);
              if (failure != null) {
                reject(failure == 'FORBIDDEN' ? 403 : 409, failure!);
                return;
              }
              version = version! + 1;
              if (timeout) {
                h.reject(DioException(requestOptions: o, type: DioExceptionType.receiveTimeout));
                return;
              }
              reply({'agentId': id, 'installationVersion': version, 'installationId': stored.id});
            case '/api/v1/auth/agent-login':
              login = Map<String, dynamic>.from(o.data as Map);
              if (refuseLogin) {
                reject(403, 'FORBIDDEN');
                return;
              }
              reply({'accessToken': 'fresh', 'refreshToken': 'refresh'});
            default:
              reject(404, 'ROUTE_NOT_FOUND');
          }
        },
      ),
    );
    client = createRecovery(dio, store);
  });

  tearDown(() => dio.close());

  Future<void> runRecovery({String? error}) async {
    final selection = (await client.discover(server, email, password)).getOrThrow();
    final result = await client.recover(selection, selection.agents.single, password);
    if (error != null) {
      expect((result.exceptionOrNull()! as domain.Failure).context['code'], error);
    } else {
      expect(result.getOrThrow().catalog.profileVersion, 6);
      expect(result.getOrThrow().token.token, 'fresh');
    }
  }

  test('stages a random proof before POST and binds future login only to this hub and ID', () async {
    await runRecovery();
    expect(submitted['installationId'], matches(RegExp(r'^[a-f0-9-]{36}$')));
    expect(submitted['installationSecret'], matches(RegExp(r'^[a-f0-9]{64}$')));
    expect(login['installationSecret'], submitted['installationSecret']);
    final auth = AuthClient(dio, installations: store);
    AuthCredentials credentials(String agent) => AuthCredentials(username: email, password: password, agentId: agent);
    await auth.login('wss://hub.example/agents', credentials(id));
    expect(login['installationId'], submitted['installationId']);
    await auth.login(server, credentials('different'));
    expect(login.containsKey('installationSecret'), isFalse);
    await auth.login('https://another.example', credentials(id));
    expect(login.containsKey('installationSecret'), isFalse);
    expect((await FlutterSecureStorageBackupSecretsPort().readBackupEligibleEntries()).getOrThrow(), isEmpty);
  });

  for (final reason in ['SESSION_ACTIVE', 'INSTALLATION_CHANGED', 'FORBIDDEN']) {
    test('does not activate or log in on $reason', () async {
      failure = reason;
      await runRecovery(error: reason);
      expect(login, isEmpty);
      expect((await store.read(server, id)).getOrThrow().value, isNull);
    });
  }

  test('resumes lost reply after restart using version and login without a second rotation', () async {
    timeout = true;
    refuseLogin = true;
    await runRecovery(error: 'VERIFY');
    expect((await store.read(server, id)).getOrThrow().value, isNull);
    refuseLogin = false;
    client = createRecovery(dio, InstallationCredentialStore());
    await runRecovery();
    expect(paths.where((p) => p.endsWith('/recover-installation')), hasLength(1));
    expect(login['installationSecret'], submitted['installationSecret']);
    expect((await store.read(server, id)).getOrThrow().value!.version, 1);
  });

  test('validates lost reply by fresh list and proof before accepting', () async {
    timeout = true;
    await runRecovery();
    expect(paths.where((p) => p.endsWith('/me/agents')), hasLength(2));
    expect(paths.where((p) => p.endsWith('/recover-installation')), hasLength(1));
  });

  test('old hub without installationVersion is not eligible', () async {
    version = null;
    final result = await client.discover(server, email, password);
    expect((result.exceptionOrNull()! as domain.Failure).context['code'], 'UNAVAILABLE');
    expect(submitted, isEmpty);
  });

  test('rejects non-local HTTP before sending credentials', () async {
    expect((await client.discover('http://hub.example', email, password)).isError(), isTrue);
    expect(paths, isEmpty);
  });

  test('wrong catalog identity blocks rotation even for a matching document', () async {
    wrongId = true;
    await runRecovery(error: 'PROFILE');
    expect(submitted, isEmpty);
  });

  test('definitive concurrent rotation rejection never leaves a stale pending installation', () async {
    failure = 'INSTALLATION_CHANGED';
    await runRecovery(error: failure);
    expect((await store.read(server, id, pending: true)).getOrThrow().value, isNull);
  });

  test('invalid catalog blocks rotation', () async {
    brokenProfile = true;
    await runRecovery(error: 'PROFILE');
    expect(submitted, isEmpty);
  });

  test('secure storage error prevents POST', () async {
    final storage = _Storage();
    when(() => storage.read(key: any(named: 'key'))).thenThrow(Exception('unavailable'));
    client = createRecovery(dio, InstallationCredentialStore(storage: storage));
    await runRecovery(error: 'STORAGE');
    expect(submitted, isEmpty);
  });
}
