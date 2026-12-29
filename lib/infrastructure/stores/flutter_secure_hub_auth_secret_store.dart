import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_secure_storage_windows/flutter_secure_storage_windows.dart';
import 'package:plug_agente/domain/repositories/i_hub_auth_secret_store.dart';
import 'package:plug_agente/domain/value_objects/hub_auth_secrets.dart';
import 'package:plug_agente/infrastructure/stores/batch_secret_store_mixin.dart';

class FlutterSecureHubAuthSecretStore with BatchHubAuthSecretStoreMixin implements IHubAuthSecretStore {
  FlutterSecureHubAuthSecretStore({
    FlutterSecureStorage? secureStorage,
    this.keyPrefix = 'hub_auth_secret_',
  }) : _secureStorage = secureStorage ?? const FlutterSecureStorage();

  final FlutterSecureStorage _secureStorage;
  final String keyPrefix;

  static const String _authTokenSuffix = 'auth_token';
  static const String _refreshTokenSuffix = 'refresh_token';
  static const String _authPasswordSuffix = 'auth_password';

  @override
  bool get isAvailable => true;

  String _keyFor(String configId, String suffix) => '$keyPrefix${configId}_$suffix';

  @override
  Future<void> saveSecrets(String configId, HubAuthSecrets secrets) async {
    await _writeNullable(
      _keyFor(configId, _authTokenSuffix),
      secrets.authToken,
    );
    await _writeNullable(
      _keyFor(configId, _refreshTokenSuffix),
      secrets.refreshToken,
    );
    await _writeNullable(
      _keyFor(configId, _authPasswordSuffix),
      secrets.authPassword,
    );
  }

  @override
  Future<HubAuthSecrets> readSecrets(String configId) async {
    final token = _keyFor(configId, _authTokenSuffix);
    final refresh = _keyFor(configId, _refreshTokenSuffix);
    final password = _keyFor(configId, _authPasswordSuffix);
    if (identical(_secureStorage, const FlutterSecureStorage())) {
      final windows = FlutterSecureStorageWindows.registered;
      if (windows != null) {
        final values = await windows.readKeys({token, refresh, password}, options: _secureStorage.wOptions.toMap());
        return HubAuthSecrets(authToken: values[token], refreshToken: values[refresh], authPassword: values[password]);
      }
    }
    return HubAuthSecrets(
      authToken: await _secureStorage.read(key: token),
      refreshToken: await _secureStorage.read(key: refresh),
      authPassword: await _secureStorage.read(key: password),
    );
  }

  @override
  Future<void> deleteSecrets(String configId) async {
    await _secureStorage.delete(key: _keyFor(configId, _authTokenSuffix));
    await _secureStorage.delete(key: _keyFor(configId, _refreshTokenSuffix));
    await _secureStorage.delete(key: _keyFor(configId, _authPasswordSuffix));
  }

  Future<void> _writeNullable(String key, String? value) async {
    final trimmed = value?.trim();
    if (trimmed == null || trimmed.isEmpty) {
      await _secureStorage.delete(key: key);
      return;
    }
    await _secureStorage.write(key: key, value: trimmed);
  }
}
