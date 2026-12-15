import 'package:dio/dio.dart';
import 'package:plug_agente/application/use_cases/fetch_agent_hub_profile.dart';
import 'package:plug_agente/application/use_cases/recover_agent_installation.dart';
import 'package:plug_agente/core/utils/url_utils.dart';
import 'package:plug_agente/domain/value_objects/auth_credentials.dart';
import 'package:plug_agente/infrastructure/external_services/agent_hub_profile_rest_client.dart';
import 'package:plug_agente/infrastructure/external_services/auth_client.dart';
import 'package:plug_agente/infrastructure/stores/installation_credential_store.dart';
import 'package:result_dart/result_dart.dart';

class InstallationRecoveryClient implements InstallationRecoveryGateway {
  InstallationRecoveryClient(this._dio, this._store)
    : _auth = AuthClient(_dio),
      _fetch = FetchAgentHubProfile(AgentHubProfileRestClient(_dio));

  final Dio _dio;
  final InstallationCredentialStore _store;
  final AuthClient _auth;
  final FetchAgentHubProfile _fetch;
  bool _busy = false;

  static final _uuid = RegExp(r'^[a-fA-F0-9]{8}-(?:[a-fA-F0-9]{4}-){3}[a-fA-F0-9]{12}$');

  Options _options(String token) => Options(followRedirects: false, headers: {'Authorization': 'Bearer $token'});

  @override
  Future<Result<RecoverySelection>> discover(String server, String username, String password) async {
    final base = normalizeServerUrl(hubHttpBaseUrl(server));
    final uri = Uri.tryParse(base);
    if (uri == null ||
        uri.host.isEmpty ||
        uri.userInfo.isNotEmpty ||
        uri.hasQuery ||
        uri.hasFragment ||
        !(uri.scheme == 'https' ||
            uri.scheme == 'http' && const {'localhost', '127.0.0.1', '::1'}.contains(uri.host))) {
      return Failure(recoveryFailure('URL'));
    }
    try {
      final login = await _dio.post<dynamic>(
        '$base/api/v1/auth/login',
        data: {
          if (username.contains('@')) 'email': username.trim() else 'username': username.trim(),
          'password': password,
        },
        options: Options(followRedirects: false),
      );
      final body = login.data;
      if (login.statusCode != 200 || body is! Map || body['accessToken'] is! String) {
        return Failure(recoveryFailure('FORBIDDEN'));
      }
      final token = body['accessToken'] as String;
      if (token.trim().isEmpty) return Failure(recoveryFailure('FORBIDDEN'));
      final agents = await _list(base, token);
      if (agents.isError()) return Failure(agents.exceptionOrNull()!);
      return Success(RecoverySelection(base, username.trim(), token, agents.getOrThrow()));
    } on DioException catch (e) {
      return Failure(recoveryFailure(_errorCode(e)));
    }
  }

  Future<Result<List<OwnedAgent>>> _list(String base, String token) async {
    final response = await _dio.get<dynamic>('$base/api/v1/me/agents', options: _options(token));
    final body = response.data;
    if (response.statusCode != 200 || body is! Map || body['agents'] is! List) {
      return Failure(recoveryFailure('UNAVAILABLE'));
    }
    final agents = <OwnedAgent>[];
    for (final row in body['agents'] as List) {
      if (row is! Map) return Failure(recoveryFailure('UNAVAILABLE'));
      final version = row['installationVersion'];
      if (version is! int || version < 0) return Failure(recoveryFailure('UNAVAILABLE'));
      if (row case {
        'status': 'active',
        'agentId': final String id,
        'name': final String name,
        'document': final String doc,
      } when _uuid.hasMatch(id) && doc.isNotEmpty) {
        agents.add(OwnedAgent(id, name, doc.replaceAll(RegExp(r'\D'), ''), version));
      }
    }
    return Success(List.unmodifiable(agents));
  }

