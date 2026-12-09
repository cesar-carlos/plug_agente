import 'dart:io';

import 'package:flutter_secure_storage_windows/windows_vault.dart';
import 'package:test/test.dart';

import '../../tool/src/plug_agente_windows_secure_storage_reader.dart';

void main() {
  test('should resolve plug agente secure storage path on Windows', () {
    if (!Platform.isWindows) {
      return;
    }
    final path = plugAgenteSecureStorageFilePath();
    expect(path, isNotNull);
    expect(path, contains('com.se7esistemas'));
    expect(path, endsWith('flutter_secure_storage.dat'));
  });

  test('reads an isolated machine vault without touching installed credentials', () {
    final root = Directory.systemTemp.createTempSync('plug-vault-reader-fixture-');
    try {
      final filePath = '${root.path}/flutter_secure_storage.dat';
      const entries = {'fixture': 'synthetic-token', 'empty': ''};
      WindowsVaultFiles.create(filePath, WindowsVaultCodec.encode(entries));
      final before = File(filePath).readAsBytesSync();
      expect(readWindowsSecureStorageFile(filePath), entries);
      expect(File(filePath).readAsBytesSync(), before);
    } finally {
      root.deleteSync(recursive: true);
    }
  }, skip: !Platform.isWindows);

  test('reader rejects machine ciphertext copied with inherited permissions', () {
    final root = Directory.systemTemp.createTempSync('plug-vault-reader-fixture-');
    try {
      final file = File('${root.path}/flutter_secure_storage.dat');
      file.writeAsBytesSync(WindowsVaultCodec.encode({'fixture': 'synthetic-token'}));
      expect(() => readWindowsSecureStorageFile(file.path), throwsA(isA<FileSystemException>()));
    } finally {
      root.deleteSync(recursive: true);
    }
  }, skip: !Platform.isWindows);
}
