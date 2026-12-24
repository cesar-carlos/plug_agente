import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:plug_agente/application/use_cases/fetch_agent_hub_profile.dart';
import 'package:plug_agente/application/use_cases/recover_agent_installation.dart';
import 'package:plug_agente/domain/errors/failures.dart' as domain;
import 'package:plug_agente/domain/protocol/protocol_capabilities.dart';
import 'package:plug_agente/domain/value_objects/auth_credentials.dart';
import 'package:plug_agente/infrastructure/codecs/payload_frame.dart';
import 'package:plug_agente/infrastructure/codecs/transport_pipeline.dart';
import 'package:plug_agente/infrastructure/datasources/socket_data_source.dart';
import 'package:plug_agente/infrastructure/external_services/agent_hub_profile_rest_client.dart';
import 'package:plug_agente/infrastructure/external_services/auth_client.dart';
import 'package:plug_agente/infrastructure/external_services/installation_recovery_client.dart';
import 'package:plug_agente/infrastructure/stores/installation_credential_store.dart';
import 'package:socket_io_client/socket_io_client.dart' as io;
import 'package:uuid/uuid.dart';

import '../helpers/e2e_env.dart';

const _timeout = Duration(seconds: 10);

final class _SessionActive implements Exception {}

Future<Map<String, dynamic>> _decode(Object? data) async {
  final frame = PayloadFrame.fromJson(data! as Map<String, dynamic>);
  final pipeline = TransportPipeline(encoding: frame.enc, compression: frame.cmp);
  return (await pipeline.receiveProcessAsync(frame)).getOrThrow() as Map<String, dynamic>;
}

Future<io.Socket> _register(String url, String id, String token, {required bool expectProfilePull}) async {
  final socket = SocketDataSource().createSocket(url, authToken: token);
  addTearDown(socket.dispose);
  final pipeline = TransportPipeline(encoding: 'json', compression: 'none');
  Future<void> emit(String event, Map<String, dynamic> body) async {
    final frame = (await pipeline.prepareSendAsync(body, metricEventName: event)).getOrThrow();
    socket.emit(event, frame.toSocketPayload());
  }

  final registered = Completer<Object?>();
  final profile = Completer<Object?>();
  void reject(String event) {
    if (!registered.isCompleted) registered.completeError(StateError(event));
  }

  socket
    ..once('connect_error', (_) => reject('Socket connection failed'))
    ..once('agent:register_error', (dynamic error) {
      if (registered.isCompleted) return;
      if (error case {'reason': 'session_active'}) {
        socket.disconnect();
        registered.completeError(_SessionActive());
      } else {
        reject('Registration refused');
      }
    })
    ..once('agent:capabilities', (dynamic data) {
      if (!registered.isCompleted) registered.complete(data);
    })
    ..once('rpc:request', profile.complete)
    ..once('connect', (_) async {
      await emit('agent:register', {
        'agentId': id,
        'timestamp': DateTime.now().toUtc().toIso8601String(),
        'capabilities': ProtocolCapabilities.defaultCapabilities().toJson(),
      });
    })
    ..connect();
  final offer = await _decode(await registered.future.timeout(_timeout));
  final peer = ProtocolCapabilities.fromJson(offer['capabilities'] as Map<String, dynamic>);
  expect(peer.extensions['protocolReadyAck'], isTrue);
  await emit('agent:ready', {
    'agent_id': id,
    'timestamp': DateTime.now().toUtc().toIso8601String(),
    'protocol': 'jsonrpc-v2',
  });
  if (expectProfilePull) {
    final request = await _decode(await profile.future.timeout(_timeout));
    expect(request['method'], 'agent.getProfile');
    await emit('rpc:response', {
      'jsonrpc': '2.0',
      'id': request['id'],
      'error': {'code': -32602, 'message': 'Incomplete profile'},
    });
  }
  return socket;
}

Future<io.Socket> _reconnectProvisional(String url, String id, String token) async {
  // The previous socket disconnects locally before PostgreSQL releases its lease.
  for (final delay in const [Duration(milliseconds: 150), Duration(milliseconds: 500)]) {
    try {
      return await _register(url, id, token, expectProfilePull: true);
    } on _SessionActive {
      await Future<void>.delayed(delay);
    }
  }
  return _register(url, id, token, expectProfilePull: true);
}