  @override
  Future<Result<RecoveredAgent>> recover(RecoverySelection selection, OwnedAgent agent, String password) async {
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
      final current = await _store.read(server, id);
      if (current.isError()) return Failure(current.exceptionOrNull()!);
      final pending = await _store.read(server, id, pending: true);
      if (pending.isError()) return Failure(pending.exceptionOrNull()!);
      final active = current.getOrThrow().value;
      final staged = pending.getOrThrow().value;
      final credentials = AuthCredentials(username: selection.username, password: password, agentId: id);
      InstallationCredential proof;
      if (active != null && active.version == agent.version) {
        proof = active;
      } else if (staged != null && staged.version == agent.version) {
        // Resume after a crash or lost response. Verify possession via login only.
        proof = staged;
      } else {
        final prepared = await _store.prepare(server, id, agent.version + 1);
        if (prepared.isError()) return Failure(prepared.exceptionOrNull()!);
        proof = prepared.getOrThrow();
        final accepted = await _confirm(selection, agent, password, proof);
        if (accepted.isError()) return Failure(accepted.exceptionOrNull()!);
      }
      final session = await _auth.loginWithInstallation(server, credentials, proof);
      if (session.isError()) return Failure(recoveryFailure('VERIFY'));
      if (!identical(active, proof)) {
        final stored = await _store.activate(server, id, proof);
        if (stored.isError()) return Failure(stored.exceptionOrNull()!);
      }
      final token = session.getOrThrow();
      final latest = await _fetch(serverUrl: server, agentId: id, accessToken: token.token);
      if (latest.isError() || latest.getOrThrow().profile.document != agent.document) {
        return Failure(recoveryFailure('PROFILE'));
      }
      return Success(RecoveredAgent(token, latest.getOrThrow()));
    } on DioException catch (e) {
      return Failure(recoveryFailure(_errorCode(e)));
    } finally {
      _busy = false;
    }
  }

  Future<Result<void>> _confirm(
    RecoverySelection selection,
    OwnedAgent agent,
    String password,
    InstallationCredential proof,
  ) async {
    try {
      final result = await _dio.post<dynamic>(
        '${selection.server}/api/v1/agents/${agent.id}/recover-installation',
        options: _options(selection.ownerToken),
        data: {'password': password, 'expectedInstallationVersion': agent.version, ...proof.loginFields},
      );
      final data = result.data;
      if (result.statusCode != 200 ||
          data is! Map ||
          data['agentId'] != agent.id ||
          data['installationId'] != proof.id ||
          data['installationVersion'] != proof.version) {
        return Failure(recoveryFailure('VERIFY'));
      }
      return const Success(unit);
    } on DioException catch (e) {
      final status = e.response?.statusCode;
      if (status == 409 || status == 403) {
        final discarded = await _store.discardPending(selection.server, agent.id, proof);
        if (discarded.isError()) return Failure(discarded.exceptionOrNull()!);
      }
      if (status != null && status < 500) return Failure(recoveryFailure(_errorCode(e)));
      // The server may have committed. Only an observed version change AND
      // a successful login with this exact proof allow us to continue.
      final listed = await _list(selection.server, selection.ownerToken);
      if (listed.isSuccess() &&
          listed.getOrThrow().any(
            (a) => a.id == agent.id && a.version == proof.version && a.document == agent.document,
          )) {
        return const Success(unit);
      }
      return Failure(recoveryFailure('VERIFY'));
    }
  }

  String _errorCode(DioException error) {
    final data = error.response?.data;
    if (error.response?.statusCode == 409 && data is Map && data['code'] == 'SESSION_ACTIVE') return 'SESSION_ACTIVE';
    return switch (error.response?.statusCode) {
      401 || 403 => 'FORBIDDEN',
      404 || 405 => 'UNAVAILABLE',
      409 => 'INSTALLATION_CHANGED',
      _ => 'NETWORK',
    };
  }
}
