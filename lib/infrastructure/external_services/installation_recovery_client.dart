import 'dart:developer' as developer;

import 'package:dio/dio.dart';
import 'package:plug_agente/core/utils/url_utils.dart';
import 'package:plug_agente/domain/entities/auth_token.dart';
import 'package:plug_agente/domain/repositories/i_installation_recovery.dart';
import 'package:plug_agente/domain/value_objects/auth_credentials.dart';
import 'package:plug_agente/infrastructure/external_services/auth_client.dart';
import 'package:plug_agente/infrastructure/stores/installation_credential_store.dart';
import 'package:result_dart/result_dart.dart';

typedef _RecoveryCatalog = ({List<OwnedAgent> agents, Set<String> provisionalIds});

class InstallationRecoveryClient implements InstallationRecoveryPort {
  InstallationRecoveryClient(this._dio, this._store) : _auth = AuthClient(_dio);

  final Dio _dio;
  final InstallationCredentialStore _store;
  final AuthClient _auth;

  static final _uuid = RegExp(r'^[a-fA-F0-9]{8}-(?:[a-fA-F0-9]{4}-){3}[a-fA-F0-9]{12}$');

  Options _options(String token) => Options(followRedirects: false, headers: {'Authorization': 'Bearer $token'});

  @override
  Future<Result<RecoverySelection>> discover(String server, String username, String password) async {
    final base = normalizeServerUrl(hubHttpBaseUrl(server));
    if (!isInstallationCredentialUrl(base)) {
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
      final catalog = agents.getOrThrow();
      return Success(
        RecoverySelection(base, username.trim(), token, catalog.agents, provisionalIds: catalog.provisionalIds),
      );
    } on DioException catch (e) {
      return Failure(recoveryFailure(_errorCode(e)));
    }
  }

  Future<Result<_RecoveryCatalog>> _list(String base, String token) async {
    final response = await _dio.get<dynamic>('$base/api/v1/me/agents', options: _options(token));
    final body = response.data;
    if (response.statusCode != 200 || body is! Map || body['agents'] is! List) {
      return Failure(recoveryFailure('UNAVAILABLE'));
    }
    final agents = <OwnedAgent>[];
    final stubs = <String>{};
    final seen = <String>{};
    final duplicates = <String>{};
    for (final row in body['agents'] as List) {
      if (row is! Map) return Failure(recoveryFailure('UNAVAILABLE'));
      final version = row['installationVersion'];
      if (version is! int || version < 0) return Failure(recoveryFailure('UNAVAILABLE'));
      final rowId = row['agentId'];
      if (rowId is String && _uuid.hasMatch(rowId)) {
        if (!seen.add(rowId)) duplicates.add(rowId);
        if (row['supportsProvisionalCleanup'] == true &&
            row['status'] == 'active' &&
            version == 0 &&
            row['document'] == null &&
            row['cnpjCpf'] == null &&
            row['name'] == 'Agent $rowId') {
          stubs.add(rowId);
        }
      }
      if (row case {
        'status': 'active',
        'agentId': final String id,
        'name': final String name,
        'document': final String doc,
      } when _uuid.hasMatch(id) && doc.isNotEmpty) {
        agents.add(OwnedAgent(id, name, doc.replaceAll(RegExp(r'\D'), ''), version));
      }
    }
    return Success((
      agents: List<OwnedAgent>.unmodifiable(agents),
      provisionalIds: Set<String>.unmodifiable(stubs.difference(duplicates)),
    ));
  }

  @override
  Future<Result<AuthToken>> activate(
    RecoverySelection selection,
    OwnedAgent agent,
    String password, {
    String? provisionalAgentId,
  }) async {
    try {
      final server = selection.server;
      final id = agent.id;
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
        final accepted = await _confirm(selection, agent, password, proof, provisionalAgentId);
        if (accepted.isError()) return Failure(accepted.exceptionOrNull()!);
      }
      final session = await _auth.loginWithInstallation(server, credentials, proof);
      if (session.isError()) return Failure(recoveryFailure('VERIFY'));
      if (!identical(active, proof)) {
        final stored = await _store.activate(server, id, proof);
        if (stored.isError()) return Failure(stored.exceptionOrNull()!);
      }
      return session;
    } on DioException catch (e) {
      return Failure(recoveryFailure(_errorCode(e)));
    }
  }

  Future<Result<void>> _confirm(
    RecoverySelection selection,
    OwnedAgent agent,
    String password,
    InstallationCredential proof,
    String? provisionalAgentId,
  ) async {
    try {
      final provisional = await _readProvisional(selection, agent.id, provisionalAgentId);
      final result = await _dio.post<dynamic>(
        '${selection.server}/api/v1/agents/${agent.id}/recover-installation',
        options: _options(selection.ownerToken),
        data: {
          'password': password,
          'expectedInstallationVersion': agent.version,
          ...proof.loginFields,
          'provisional': ?provisional,
        },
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
          listed.getOrThrow().agents.any(
            (a) => a.id == agent.id && a.version == proof.version && a.document == agent.document,
          )) {
        return const Success(unit);
      }
      return Failure(recoveryFailure('VERIFY'));
    }
  }

  Future<Map<String, String>?> _readProvisional(
    RecoverySelection selection,
    String originalId,
    String? previousId,
  ) async {
    if (previousId == null || previousId == originalId || !selection.provisionalIds.contains(previousId)) return null;
    final proof = await _store.provisionalSecret(selection.server, previousId);
    if (proof.isError()) {
      developer.log(
        'Unable to verify provisional origin. Preserving the previous agent.',
        name: 'installation_recovery',
        level: 900,
      );
      return null;
    }
    final secret = proof.getOrThrow().secret;
    if (secret == null) return null;
    return {'agentId': previousId, 'secret': secret};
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
