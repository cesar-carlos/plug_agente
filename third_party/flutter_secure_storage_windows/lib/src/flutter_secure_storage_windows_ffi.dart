import 'dart:async';
import 'dart:io';
import 'dart:math';

import 'package:flutter/foundation.dart' show listEquals, mapEquals, visibleForTesting;
import 'package:flutter_secure_storage_platform_interface/flutter_secure_storage_platform_interface.dart';
import 'package:flutter_secure_storage_windows/src/windows_vault_codec.dart';
import 'package:flutter_secure_storage_windows/src/windows_vault_files.dart';
import 'package:path/path.dart' as path;
import 'package:path_provider/path_provider.dart';

/// An extension on `Map<String, String>` to add support for specific
/// configuration options related to backward compatibility.
@visibleForTesting
extension OptionsExtension on Map<String, String> {
  /// Checks whether the `useBackwardCompatibility` flag is enabled in the map.
  /// Read-only validation always disables legacy writes and cleanup.
  ///
  /// Returns:
  /// - `true` if the value associated with the `useBackwardCompatibility` key
  ///   is not `'false'`.
  /// - `false` otherwise.
  bool get useBackwardCompatibility => this['readOnly'] != 'true' && this['useBackwardCompatibility'] != 'false';
}

/// Serialises async critical sections without external dependencies.
///
/// Each [run] call waits for the previous one to finish (including error cases)
/// before starting the next, preventing concurrent read-modify-write races.
class _AsyncLock {
  Future<void> _last = Future.value();

  Future<T> run<T>(Future<T> Function() fn) {
    final next = _last.then((_) => _withProcessLock(fn));
    // Swallow errors so a failed operation does not poison future callers.
    _last = next.then<void>((_) {}, onError: (_) {});
    return next;
  }

  Future<T> _withProcessLock<T>(Future<T> Function() fn) async {
    final directory = await getApplicationSupportDirectory();
    await directory.create(recursive: true);
    final owner = await File(path.join(directory.path, '$encryptedJsonFileName.lock')).open(mode: FileMode.append);
    var acquired = false;
    final elapsed = Stopwatch()..start();
    try {
      while (!acquired) {
        try {
          await owner.lock();
          acquired = true;
        } on FileSystemException catch (error) {
          if (![32, 33].contains(error.osError?.errorCode)) rethrow;
          if (elapsed.elapsed >= const Duration(seconds: 10)) {
            throw const FileSystemException('Secure storage lock timed out.');
          }
          await Future<void>.delayed(const Duration(milliseconds: 20));
        }
      }
      return await fn();
    } finally {
      try {
        if (acquired) await owner.unlock();
      } finally {
        await owner.close();
      }
    }
  }
}

/// The `FlutterSecureStorageWindows` class provides a Windows-specific
/// implementation of the `FlutterSecureStoragePlatform` interface.
///
/// This implementation uses a combination of a backward-compatible storage
/// mechanism and a platform-specific storage backend.
class FlutterSecureStorageWindows extends FlutterSecureStoragePlatform {
  /// Creates an instance of `FlutterSecureStorageWindows` with default
  /// configurations for both backward compatibility and platform-specific
  /// storage.
  FlutterSecureStorageWindows()
      : this._(
          MethodChannelFlutterSecureStorage(),
          DpapiJsonFileMapStorage(),
        );

  /// Internal constructor to initialize `FlutterSecureStorageWindows` with
  /// custom implementations for backward compatibility and platform-specific
  /// storage.
  ///
  /// Parameters:
  /// - [_backwardCompatible]: The storage mechanism used for backward
  ///   compatibility.
  /// - [_storage]: The platform-specific storage backend for Windows.
  FlutterSecureStorageWindows._(
    this._backwardCompatible,
    this._storage,
  );

  /// The storage implementation used for backward compatibility.
  final FlutterSecureStoragePlatform _backwardCompatible;

  /// The platform-specific storage implementation for Windows, using DPAPI.
  final MapStorage _storage;

  final _lock = _AsyncLock();

  static FlutterSecureStorageWindows? get registered {
    final plugin = FlutterSecureStoragePlatform.instance;
    return plugin is FlutterSecureStorageWindows ? plugin : null;
  }

