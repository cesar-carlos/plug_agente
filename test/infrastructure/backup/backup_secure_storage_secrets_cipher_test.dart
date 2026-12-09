import 'dart:convert';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:cryptography/cryptography.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:plug_agente/domain/backup/backup_secure_storage_secrets_constants.dart';
import 'package:plug_agente/infrastructure/backup/backup_secure_storage_secrets_cipher.dart';

void main() {
  test('rejects the entire payload when one secret is not a string', () async {
    final encrypted = await _encryptPayload(
      jsonEncode({
        'version': 1,
        'entries': {'hub_auth_secret_valid': 'fixture', 'hub_auth_secret_invalid': null},
      }),
    );

    await expectLater(BackupSecureStorageSecretsCipher.decryptEntries(encrypted), throwsFormatException);
  });

  for (final (problem, payload) in [
    ('truncated JSON', '{"version":1,"entries":{"hub_auth_secret_fixture":"sensitive-fixture"'),
    ('invalid version', '{"version":"sensitive-fixture","entries":{}}'),
  ]) {
    test('$problem never exposes plaintext in diagnostics', () async {
      final encrypted = await _encryptPayload(payload);

      await expectLater(
        BackupSecureStorageSecretsCipher.decryptEntries(encrypted),
        throwsA(
          isA<FormatException>()
              .having((error) => error.source, 'source', isNull)
              .having((error) => error.toString(), 'diagnostic', isNot(contains('sensitive-fixture'))),
        ),
      );
    });
  }

  test('preserves empty and whitespace-bearing secrets without trimming', () async {
    const entries = {'odbc_credential_secret_fixture': ' \tfixture\n ', 'hub_auth_secret_fixture': ''};
    final encoded = await BackupSecureStorageSecretsCipher.encryptEntries(entries);
    expect(await BackupSecureStorageSecretsCipher.decryptEntries(encoded), entries);
  });
  test('encryptEntries round-trips eligible secure storage keys', () async {
    const entries = <String, String>{
      'odbc_credential_secret_cfg-1_password': 'odbc-secret',
      'hub_auth_secret_cfg-1_auth_token': 'hub-token',
      'client_token_secret_policy-a': 'client-token',
    };

    final encrypted = await BackupSecureStorageSecretsCipher.encryptEntries(entries);
    final decrypted = await BackupSecureStorageSecretsCipher.decryptEntries(encrypted);

    expect(decrypted, entries);
  });

  test('encrypted envelope does not contain plaintext secret values', () async {
    const secretValue = 'super-secret-password';
    final encrypted = await BackupSecureStorageSecretsCipher.encryptEntries(<String, String>{
      'odbc_credential_secret_cfg-1_password': secretValue,
    });

    final envelope = utf8.decode(encrypted);
    expect(envelope.contains(secretValue), isFalse);
  });

  test('decryptEntries rejects malformed envelope', () async {
    expect(
      () => BackupSecureStorageSecretsCipher.decryptEntries(Uint8List.fromList(utf8.encode('{}'))),
      throwsFormatException,
    );
  });
}

Future<Uint8List> _encryptPayload(String plaintext) async {
  final key = sha256.convert(utf8.encode(BackupSecureStorageSecretsConstants.keyDerivationMaterial)).bytes;
  final box = await AesGcm.with256bits().encrypt(utf8.encode(plaintext), secretKey: SecretKey(key));
  return Uint8List.fromList(
    utf8.encode(
      jsonEncode({
        'v': 1,
        'nonceB64': base64Encode(box.nonce),
        'cipherTextB64': base64Encode(box.cipherText),
        'macB64': base64Encode(box.mac.bytes),
      }),
    ),
  );
}
