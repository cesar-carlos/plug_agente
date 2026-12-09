/// Reads Plug Agente Windows secure storage (`flutter_secure_storage.dat`).
library;

import 'dart:io';

import 'package:flutter_secure_storage_windows/windows_vault.dart';
import 'package:path/path.dart' as p;

const String _encryptedFileName = 'flutter_secure_storage.dat';

/// Canonical path used by `flutter_secure_storage` when running `plug_agente.exe`.
String? plugAgenteSecureStorageFilePath() {
  final appData = Platform.environment['APPDATA'];
  if (appData == null || appData.isEmpty) {
    return null;
  }
  return p.join(appData, 'com.se7esistemas', 'plug_agente', _encryptedFileName);
}

/// Loads all key/value pairs from encrypted storage (empty map if missing).
Map<String, String> readPlugAgenteWindowsSecureStorage() {
  final path = plugAgenteSecureStorageFilePath();
  if (path == null) {
    return const <String, String>{};
  }
  return readWindowsSecureStorageFile(path);
}

/// Reads an explicitly selected vault without migration or writes. Machine
/// ciphertext requires its original private permissions, just as in the app.
Map<String, String> readWindowsSecureStorageFile(String filePath) => WindowsVaultFiles.withStableParents(filePath, () {
  final bytes = WindowsVaultFiles.readActive(filePath);
  if (bytes == null) {
    return <String, String>{};
  }
  return WindowsVaultCodec.decode(bytes);
});