  /// One locked snapshot, scoped to the requested keys. Keep legacy
  /// per-key migration and cleanup when compatibility is explicitly enabled.
  Future<Map<String, String?>> readKeys(
    Set<String> keys, {
    required Map<String, String> options,
  }) async {
    final requested = List<String>.of(keys, growable: false);
    if (options.useBackwardCompatibility) {
      return {for (final key in requested) key: await read(key: key, options: options)};
    }
    return _lock.run(() async {
      final map = await _storage.load(options);
      return {for (final key in requested) key: map[key]};
    });
  }

  /// Registers this plugin.
  static void registerWith() {
    FlutterSecureStoragePlatform.instance = FlutterSecureStorageWindows();
  }

  @override
  Future<bool> containsKey({
    required String key,
    required Map<String, String> options,
  }) =>
      _lock.run(() async {
        final map = await _storage.load(options);
        if (map.containsKey(key)) {
          return true;
        }

        if (options.useBackwardCompatibility) {
          return _backwardCompatible.containsKey(key: key, options: options);
        }

        return false;
      });

  @override
  Future<void> delete({
    required String key,
    required Map<String, String> options,
  }) =>
      _lock.run(() async {
        final map = await _storage.load(options);
        final initialSize = map.length;
        map.remove(key);
        if (map.length != initialSize) {
          await _storage.save(map, options);
        }

        if (options.useBackwardCompatibility) {
          await _backwardCompatible.delete(key: key, options: options);
        }
      });

  @override
  Future<void> deleteAll({required Map<String, String> options}) => _lock.run(() async {
        await _storage.clear(options);

        if (options.useBackwardCompatibility) {
          await _backwardCompatible.deleteAll(options: options);
        }
      });

  @override
  Future<String?> read({
    required String key,
    required Map<String, String> options,
  }) =>
      _lock.run(() async {
        final map = await _storage.load(options);

        var result = map[key];
        if (options.useBackwardCompatibility) {
          if (result == null) {
            final compatible = await _backwardCompatible.read(key: key, options: options);
            if (compatible != null) {
              // Write back now, so the value should be retrieved from JSON file
              // next.
              result = map[key] = compatible;
              await _storage.save(map, options);
            }
          }

          // Clear old entry.
          await _backwardCompatible.delete(key: key, options: options);
        }

        return result;
      });

  @override
  Future<Map<String, String>> readAll({
    required Map<String, String> options,
  }) =>
      _lock.run(() async {
        final map = await _storage.load(options);
        if (!options.useBackwardCompatibility) {
          // Just return a map.
          return map;
        }

        final compatible = await _backwardCompatible.readAll(options: options);

        if (compatible.isEmpty) {
          return map;
        }

        for (final entry in compatible.entries) {
          map.putIfAbsent(entry.key, () => entry.value);
        }

        // Write back now, so the value should be retrieved from JSON file next.
        await _storage.save(map, options);

        // Clear old entries.
        await _backwardCompatible.deleteAll(options: options);

        return map;
      });

  @override
  Future<void> write({
    required String key,
    required String value,
    required Map<String, String> options,
  }) =>
      _lock.run(() async {
        final map = await _storage.load(options);
        map[key] = value;
        await _storage.save(map, options);

        if (options.useBackwardCompatibility) {
          // Clear old entry.
          await _backwardCompatible.delete(key: key, options: options);
        }
      });
}

/// Creates a custom instance of `FlutterSecureStorageWindows` for testing.
///
/// This factory function is annotated with `@visibleForTesting` to indicate
/// its intended use in testing scenarios. It allows specifying custom
/// implementations for backward compatibility and platform-specific storage.
///
/// Parameters:
/// - [backwardCompatible]: A custom implementation of
///   `FlutterSecureStoragePlatform` for backward-compatible storage behavior.
/// - [mapStorage]: A custom implementation of `MapStorage` for Windows secure
///   storage functionality.
///
/// Returns:
/// - An instance of `FlutterSecureStorageWindows` configured with the given
///   `backwardCompatible` and `mapStorage` implementations.
@visibleForTesting
FlutterSecureStorageWindows createFlutterSecureStorageWindows(
  FlutterSecureStoragePlatform backwardCompatible,
  MapStorage mapStorage,
) =>
    FlutterSecureStorageWindows._(backwardCompatible, mapStorage);

@visibleForTesting

/// An abstract class that defines the interface for map-based storage
/// implementations.
abstract class MapStorage {
  /// Loads a map of key-value pairs from the storage medium.
  ///
  /// Parameters:
  /// - [options]: A map of options to customize the load operation.
  FutureOr<Map<String, String>> load(Map<String, String> options);

