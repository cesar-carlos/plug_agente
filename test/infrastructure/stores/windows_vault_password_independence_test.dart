import 'dart:async';
import 'dart:convert';
import 'dart:ffi';
import 'dart:io';

import 'package:cryptography/cryptography.dart';
import 'package:ffi/ffi.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_secure_storage_windows/src/flutter_secure_storage_windows_ffi.dart';
import 'package:flutter_secure_storage_windows/windows_vault.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:plug_agente/infrastructure/services/windows_update_secrets_snapshot.dart';
import 'package:plug_agente/infrastructure/stores/action_io_payload_cipher.dart';
import 'package:plug_agente/infrastructure/stores/action_io_secure_key_store.dart';
import 'package:plug_agente/infrastructure/stores/flutter_secure_hub_auth_secret_store.dart';
import 'package:win32/win32.dart';

import '../../../tool/src/plug_agente_windows_secure_storage_reader.dart';

class _FixturePaths extends PathProviderPlatform {
  _FixturePaths(this.directory);
  final Directory directory;
  @override
  Future<String> getApplicationSupportPath() async => directory.path;
}

class _NativeFixtureStorage extends FlutterSecureStorage {
  @override
  Future<Map<String, String>> readAll({
    AppleOptions? iOptions,
    AndroidOptions? aOptions,
    LinuxOptions? lOptions,
    WebOptions? webOptions,
    AppleOptions? mOptions,
    WindowsOptions? wOptions,
  }) => FlutterSecureStorageWindows().readAll(options: (wOptions ?? const WindowsOptions()).toMap());

  @override
  Future<String?> read({
    required String key,
    AppleOptions? iOptions,
    AndroidOptions? aOptions,
    LinuxOptions? lOptions,
    WebOptions? webOptions,
    AppleOptions? mOptions,
    WindowsOptions? wOptions,
  }) => FlutterSecureStorageWindows().read(key: key, options: {'useBackwardCompatibility': 'false'});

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
  }) => FlutterSecureStorageWindows().write(
    key: key,
    value: value!,
    options: {'useBackwardCompatibility': 'false'},
  );
}

class _PausedVault extends MapStorage {
  final delegate = DpapiJsonFileMapStorage();
  final entered = Completer<void>();
  final release = Completer<void>();

  @override
  Future<Map<String, String>> load(Map<String, String> options) async {
    final entries = await delegate.load(options);
    entered.complete();
    await release.future;
    return entries;
  }

  @override
  Future<void> save(Map<String, String> data, Map<String, String> options) => delegate.save(data, options);

  @override
  Future<void> clear(Map<String, String> options) => delegate.clear(options);
}

