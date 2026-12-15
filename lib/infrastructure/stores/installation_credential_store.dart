import 'dart:convert';
import 'dart:math';

import 'package:crypto/crypto.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:plug_agente/core/utils/url_utils.dart';
import 'package:plug_agente/domain/errors/failures.dart' as domain;
import 'package:result_dart/result_dart.dart';
import 'package:uuid/uuid.dart';

final class InstallationCredential {
  const InstallationCredential(this.id, this.secret, this.version);
  final String id;
  final String secret;
  final int version;

  Map<String, dynamic> get loginFields => {'installationId': id, 'installationSecret': secret};
}

/// Pending keys survive a lost response without displacing the active login.
/// Deliberately outside all portable backup prefixes.
class InstallationCredentialStore {
  InstallationCredentialStore({FlutterSecureStorage storage = const FlutterSecureStorage()}) : _storage = storage;
  final FlutterSecureStorage _storage;

  static final _uuidV4 = RegExp(r'^[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$');
  static final _secretPattern = RegExp(r'^[0-9a-f]{64}$');
  final _creating = <String, Future<Result<({String? secret})>>>{};

  static String _newSecret() {
    final random = Random.secure();
    return List.generate(32, (_) => random.nextInt(256).toRadixString(16).padLeft(2, '0')).join();
  }

  String _scope(String server, String agentId) {
    final scope = jsonEncode([normalizeServerUrl(hubHttpBaseUrl(server)), agentId]);
    return sha256.convert(utf8.encode(scope)).toString();
  }

  /// Only the initial login may mint a proof. Recovery can only read it.
  Future<Result<({String? secret})>> provisionalSecret(String server, String agentId, {bool create = false}) async {
    if (!_uuidV4.hasMatch(agentId) || !isInstallationCredentialUrl(server)) {
      return const Success((
        secret: null,
      ));
    }
    final key = 'installation_v1_provisional_${_scope(server, agentId)}';
    if (!create) return _loadProvisional(key, create: false);
    return _creating.putIfAbsent(
      key,
      () => _loadProvisional(key, create: true).whenComplete(() {
        _creating.remove(key);
      }),
    );
  }

  Future<Result<({String? secret})>> _loadProvisional(String key, {required bool create}) async {
    try {
      var secret = await _storage.read(key: key);
      if (secret == null && create) {
        secret = _newSecret();
        await _storage.write(key: key, value: secret);
        if (await _storage.read(key: key) != secret) return Failure(_storageFailure());
      }
      if (secret != null && !_secretPattern.hasMatch(secret)) return Failure(_storageFailure());
      return Success((
        secret: secret,
      ));
    } on Exception catch (error) {
      return Failure(_storageFailure(error));
    }
  }

  String _key(String server, String agentId, bool pending) {
    return 'installation_v1_${pending ? 'pending' : 'active'}_${_scope(server, agentId)}';
  }

  Future<Result<({InstallationCredential? value})>> read(String server, String agentId, {bool pending = false}) async {
    try {
      final raw = await _storage.read(key: _key(server, agentId, pending));
      if (raw == null) {
        return const Success((
          value: null,
        ));
      }
      final data = jsonDecode(raw);
      if (data case {
        'installationId': final String id,
        'installationSecret': final String secret,
        'version': final int version,
      } when version > 0 && _uuidV4.hasMatch(id) && _secretPattern.hasMatch(secret)) {
        return Success((
          value: InstallationCredential(id, secret, version),
        ));
      }
      return Failure(_storageFailure());
    } on Exception catch (e) {
      return Failure(_storageFailure(e));
    }
  }

  Future<Result<InstallationCredential>> prepare(String server, String agentId, int nextVersion) async {
    final prior = await read(server, agentId, pending: true);
    if (prior.isError()) return Failure(prior.exceptionOrNull()!);
    final staged = prior.getOrThrow().value;
    if (staged != null && staged.version == nextVersion) return Success(staged);
    final secret = _newSecret();
    final credential = InstallationCredential(const Uuid().v4(), secret, nextVersion);
    return _write(server, agentId, credential, pending: true);
  }

  Future<Result<void>> discardPending(String server, String agentId, InstallationCredential proof) async {
    try {
      final staged = await read(server, agentId, pending: true);
      if (staged.isError()) return Failure(staged.exceptionOrNull()!);
      if (staged.getOrThrow().value?.id == proof.id) {
        await _storage.delete(key: _key(server, agentId, true));
      }
      return const Success(unit);
    } on Exception catch (error) {
      return Failure(_storageFailure(error));
    }
  }

  Future<Result<InstallationCredential>> activate(String server, String agentId, InstallationCredential credential) =>
      _write(server, agentId, credential, pending: false);

  Future<Result<InstallationCredential>> _write(
    String server,
    String agentId,
    InstallationCredential credential, {
    required bool pending,
  }) async {
    try {
      final key = _key(server, agentId, pending);
      final raw = jsonEncode({...credential.loginFields, 'version': credential.version});
      await _storage.write(key: key, value: raw);
      if (await _storage.read(key: key) != raw) return Failure(_storageFailure());
      if (!pending) await _storage.delete(key: _key(server, agentId, true));
      return Success(credential);
    } on Exception catch (e) {
      return Failure(_storageFailure(e));
    }
  }

  domain.ConfigurationFailure _storageFailure([Exception? cause]) => domain.ConfigurationFailure.withContext(
    message: 'Installation credential storage unavailable',
    context: {'code': 'STORAGE', if (cause != null) 'errorType': cause.runtimeType.toString()},
  );
}