  /// Saves a map of key-value pairs to the storage medium.
  ///
  /// Parameters:
  /// - [data]: A map containing the data to save.
  /// - [options]: A map of options to customize the save operation.
  FutureOr<void> save(Map<String, String> data, Map<String, String> options);

  /// Clears all key-value pairs from the storage medium.
  ///
  /// Parameters:
  /// - [options]: A map of options to customize the clear operation.
  FutureOr<void> clear(Map<String, String> options);
}

/// The file name used to store encrypted JSON data.
///
/// This constant is exposed for testing purposes.
@visibleForTesting
const String encryptedJsonFileName = 'flutter_secure_storage.dat';

/// Uses a machine-bound vault with a mandatory private file DACL. Existing
/// user-bound data is migrated only after successful decryption and validation.
@visibleForTesting
class DpapiJsonFileMapStorage extends MapStorage {
  DpapiJsonFileMapStorage();

  Future<String> _getJsonFilePath() async => path.join(
        (await getApplicationSupportDirectory()).path,
        encryptedJsonFileName,
      );

  @override
  Future<Map<String, String>> load(Map<String, String> options) async {
    final filePath = await _getJsonFilePath();
    return WindowsVaultFiles.withStableParents(filePath, () {
      final bytes = WindowsVaultFiles.readActive(filePath);
      if (bytes == null) {
        return <String, String>{};
      }
      final entries = WindowsVaultCodec.decode(bytes);
      // Update probation must leave the previous binary's vault readable if
      // validation fails and the installer rolls back the application bundle.
      if (options['readOnly'] == 'true') return entries;
      if (!WindowsVaultCodec.isMachineVault(bytes)) {
        _retainOriginal(filePath, bytes);
        _writeVerified(filePath, entries);
      } else {
        WindowsVaultFiles.markMachineCommitted(filePath);
      }
      return entries;
    });
  }

  void _retainOriginal(String filePath, List<int> original) {
    final backupPath = '$filePath.user-v1.bak';
    final previous = WindowsVaultFiles.read(backupPath, requirePrivate: true);
    if (previous == null) {
      WindowsVaultFiles.createAtomic(backupPath, original);
    } else if (!listEquals(previous, original)) {
      throw const FileSystemException('Legacy vault differs from retained migration evidence.');
    }
    if (!listEquals(WindowsVaultFiles.read(backupPath, requirePrivate: true), original)) {
      throw const FileSystemException('Legacy vault backup verification failed.');
    }
  }

  void _writeVerified(String filePath, Map<String, String> entries) {
    final encoded = WindowsVaultCodec.encode(entries);
    final nonce =
        List.generate(16, (_) => Random.secure().nextInt(256)).map((v) => v.toRadixString(16).padLeft(2, '0')).join();
    final temporary = File('$filePath.next.$pid.$nonce');
    var created = false;
    try {
      WindowsVaultFiles.create(temporary.path, encoded);
      created = true;
      final verified = WindowsVaultFiles.read(temporary.path, requirePrivate: true);
      if (verified == null || !mapEquals(WindowsVaultCodec.decode(verified), entries)) {
        throw const FileSystemException('Secure storage readback verification failed.');
      }
      // Publish evidence before the active file. A crash in between requires
      // explicit recovery; it must not authorize creating a different key.
      WindowsVaultFiles.ensureInitialized(filePath);
      WindowsVaultFiles.replace(temporary.path, filePath);
      WindowsVaultFiles.markMachineCommitted(filePath);
    } finally {
      if (created && temporary.existsSync()) temporary.deleteSync();
    }
  }

  @override
  Future<void> save(Map<String, String> data, Map<String, String> options) async {
    if (options['readOnly'] == 'true') {
      throw StateError('Secure storage is read-only during update validation.');
    }
    final filePath = await _getJsonFilePath();
    WindowsVaultFiles.withStableParents(filePath, () {
      final existing = WindowsVaultFiles.readActive(filePath);
      if (existing != null) {
        // Refuse corrupt/unreadable originals even for a direct save call.
        WindowsVaultCodec.decode(existing);
        if (!WindowsVaultCodec.isMachineVault(existing)) _retainOriginal(filePath, existing);
      }
      _writeVerified(filePath, data);
    });
  }

  @override
  Future<void> clear(Map<String, String> options) async {
    // Keep a versioned empty vault: cleared secrets must not reappear from the
    // pre-migration backup on a later read.
    await save(<String, String>{}, options);
  }
}