List<int> _legacyCiphertext(Map<String, String> entries, {String? rawJson}) => using((arena) {
  final bytes = utf8.encode(rawJson ?? jsonEncode(entries));
  final input = arena<CRYPT_INTEGER_BLOB>();
  input.ref.cbData = bytes.length;
  input.ref.pbData = arena<Uint8>(bytes.length)..asTypedList(bytes.length).setAll(0, bytes);
  final output = arena<CRYPT_INTEGER_BLOB>();
  final result = CryptProtectData(input, null, null, null, 0, output);
  if (!result.value) throw WindowsException(result.error.toHRESULT());
  try {
    return List<int>.of(output.ref.pbData.asTypedList(output.ref.cbData));
  } finally {
    LocalFree(HLOCAL(output.ref.pbData));
  }
});

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final originalPaths = PathProviderPlatform.instance;
  late Directory directory;
  late File vault;
  late DpapiJsonFileMapStorage storage;
  const entries = {
    'agent_action_io_key_v1': '{"key_id":"retained-id","key":"unchanged"}',
    'database-password': 'synthetic-fixture-only',
    'hub-token': 'fixture-token',
    'empty': '',
    'unicode': 'á\n東京',
  };
  setUp(() async {
    directory = await Directory.systemTemp.createTemp('plug-vault-password-fixture-');
    PathProviderPlatform.instance = _FixturePaths(directory);
    vault = File('${directory.path}/flutter_secure_storage.dat');
    storage = DpapiJsonFileMapStorage();
  });
  tearDown(() async {
    PathProviderPlatform.instance = originalPaths;
    await directory.delete(recursive: true);
  });

  test('scoped reads take one locked snapshot without loading unrelated keys into the caller', () async {
    await storage.save(entries, {});
    final paused = _PausedVault();
    final plugin = createFlutterSecureStorageWindows(FlutterSecureStorageWindows(), paused);
    final pending = plugin.readKeys({'empty', 'unicode', 'missing'}, options: {'useBackwardCompatibility': 'false'});
    await paused.entered.future;
    final write = FlutterSecureStorageWindows().write(
      key: 'unicode',
      value: 'changed',
      options: {'useBackwardCompatibility': 'false'},
    );
    paused.release.complete();
    expect(await pending, {'empty': '', 'unicode': 'á\n東京', 'missing': null});
    await write;
    expect(await storage.load({}), {...entries, 'unicode': 'changed'});
  }, skip: !Platform.isWindows);

  test('Windows hub reads retain legacy keys and propagate vault corruption', () async {
    FlutterSecureStorageWindows.registerWith();
    final store = FlutterSecureHubAuthSecretStore(keyPrefix: 'qa_');
    await vault.writeAsBytes(
      _legacyCiphertext({
        'qa_A_auth_token': 'alpha',
        'qa_A_refresh_token': 'renew',
        'qa_B_auth_password': 'other',
      }),
      flush: true,
    );
    final a = await store.readSecrets('A');
    expect(a.authToken, 'alpha');
    expect(a.refreshToken, 'renew');
    expect(a.authPassword, isNull);
    expect((await store.readSecrets('B')).authPassword, 'other');
    await vault.writeAsBytes([1, 2, 3], flush: true);
    await expectLater(store.readSecrets('A'), throwsException);
    expect(await vault.readAsBytes(), [1, 2, 3]);
  }, skip: !Platform.isWindows);

  test('migrates all existing secrets on read and retains original ciphertext', () async {
    final legacy = _legacyCiphertext(entries);
    await vault.writeAsBytes(legacy, flush: true);
    expect(await storage.load({}), entries);
    expect(await File('${vault.path}.user-v1.bak').readAsBytes(), legacy);
    expect(utf8.decode((await vault.readAsBytes()).take(11).toList()), 'PLUGVAULT2\n');
    expect(await DpapiJsonFileMapStorage().load({}), entries);
  }, skip: !Platform.isWindows);

  test('validation reads preserve legacy ciphertext until normal startup commits migration', () async {
    final legacy = _legacyCiphertext(entries);
    await vault.writeAsBytes(legacy, flush: true);
    expect(await storage.load({'readOnly': 'true'}), entries);
    expect(await vault.readAsBytes(), legacy);
    expect(File('${vault.path}.initialized').existsSync(), isFalse);
    expect(File('${vault.path}.user-v1.bak').existsSync(), isFalse);
    expect(await storage.load({}), entries);
    expect(WindowsVaultCodec.isMachineVault(await vault.readAsBytes()), isTrue);
  }, skip: !Platform.isWindows);

  test('validation mode refuses writes without changing the existing vault', () async {
    final legacy = _legacyCiphertext(entries);
    await vault.writeAsBytes(legacy, flush: true);
    await expectLater(storage.save({'replacement': 'forbidden'}, {'readOnly': 'true'}), throwsStateError);
    await expectLater(storage.clear({'readOnly': 'true'}), throwsStateError);
    expect(await vault.readAsBytes(), legacy);
    expect(File('${vault.path}.initialized').existsSync(), isFalse);
  }, skip: !Platform.isWindows);

  test('update probation snapshots preserve the legacy vault for rollback', () async {
    final legacy = _legacyCiphertext(entries);
    await vault.writeAsBytes(legacy, flush: true);
    final snapshots = WindowsUpdateSecretsSnapshot.forValidation(
      storage: _NativeFixtureStorage(),
      transform: (input, _) async => input,
    );
    final captured = (await snapshots.captureEncrypted()).getOrThrow();
    expect(
      (jsonDecode(captured) as Map)['entries'],
      containsPair('agent_action_io_key_v1', entries['agent_action_io_key_v1']),
    );
    expect(await vault.readAsBytes(), legacy);
    expect(File('${vault.path}.initialized').existsSync(), isFalse);
    expect((await snapshots.restoreEncrypted(captured)).isError(), isTrue);
    expect(await vault.readAsBytes(), legacy);
    expect(await storage.load({}), entries);
    expect(WindowsVaultCodec.isMachineVault(await vault.readAsBytes()), isTrue);
  }, skip: !Platform.isWindows);

  test('probation rejects a corrupt vault without migrating or replacing it', () async {
    const corrupted = [1, 2, 3, 4];
    await vault.writeAsBytes(corrupted, flush: true);
    final snapshots = WindowsUpdateSecretsSnapshot.forValidation(
      storage: _NativeFixtureStorage(),
      transform: (input, _) async => input,
    );
    expect((await snapshots.captureEncrypted()).isError(), isTrue);
    expect(await vault.readAsBytes(), corrupted);
    expect(File('${vault.path}.initialized').existsSync(), isFalse);
  }, skip: !Platform.isWindows);

  test('new vaults use password-independent versioned protection', () async {
    await storage.save(entries, {});
    expect(utf8.decode((await vault.readAsBytes()).take(11).toList()), 'PLUGVAULT2\n');
    expect(await storage.load({}), entries);
  }, skip: !Platform.isWindows);

  test('unreadable legacy vault remains byte-for-byte intact', () async {
    const corrupt = [1, 2, 3, 4];
    await vault.writeAsBytes(corrupt, flush: true);
    await expectLater(storage.load({}), throwsA(isA<Exception>()));
    expect(await vault.readAsBytes(), corrupt);
    expect(File('${vault.path}.user-v1.bak').existsSync(), isFalse);
  }, skip: !Platform.isWindows);

  test('updates and clear never resurrect the retained original secrets', () async {
    final legacy = _legacyCiphertext(entries);
    await vault.writeAsBytes(legacy);
    await storage.load({});
    await storage.save({'hub-token': 'replacement'}, {});
    expect(await storage.load({}), {'hub-token': 'replacement'});
    await storage.clear({});
    expect(await DpapiJsonFileMapStorage().load({}), isEmpty);
    expect(vault.existsSync(), isTrue);
    expect(await File('${vault.path}.user-v1.bak').readAsBytes(), legacy);
  }, skip: !Platform.isWindows);

  test('missing active vault does not fall back to stale migration backup', () async {
    await vault.writeAsBytes(_legacyCiphertext(entries));
    await storage.load({});
    await vault.delete();
    await expectLater(storage.load({}), throwsA(isA<FileSystemException>()));
    await expectLater(storage.save({}, {}), throwsA(isA<FileSystemException>()));
    expect(vault.existsSync(), isFalse);
  }, skip: !Platform.isWindows);

  for (final clearAfterMigration in [false, true]) {
    test('completed migration refuses restored legacy keys after clear=$clearAfterMigration', () async {
      final legacy = _legacyCiphertext(entries);
      await vault.writeAsBytes(legacy);
      expect(await storage.load({}), entries);
      if (clearAfterMigration) {
        await storage.clear({});
      } else {
        await storage.save({'hub-token': 'new-token', 'agent_action_io_key_v1': 'current-key'}, {});
      }
      // Simulate an external restore/downgrade. The retained original matches
      // exactly, but successful migration has already made it obsolete.
      await vault.writeAsBytes(legacy);
      await expectLater(storage.load({}), throwsA(isA<FileSystemException>()));
      await expectLater(storage.save({'replacement': 'forbidden'}, {}), throwsA(isA<FileSystemException>()));
      expect(() => readWindowsSecureStorageFile(vault.path), throwsA(isA<FileSystemException>()));
      expect(await vault.readAsBytes(), legacy);
      expect(await File('${vault.path}.user-v1.bak').readAsBytes(), legacy);
    }, skip: !Platform.isWindows);
  }

  for (final clearBeforeLoss in [false, true]) {
    test('missing native vault refuses recreation after clear=$clearBeforeLoss', () async {
      await storage.save(entries, {});
      if (clearBeforeLoss) await storage.clear({});
      expect(File('${vault.path}.user-v1.bak').existsSync(), isFalse);
      await vault.delete();
      await expectLater(storage.load({}), throwsA(isA<FileSystemException>()));
      await expectLater(storage.save({'replacement': 'forbidden'}, {}), throwsA(isA<FileSystemException>()));
      await expectLater(storage.clear({}), throwsA(isA<FileSystemException>()));
      expect(() => readWindowsSecureStorageFile(vault.path), throwsA(isA<FileSystemException>()));
      expect(vault.existsSync(), isFalse);
    }, skip: !Platform.isWindows);
  }

  test('opening an existing native vault records initialization before later loss', () async {
    WindowsVaultFiles.create(vault.path, WindowsVaultCodec.encode(entries));
    expect(await storage.load({}), entries);
    await vault.delete();
    await expectLater(DpapiJsonFileMapStorage().load({}), throwsA(isA<FileSystemException>()));
  }, skip: !Platform.isWindows);

  test('lost initialized vault cannot generate a new action key even for an empty journal', () async {
    final keyStore = ActionIoSecureKeyStore(
      lockPath: '${directory.path}/key.lock',
      storage: _NativeFixtureStorage(),
    );
    expect((await keyStore.load(journalIsEmpty: true)).isSuccess(), isTrue);
    final evidence = await File('${vault.path}.initialized').readAsBytes();
    await vault.delete();
    expect((await keyStore.load(journalIsEmpty: true)).isError(), isTrue);
    expect(vault.existsSync(), isFalse);
    expect(await File('${vault.path}.initialized').readAsBytes(), evidence);
  }, skip: !Platform.isWindows);

  test('invalid initialization evidence preserves the original readable vault', () async {
    final original = _legacyCiphertext(entries);
    await vault.writeAsBytes(original);
    WindowsVaultFiles.create('${vault.path}.initialized', [1, 2, 3]);
    await expectLater(storage.load({}), throwsA(isA<FileSystemException>()));
    await expectLater(storage.save({}, {}), throwsA(isA<FileSystemException>()));
    expect(await vault.readAsBytes(), original);
  }, skip: !Platform.isWindows);

  test('interrupted backup write never publishes partial migration evidence', () async {
    final original = _legacyCiphertext(entries);
    await vault.writeAsBytes(original);
    final backupPath = '${vault.path}.user-v1.bak';
    expect(
      () => WindowsVaultFiles.createAtomic(
        backupPath,
        original,
        writeFile: (target, bytes) {
          expect(File(target).parent.path, directory.path);
          WindowsVaultFiles.create(target, bytes.take(8).toList());
          throw const FileSystemException('Synthetic interrupted write.');
        },
      ),
      throwsA(isA<FileSystemException>()),
    );
    expect(File(backupPath).existsSync(), isFalse);
    expect(await vault.readAsBytes(), original);
    expect(await storage.load({}), entries);
  }, skip: !Platform.isWindows);

  test('backup publication never replaces an existing destination', () {
    final destination = '${vault.path}.user-v1.bak';
    final retained = _legacyCiphertext({'retained': 'fixture'});
    WindowsVaultFiles.create(destination, retained);
    expect(
      () => WindowsVaultFiles.createAtomic(destination, _legacyCiphertext(entries)),
      throwsA(isA<WindowsException>()),
    );
    expect(File(destination).readAsBytesSync(), retained);
  }, skip: !Platform.isWindows);

  test('backup readback mismatch is refused before publication', () {
    final destination = '${vault.path}.user-v1.bak';
    expect(
      () => WindowsVaultFiles.createAtomic(
        destination,
        _legacyCiphertext(entries),
        writeFile: (target, bytes) => WindowsVaultFiles.create(target, bytes.take(8).toList()),
      ),
      throwsA(isA<FileSystemException>()),
    );
    expect(File(destination).existsSync(), isFalse);
  }, skip: !Platform.isWindows);

  test('corrupt machine ciphertext is preserved without restoring old secrets', () async {
    await vault.writeAsBytes(_legacyCiphertext(entries));
    await storage.load({});
    final corrupted = [...WindowsVaultCodec.prefix, 1, 2, 3];
    await vault.writeAsBytes(corrupted);
    await expectLater(storage.load({}), throwsA(isA<Exception>()));
    await expectLater(storage.save({}, {}), throwsA(isA<Exception>()));
    expect(await vault.readAsBytes(), corrupted);
  }, skip: !Platform.isWindows);

  test('different retained backup blocks migration without changing either file', () async {
    final original = _legacyCiphertext(entries);
    final other = _legacyCiphertext({'different': 'fixture'});
    await vault.writeAsBytes(original);
    WindowsVaultFiles.create('${vault.path}.user-v1.bak', other);
    await expectLater(storage.load({}), throwsA(isA<FileSystemException>()));
    expect(await vault.readAsBytes(), original);
    expect(await File('${vault.path}.user-v1.bak').readAsBytes(), other);
  }, skip: !Platform.isWindows);

  test('interrupted migration resumes only with an identical original backup', () async {
    final original = _legacyCiphertext(entries);
    await vault.writeAsBytes(original);
    WindowsVaultFiles.create('${vault.path}.user-v1.bak', original);
    expect(await storage.load({}), entries);
    expect(await storage.load({}), entries);
    expect(await File('${vault.path}.user-v1.bak').readAsBytes(), original);
  }, skip: !Platform.isWindows);

  test('inherited permissions are refused for machine-bound ciphertext', () async {
    // Synthetic ciphertext deliberately written without the private native ACL.
    final original = WindowsVaultCodec.encode(entries);
    await vault.writeAsBytes(original);
    await expectLater(storage.load({}), throwsA(isA<FileSystemException>()));
    await expectLater(storage.save({}, {}), throwsA(isA<FileSystemException>()));
    expect(await vault.readAsBytes(), original);
  }, skip: !Platform.isWindows);

  test('failed atomic replacement preserves the readable legacy vault', () async {
    final original = _legacyCiphertext(entries);
    await vault.writeAsBytes(original);
    final handle = using(
      (arena) => CreateFile(
        vault.path.toPcwstr(allocator: arena),
        GENERIC_READ,
        FILE_SHARE_READ,
        null,
        OPEN_EXISTING,
        FILE_ATTRIBUTE_NORMAL,
        null,
      ).value,
    );
    expect(handle.isValid, isTrue);
    try {
      await expectLater(storage.load({}), throwsA(isA<WindowsException>()));
      expect(await vault.readAsBytes(), original);
      expect(await File('${vault.path}.user-v1.bak').readAsBytes(), original);
    } finally {
      CloseHandle(handle);
    }
    expect(await storage.load({}), entries);
  }, skip: !Platform.isWindows);

  test('failed completion marker preserves published keys and seals them on reopen', () async {
    final legacy = _legacyCiphertext(entries);
    await vault.writeAsBytes(legacy);
    WindowsVaultFiles.ensureInitialized(vault.path);
    final marker = File('${vault.path}.initialized');
    final prepared = await marker.readAsBytes();
    final handle = using(
      (arena) => CreateFile(
        marker.path.toPcwstr(allocator: arena),
        GENERIC_READ,
        FILE_SHARE_READ,
        null,
        OPEN_EXISTING,
        FILE_ATTRIBUTE_NORMAL,
        null,
      ).value,
    );
    expect(handle.isValid, isTrue);
    try {
      await expectLater(storage.load({}), throwsA(isA<WindowsException>()));
      final published = await vault.readAsBytes();
      expect(WindowsVaultCodec.isMachineVault(published), isTrue);
      expect(WindowsVaultCodec.decode(published), entries);
      expect(await marker.readAsBytes(), prepared);
      expect(await File('${vault.path}.user-v1.bak').readAsBytes(), legacy);
    } finally {
      CloseHandle(handle);
    }
    expect(await DpapiJsonFileMapStorage().load({}), entries);
    expect(await marker.readAsBytes(), isNot(prepared));
    await vault.writeAsBytes(legacy);
    await expectLater(storage.load({}), throwsA(isA<FileSystemException>()));
  }, skip: !Platform.isWindows);

  test('concurrent plugin instances retain every independent secret', () async {
    const options = {'useBackwardCompatibility': 'false'};
    await Future.wait(
      List.generate(
        16,
        (index) => FlutterSecureStorageWindows().write(
          key: 'fixture-$index',
          value: 'value-$index',
          options: options,
        ),
      ),
    );
    final recovered = await FlutterSecureStorageWindows().readAll(options: options);
    expect(recovered, {for (var i = 0; i < 16; i++) 'fixture-$i': 'value-$i'});
  }, skip: !Platform.isWindows);

  test('active vault operation prevents its lock pathname from being replaced', () async {
    final paused = _PausedVault();
    final plugin = createFlutterSecureStorageWindows(FlutterSecureStorageWindows(), paused);
    final writing = plugin.write(
      key: 'preserved',
      value: 'fixture-value',
      options: {'useBackwardCompatibility': 'false'},
    );
    await paused.entered.future;
    try {
      final lock = File('${vault.path}.lock');
      await expectLater(lock.rename('${lock.path}.moved'), throwsA(isA<FileSystemException>()));
      expect(lock.existsSync(), isTrue);
    } finally {
      paused.release.complete();
      await writing;
    }
    expect(await storage.load({}), {'preserved': 'fixture-value'});
  }, skip: !Platform.isWindows);

  test('existing encrypted action output remains decryptable after native migration', () async {
    final key = await AesGcm.with256bits().newSecretKey();
    final originalCipher = ActionIoPayloadCipher(keyId: 'fixture-original-key-id', key: key);
    final encrypted = (await originalCipher.encrypt([0, 1, 255], context: [7, 8])).getOrThrow();
    final envelope = jsonEncode({
      'version': 1,
      'key_id': originalCipher.keyId,
      'key': base64Encode(await key.extractBytes()),
    });
    await vault.writeAsBytes(_legacyCiphertext({ActionIoSecureKeyStore.storageKey: envelope}));
    final migrated = (await ActionIoSecureKeyStore(
      lockPath: '${directory.path}/key.lock',
      storage: _NativeFixtureStorage(),
    ).load(journalIsEmpty: false)).getOrThrow();
    expect(migrated.keyId, originalCipher.keyId);
    expect((await migrated.decrypt(encrypted, expectedContext: [7, 8])).getOrThrow(), [0, 1, 255]);
    expect((await storage.load({}))[ActionIoSecureKeyStore.storageKey], envelope);
  }, skip: !Platform.isWindows);

  test('hard-linked original is refused without altering either pathname', () async {
    final original = _legacyCiphertext(entries);
    await vault.writeAsBytes(original);
    final alias = File('${directory.path}/alias.dat');
    final createLink = DynamicLibrary.open('kernel32.dll')
        .lookupFunction<
          Int32 Function(Pointer<Utf16>, Pointer<Utf16>, Pointer),
          int Function(Pointer<Utf16>, Pointer<Utf16>, Pointer)
        >('CreateHardLinkW');
    final created = using(
      (arena) => createLink(
        alias.path.toNativeUtf16(allocator: arena),
        vault.path.toNativeUtf16(allocator: arena),
        nullptr,
      ),
    );
    expect(created, isNot(0));
    await expectLater(storage.load({}), throwsA(isA<FileSystemException>()));
    expect(await vault.readAsBytes(), original);
    expect(await alias.readAsBytes(), original);
    expect(File('${vault.path}.user-v1.bak').existsSync(), isFalse);
  }, skip: !Platform.isWindows);

  test('malformed decrypted JSON never includes plaintext in its exception', () async {
    const plaintext = '{"private-fixture-secret": invalid-json}';
    final original = _legacyCiphertext({}, rawJson: plaintext);
    await vault.writeAsBytes(original);
    await expectLater(
      storage.load({}),
      throwsA(
        isA<FormatException>()
            .having((error) => error.source, 'source', isNull)
            .having((error) => error.toString(), 'safe message', isNot(contains('private-fixture-secret'))),
      ),
    );
    expect(await vault.readAsBytes(), original);
  }, skip: !Platform.isWindows);
}
