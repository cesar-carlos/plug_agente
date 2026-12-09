import 'dart:convert';
import 'dart:io';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:path/path.dart' as p;
import 'package:plug_agente/domain/errors/failures.dart' show ConfigurationFailure;
import 'package:plug_agente/domain/services/i_update_secrets_snapshot.dart';
import 'package:result_dart/result_dart.dart';

typedef UserSnapshotTransform = Future<String> Function(String input, bool encrypting);

/// Current-user DPAPI via the protected native client. Plaintext only crosses
/// anonymous stdin/stdout pipes and is never written to a file or diagnostics.
class WindowsUpdateSecretsSnapshot implements IUpdateSecretsSnapshot {
  WindowsUpdateSecretsSnapshot({FlutterSecureStorage? storage, UserSnapshotTransform? transform})
    : _storage = storage ?? const FlutterSecureStorage(),
      _transform = transform ?? _dpapi,
      _readOnly = false;

  /// Probation must not migrate the vault before rollback is no longer needed.
  WindowsUpdateSecretsSnapshot.forValidation({FlutterSecureStorage? storage, UserSnapshotTransform? transform})
    : _storage = storage ?? const FlutterSecureStorage(),
      _transform = transform ?? _dpapi,
      _readOnly = true;

  final FlutterSecureStorage _storage;
  final UserSnapshotTransform _transform;
  final bool _readOnly;

  @override
  Future<Result<String>> captureEncrypted() async {
    try {
      final all = await _storage.readAll(wOptions: _readOnly ? const _ValidationWindowsOptions() : null);
      final entries = Map<String, String>.fromEntries(all.entries.where((entry) => isUpdateSecretKey(entry.key)));
      final plaintext = jsonEncode({'formatVersion': 2, 'namespaces': updateSecretNamespaces, 'entries': entries});
      return Success(await _transform(plaintext, true));
    } on Object {
      // Exceptions raised by secure storage may contain credential values.
      return Failure(
        ConfigurationFailure.withContext(
          message: 'Não foi possível proteger o snapshot de credenciais.',
          context: const {'reason': 'secrets_snapshot_unconfirmed'},
        ),
      );
    }
  }

  @override
  Future<Result<void>> restoreEncrypted(String encryptedBlob) async {
    try {
      if (_readOnly) throw StateError('Validation snapshots cannot restore credentials.');
      final value = jsonDecode(await _transform(encryptedBlob, false)) as Map<String, dynamic>;
      if (value.length != 3 || value['formatVersion'] is! int) {
        throw const FormatException('Unsupported user snapshot');
      }
      final namespaces = switch (value['formatVersion']) {
        1 => legacyUpdateSecretNamespaces,
        2 => updateSecretNamespaces,
        _ => throw const FormatException('Unsupported user snapshot'),
      };
      if (jsonEncode(value['namespaces']) != jsonEncode(namespaces)) {
        throw const FormatException('Unsupported user snapshot namespaces');
      }
      bool owns(String key) => namespaces.any(key.startsWith);
      final entries = Map<String, String>.from(value['entries'] as Map);
      if (entries.keys.any((key) => !owns(key))) throw const FormatException('Unknown secret namespace');
      final current = await _storage.readAll();
      for (final entry in entries.entries) {
        if (current[entry.key] != entry.value) {
          await _storage.write(key: entry.key, value: entry.value);
        }
      }
      // Do not remove remaining keys until every restored value is confirmed.
      // A failed write/readback must leave those keys available for recovery.
      final restored = await _storage.readAll();
      if (entries.entries.any((entry) => restored[entry.key] != entry.value)) {
        throw const FormatException('Secret restoration not confirmed before cleanup');
      }
      for (final key in restored.keys.where(owns).toList(growable: false)) {
        if (!entries.containsKey(key)) await _storage.delete(key: key);
      }
      final confirmed = await _storage.readAll();
      final owned = Map<String, String>.fromEntries(confirmed.entries.where((entry) => owns(entry.key)));
      if (owned.length != entries.length || entries.entries.any((entry) => owned[entry.key] != entry.value)) {
        throw const FormatException('Secret restoration not confirmed');
      }
      return const Success(unit);
    } on Object {
      return Failure(
        ConfigurationFailure.withContext(
          message: 'A restauração de credenciais exige recuperação.',
          context: const {'reason': 'secrets_restore_unconfirmed'},
        ),
      );
    }
  }

  static Future<String> _dpapi(String input, bool encrypting) async {
    final client = p.join(
      Platform.environment['ProgramFiles'] ?? r'C:\Program Files',
      'PlugAgenteUpdater',
      'plug_update_client.exe',
    );
    if (utf8.encode(input).length > 512 * 1024) throw const FormatException('Snapshot too large');
    final process = await Process.start(client, [if (encrypting) '--protect-secrets' else '--unprotect-secrets']);
    Future<String> bounded(Stream<List<int>> source) async {
      final bytes = <int>[];
      await for (final chunk in source) {
        if (bytes.length + chunk.length > 1024 * 1024) throw const FormatException('Snapshot response too large');
        bytes.addAll(chunk);
      }
      return utf8.decode(bytes);
    }

    final outputs = Future.wait([bounded(process.stdout), bounded(process.stderr)]);
    try {
      process.stdin.add(utf8.encode(input));
      await process.stdin.close();
      final output = await outputs.timeout(const Duration(seconds: 30));
      if (await process.exitCode.timeout(const Duration(seconds: 5)) != 0) {
        throw const FormatException('User DPAPI failed');
      }
      if (!encrypting) return output.first;
      final response = jsonDecode(output.first) as Map<String, dynamic>;
      if (response['ok'] != true || response['blob'] is! String) throw const FormatException('User DPAPI failed');
      return response['blob'] as String;
    } finally {
      process.kill();
    }
  }
}

class _ValidationWindowsOptions extends WindowsOptions {
  const _ValidationWindowsOptions() : super(useBackwardCompatibility: false);

  @override
  Map<String, String> toMap() => {...super.toMap(), 'readOnly': 'true'};
}
