import 'dart:convert';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:plug_agente/domain/services/i_update_secrets_snapshot.dart';
import 'package:plug_agente/infrastructure/services/windows_update_secrets_snapshot.dart';

class _FaultingWritesStorage extends FlutterSecureStorage {
  _FaultingWritesStorage({this.dropWrites = false});

  final bool dropWrites;
  int writes = 0;

  @override
  Future<void> write({
    required String key,
    required String? value,
    AppleOptions? iOptions,
    AndroidOptions? aOptions,
    LinuxOptions? lOptions,
    WebOptions? webOptions,
    AppleOptions? mOptions,
    WindowsOptions? wOptions,
  }) async {
    writes++;
    if (!dropWrites) throw StateError('Synthetic persistence failure');
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  for (final dropWrites in [false, true]) {
    test('rollback preserves extra keys until writes are confirmed, dropWrites=$dropWrites', () async {
      const current = {
        'agent_action_io_key_v1': 'existing-key',
        'hub_auth_secret_token': 'current-token',
        'other_application_password': 'untouched',
      };
      FlutterSecureStorage.setMockInitialValues(Map<String, String>.of(current));
      final snapshots = WindowsUpdateSecretsSnapshot(
        storage: _FaultingWritesStorage(dropWrites: dropWrites),
        transform: (value, _) async => value,
      );
      final snapshot = jsonEncode({
        'formatVersion': 2,
        'namespaces': updateSecretNamespaces,
        'entries': {'hub_auth_secret_token': 'original-token'},
      });

      expect((await snapshots.restoreEncrypted(snapshot)).isError(), isTrue);
      expect(await const FlutterSecureStorage().readAll(), current);

      // A later retry uses the same snapshot and completes the exact restore.
      final retry = WindowsUpdateSecretsSnapshot(transform: (value, _) async => value);
      expect((await retry.restoreEncrypted(snapshot)).isSuccess(), isTrue);
      expect(await const FlutterSecureStorage().readAll(), {
        'hub_auth_secret_token': 'original-token',
        'other_application_password': 'untouched',
      });
    });
  }

  test('already restored keys need no writes when retrying rollback', () async {
    const entries = {'agent_action_io_key_v1': 'original-key', 'hub_auth_secret_token': 'original-token'};
    FlutterSecureStorage.setMockInitialValues(Map<String, String>.of(entries));
    final storage = _FaultingWritesStorage();
    final snapshots = WindowsUpdateSecretsSnapshot(storage: storage, transform: (value, _) async => value);
    final snapshot = jsonEncode({'formatVersion': 2, 'namespaces': updateSecretNamespaces, 'entries': entries});

    expect((await snapshots.restoreEncrypted(snapshot)).isSuccess(), isTrue);
    expect(storage.writes, 0);
    expect(await const FlutterSecureStorage().readAll(), entries);
  });

  test('rollback restores the exact action I/O journal key', () async {
    const original = '{"version":1,"key_id":"original-id","key":"synthetic-key"}';
    FlutterSecureStorage.setMockInitialValues({'agent_action_io_key_v1': original});
    final snapshots = WindowsUpdateSecretsSnapshot(transform: (value, _) async => value);
    final captured = (await snapshots.captureEncrypted()).getOrThrow();
    expect((jsonDecode(captured) as Map)['entries'], containsPair('agent_action_io_key_v1', original));
    await const FlutterSecureStorage().write(key: 'agent_action_io_key_v1', value: 'changed');
    expect((await snapshots.restoreEncrypted(captured)).isSuccess(), isTrue);
    expect(await const FlutterSecureStorage().read(key: 'agent_action_io_key_v1'), original);
  });

  test('version 1 rollback preserves journal keys outside its original namespaces', () async {
    FlutterSecureStorage.setMockInitialValues({
      'agent_action_io_key_v1': 'preserved-key',
      'hub_auth_secret_token': 'changed',
    });
    final snapshots = WindowsUpdateSecretsSnapshot(transform: (value, _) async => value);
    final legacy = jsonEncode({
      'formatVersion': 1,
      'namespaces': legacyUpdateSecretNamespaces,
      'entries': {'hub_auth_secret_token': 'original'},
    });
    expect((await snapshots.restoreEncrypted(legacy)).isSuccess(), isTrue);
    expect(await const FlutterSecureStorage().read(key: 'agent_action_io_key_v1'), 'preserved-key');
    expect(await const FlutterSecureStorage().read(key: 'hub_auth_secret_token'), 'original');
  });

  test('version 1 snapshots cannot claim keys added by version 2', () async {
    FlutterSecureStorage.setMockInitialValues({'agent_action_io_key_v1': 'preserved-key'});
    final snapshots = WindowsUpdateSecretsSnapshot(transform: (value, _) async => value);
    final legacy = jsonEncode({
      'formatVersion': 1,
      'namespaces': legacyUpdateSecretNamespaces,
      'entries': {'agent_action_io_key_v1': 'replacement'},
    });
    expect((await snapshots.restoreEncrypted(legacy)).isError(), isTrue);
    expect(await const FlutterSecureStorage().read(key: 'agent_action_io_key_v1'), 'preserved-key');
  });

  test('captures action and payload namespaces and restores exact owned entries', () async {
    FlutterSecureStorage.setMockInitialValues({
      'agent_action_secret_email': 'original',
      'payload_signing_keys_json': '{"a":"value"}',
      'odbc_credential_secret_db': 'db',
      'other_application_password': 'untouched',
    });
    final snapshots = WindowsUpdateSecretsSnapshot(transform: (value, _) async => value);
    final captured = (await snapshots.captureEncrypted()).getOrThrow();
    expect((jsonDecode(captured) as Map)['entries'], isNot(contains('other_application_password')));
    const storage = FlutterSecureStorage();
    await storage.write(key: 'agent_action_secret_email', value: 'changed');
    await storage.write(key: 'hub_auth_secret_new', value: 'new');
    await storage.delete(key: 'payload_signing_keys_json');
    expect((await snapshots.restoreEncrypted(captured)).isSuccess(), isTrue);
    expect(await storage.read(key: 'agent_action_secret_email'), 'original');
    expect(await storage.read(key: 'hub_auth_secret_new'), isNull);
    expect(await storage.read(key: 'payload_signing_keys_json'), '{"a":"value"}');
    expect(await storage.read(key: 'other_application_password'), 'untouched');
  });
  test('unknown namespace is rejected before changing storage', () async {
    FlutterSecureStorage.setMockInitialValues({'odbc_credential_secret_db': 'original'});
    final snapshots = WindowsUpdateSecretsSnapshot(transform: (value, _) async => value);
    final valid = jsonDecode((await snapshots.captureEncrypted()).getOrThrow()) as Map<String, dynamic>;
    valid['entries'] = {'other_application_password': 'injected'};
    expect((await snapshots.restoreEncrypted(jsonEncode(valid))).isError(), isTrue);
    expect(await const FlutterSecureStorage().read(key: 'odbc_credential_secret_db'), 'original');
  });
}
