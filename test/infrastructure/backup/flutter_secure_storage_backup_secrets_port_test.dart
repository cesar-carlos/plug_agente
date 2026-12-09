import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:plug_agente/infrastructure/backup/backup_secure_storage_secrets_cipher.dart';
import 'package:plug_agente/infrastructure/backup/flutter_secure_storage_backup_secrets_port.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const exactEntries = {
    'odbc_credential_secret_spaces': '  fixture-password \t',
    'hub_auth_secret_multiline': '\nfixture-token\r\n',
    'odbc_credential_secret_empty': '',
    'odbc_credential_secret_whitespace': ' \t ',
    'client_token_secret_unicode': '  東京-á  ',
  };
  setUp(() => FlutterSecureStorage.setMockInitialValues({}));

  test('export preserves eligible values exactly, including empty passwords', () async {
    FlutterSecureStorage.setMockInitialValues({...exactEntries, 'unrelated': 'excluded'});
    final result = await FlutterSecureStorageBackupSecretsPort().readBackupEligibleEntries();
    expect(result.getOrThrow(), exactEntries);
  });

  test('restore preserves eligible values exactly and leaves unrelated keys intact', () async {
    FlutterSecureStorage.setMockInitialValues({'unrelated': 'retained'});
    final result = await FlutterSecureStorageBackupSecretsPort().restoreBackupEligibleEntries({
      ...exactEntries,
      'unrelated': 'must-not-overwrite',
    });
    expect(result.isSuccess(), isTrue);
    expect(await const FlutterSecureStorage().readAll(), {...exactEntries, 'unrelated': 'retained'});
  });

  test('encrypted export and restore preserve every eligible value without normalization', () async {
    FlutterSecureStorage.setMockInitialValues(exactEntries);
    final port = FlutterSecureStorageBackupSecretsPort();
    final exported = (await port.readBackupEligibleEntries()).getOrThrow();
    final encrypted = await BackupSecureStorageSecretsCipher.encryptEntries(exported);
    final decoded = await BackupSecureStorageSecretsCipher.decryptEntries(encrypted);
    FlutterSecureStorage.setMockInitialValues({});
    (await port.restoreBackupEligibleEntries(decoded)).getOrThrow();
    expect(await const FlutterSecureStorage().readAll(), exactEntries);
  });
}
