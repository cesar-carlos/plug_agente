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

  String _key(String server, String agentId, bool pending) {
    final scope = jsonEncode([normalizeServerUrl(hubHttpBaseUrl(server)), agentId]);
    return 'installation_v1_${pending ? 'pending' : 'active'}_${sha256.convert(utf8.encode(scope))}';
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
      if (data
          case {
            'installationId': final String id,
            'installationSecret': final String secret,
            'version': final int version,
          }
          when version > 0 &&
              RegExp(r'^[a-f0-9]{8}-[a-f0-9]{4}-4[a-f0-9]{3}-[89ab][a-f0-9]{3}-[a-f0-9]{12}$').hasMatch(id) &&
              RegExp(r'^[0-9a-f]{64}$').hasMatch(secret)) {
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
    final random = Random.secure();
    final secret = List.generate(32, (_) => random.nextInt(256).toRadixString(16).padLeft(2, '0')).join();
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
