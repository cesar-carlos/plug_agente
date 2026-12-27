import 'dart:convert';
import 'package:crypto/crypto.dart';
import 'package:plug_agente/domain/entities/config.dart';
import 'package:plug_agente/domain/errors/failures.dart' as domain;
import 'package:plug_agente/domain/repositories/i_odbc_credential_secret_store.dart';
import 'package:plug_agente/domain/services/i_update_maintenance_gate.dart';
import 'package:plug_agente/domain/value_objects/database_driver.dart';
import 'package:plug_agente/domain/value_objects/odbc_credential_secrets.dart';
import 'package:result_dart/result_dart.dart';

/// Stores both fields in one encrypted vault entry. Changing the target
/// invalidates the binding, including changes made outside the desktop UI.
final class GuardedReaderStore {
  const GuardedReaderStore(this._vault, {this.gate});
  final IUpdateMaintenanceGate? gate;
  Future<Result<T>> _admit<T extends Object>(Future<Result<T>> Function() work) => gate?.run(work) ?? work();
  final IOdbcCredentialSecretStore _vault;
  String _key(Config c) => sha256.convert(utf8.encode(c.id)).toString();
  String _scope(Config c) => sha256
      .convert(
        utf8.encode(
          jsonEncode([
            c.id,
            c.serverUrl,
            c.agentId,
            c.driverName,
            c.odbcDriverName,
            c.host,
            c.port,
            c.databaseName,
            c.username,
            c.connectionString,
          ]),
        ),
      )
      .toString();

  static bool requiredFor(Config config) => const {
    DatabaseDriver.sqlAnywhere,
    DatabaseDriver.sqlServer,
  }.contains(DatabaseDriver.fromString(config.driverName));

  bool _valid(Config c, String user, String password) =>
      _vault.isAvailable &&
      requiredFor(c) &&
      c.agentId.isNotEmpty &&
      c.id.isNotEmpty &&
      c.host.isNotEmpty &&
      c.databaseName.isNotEmpty &&
      c.port > 0 &&
      c.port <= 65535 &&
      RegExp(r'^[a-zA-Z_][a-zA-Z_0-9]{0,127}$').hasMatch(user) &&
      !{c.username.trim().toLowerCase(), 'sa', 'dba', 'dbo', 'sys', 'public'}.contains(user.toLowerCase()) &&
      password.trim().isNotEmpty &&
      password.trim() == password &&
      password.length <= 512 &&
      ![c.host, c.databaseName, c.odbcDriverName, user, password].any(RegExp(r'[;{}\x00-\x1f]').hasMatch);

  Result<T> _failure<T extends Object>() => Failure(
    domain.ConfigurationFailure.withContext(
      code: 'GUARD_READER',
      message: 'A dedicated restricted database login is required.',
    ),
  );

  Future<Result<Unit>> save(Config c, String user, String password) => _admit(() async {
    try {
      if (!_valid(c, user, password)) return _failure();
      final value = jsonEncode([_scope(c), user, password]);
      await _vault.saveSecrets(_key(c), OdbcCredentialSecrets(password: value));
      if ((await _vault.readSecrets(_key(c))).password != value) return _failure();
      return const Success(unit);
    } on Object {
      return _failure();
    }
  });

  Future<Result<Unit>> remove(Config c) => _admit(() async {
    try {
      if (!_vault.isAvailable || c.id.isEmpty) return _failure();
      await _vault.deleteSecrets(_key(c));
      if ((await _vault.readSecrets(_key(c))).hasAny) return _failure();
      return const Success(unit);
    } on Object {
      return _failure();
    }
  });

  Future<Result<Config>> resolve(Config c) => _admit(() async {
    try {
      final saved = (await _vault.readSecrets(_key(c))).password;
      if (saved == null) return _failure();
      if (jsonDecode(saved) case [final String scope, final String user, final String password]) {
        if (scope == _scope(c) && _valid(c, user, password)) {
          return Success(c.copyWith(connectionString: '', username: user, password: password));
        }
      }
      return _failure();
    } on Object {
      return _failure();
    }
  });
}