Future<void> _verifyRetirement(Dio dio, String ownerToken, String id, String original, int version) async {
  final deadline = Stopwatch()..start();
  while (deadline.elapsed < _timeout) {
    final response = await dio.get<Map<String, dynamic>>(
      '/api/v1/me/agents',
      options: Options(headers: {'Authorization': 'Bearer $ownerToken'}),
    );
    final rows = (response.data!['agents'] as List).cast<Map<String, dynamic>>();
    final recovered = rows.singleWhere((row) => row['agentId'] == original);
    expect(recovered['installationVersion'], version + 1);
    if (!rows.any((row) => row['agentId'] == id)) return;
    await Future<void>.delayed(const Duration(milliseconds: 250));
  }
  fail('Original recovered but provisional ID still listed after profile sync and refresh.');
}

void main() async {
  await E2EEnv.load();
  final fixture = E2EEnv.get('E2E_HUB_RECOVERY_FIXTURE');
  final enabled = E2EEnv.get('RUN_LIVE_HUB_RECOVERY_TESTS') == 'true';
  test(
    'retires only the provisional ID after automatic profile sync and refreshed registration',
    () async {
      final data = jsonDecode(await File(fixture!).readAsString()) as Map<String, dynamic>;
      final url = data['url'] as String;
      final owner = data['email'] as String;
      final password = data['password'] as String;
      final original = data['agentId'] as String;
      final document = data['document'] as String;
      final uri = Uri.parse(url);
      if (uri.scheme != 'http' ||
          uri.host != '127.0.0.1' ||
          !uri.hasPort ||
          uri.origin != url ||
          !owner.endsWith('.test')) {
        fail('Use a disposable loopback hub and a synthetic .test account.');
      }
      FlutterSecureStorage.setMockInitialValues({});
      final store = InstallationCredentialStore();
      final dio = Dio(
        BaseOptions(baseUrl: url, followRedirects: false, connectTimeout: _timeout, receiveTimeout: _timeout),
      );
      addTearDown(() => dio.close(force: true));
      final auth = AuthClient(dio, installations: store);
      final catalog = AgentHubProfileRestClient(dio);
      final recovery = RecoverAgentInstallation(InstallationRecoveryClient(dio, store), FetchAgentHubProfile(catalog));
      final id = const Uuid().v4();
      final credentials = AuthCredentials(username: owner, password: password, agentId: id);
      final first = (await auth.login(url, credentials)).getOrThrow();
      final initial = await _register(url, id, first.token, expectProfilePull: true);
      initial.disconnect();
      final refreshed = (await auth.refreshToken(url, first.refreshToken)).getOrThrow();
      final provisional = await _reconnectProvisional(url, id, refreshed.token);
      final conflict = await catalog.patchProfile(
        serverUrl: url,
        agentId: id,
        accessToken: refreshed.token,
        body: {
          'name': 'Test registration',
          'document': document,
          'documentType': 'cnpj',
          'expectedProfileVersion': 0,
        },
        idempotencyKey: const Uuid().v4(),
      );
      expect(conflict.exceptionOrNull(), isA<domain.ValidationFailure>());
      final error = conflict.exceptionOrNull()! as domain.ValidationFailure;
      expect(error.context['code'], 'AGENT_DOCUMENT_CONFLICT');
      final selection = (await recovery.discover(url, owner, password)).getOrThrow();
      expect(selection.provisionalIds, contains(id));
      final target = selection.agents.singleWhere((a) => a.id == original && a.document == document);
      expect(target.version, 0, reason: 'A fresh original ID is required for each run.');
      final recovered = (await recovery.recover(selection, target, password, provisionalAgentId: id)).getOrThrow();
      provisional.disconnect();
      final active = await _register(url, original, recovered.token.token, expectProfilePull: false);
      await _verifyRetirement(dio, selection.ownerToken, id, original, target.version);
      expect(active.connected, isTrue);
      final rejected = await auth.refreshToken(url, refreshed.refreshToken);
      expect(rejected.exceptionOrNull(), isA<domain.ValidationFailure>());
      final restarted = AuthClient(dio, installations: InstallationCredentialStore());
      final login = await restarted.login(
        url,
        AuthCredentials(username: owner, password: password, agentId: original),
      );
      expect(login.isSuccess(), isTrue, reason: 'The original ID must accept its persisted installation credential.');
    },
    skip: enabled && fixture != null && fixture.isNotEmpty
        ? null
        : 'Set RUN_LIVE_HUB_RECOVERY_TESTS=true and E2E_HUB_RECOVERY_FIXTURE for a disposable PostgreSQL hub.',
    tags: const ['live'],
    timeout: const Timeout(Duration(seconds: 60)),
  );
}
