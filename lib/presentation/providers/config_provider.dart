import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:plug_agente/application/services/active_config_resolver.dart';
import 'package:plug_agente/application/services/config_service.dart';
import 'package:plug_agente/application/use_cases/load_agent_config.dart';
import 'package:plug_agente/application/use_cases/save_agent_config.dart';
import 'package:plug_agente/application/validation/agent_profile_schema.dart';
import 'package:plug_agente/application/validation/config_validator.dart';
import 'package:plug_agente/core/logger/app_logger.dart';
import 'package:plug_agente/core/utils/url_utils.dart';
import 'package:plug_agente/domain/entities/config.dart';
import 'package:plug_agente/domain/errors/failures.dart' as domain_errors;
import 'package:plug_agente/domain/value_objects/database_driver.dart';
import 'package:plug_agente/presentation/providers/presentation_error_state.dart';
import 'package:result_dart/result_dart.dart';
import 'package:uuid/uuid.dart';

class ConfigProvider extends ChangeNotifier {
  ConfigProvider(
    this._saveConfigUseCase,
    this._loadConfigUseCase,
    this._activeConfigResolver,
    this._configService,
    this._uuid, {
    ConfigValidator? configValidator,
  }) : _configValidator = configValidator ?? ConfigValidator() {
    _loadCurrentConfig();
  }
  final SaveAgentConfig _saveConfigUseCase;
  final LoadAgentConfig _loadConfigUseCase;
  final ActiveConfigResolver _activeConfigResolver;
  final ConfigService _configService;
  final Uuid _uuid;
  final ConfigValidator _configValidator;

  Config? _currentConfig;
  bool _isLoading = false;
  PresentationErrorState? _errorState;
  bool _isPasswordVisible = false;
  int _batchDepth = 0;
  bool _batchedStateChanged = false;
  Future<Result<Config>>? _saveLoopFuture;
  bool _saveRequested = false;
  bool _savingComparedProfile = false;
  int _loadRequestToken = 0;

  Config? get currentConfig => _currentConfig;
  bool get isLoading => _isLoading;
  PresentationErrorState? get errorState => _errorState;
  String get error => _errorState?.message ?? '';
  bool get errorCanRetry => _errorState?.canRetry ?? false;
  bool get isPasswordVisible => _isPasswordVisible;

  Future<void> _loadCurrentConfig() async {
    _isLoading = true;
    _clearErrorState();
    notifyListeners();

    final result = await _loadConfigUseCase(null);

    result.fold(
      (config) {
        _currentConfig = config;
        AppLogger.info('Config loaded successfully');
      },
      (failure) {
        // NotFoundFailure means no config exists, not an error
        if (failure is domain_errors.NotFoundFailure) {
          _currentConfig = null;
          AppLogger.info('No config found, creating new one');
          _createDefaultConfig();
        } else {
          _applyFailure(failure);
        }
      },
    );

    _isLoading = false;
    notifyListeners();
  }

  /// Loads a configuration by ID.
  ///
  /// Use this to load a specific configuration when navigating
  /// with route parameters (e.g., from deep links).
  Future<void> loadConfigById(String id) async {
    final requestToken = ++_loadRequestToken;
    _isLoading = true;
    _clearErrorState();
    notifyListeners();

    final result = await _loadConfigUseCase(id);
    if (requestToken != _loadRequestToken) {
      return;
    }

    if (result.isSuccess()) {
      final config = result.getOrThrow();
      _currentConfig = config;
      await _activeConfigResolver.setActiveConfigId(config.id);
      AppLogger.info('Config loaded successfully by ID: $id');
    } else {
      final failure = result.exceptionOrNull()!;
      _currentConfig = null;
      _applyFailure(failure);
    }

    _isLoading = false;
    notifyListeners();
  }

  void _createDefaultConfig() {
    _currentConfig = Config(
      id: _uuid.v4(),
      agentId: _uuid.v4(),
      driverName: DatabaseDriver.sqlServer.displayName,
      odbcDriverName: 'SQL Server Native Client 11.0',
      connectionString: '',
      username: '',
      password: '',
      databaseName: '',
      host: 'localhost',
      port: 1433,
      createdAt: DateTime.now(),
      updatedAt: DateTime.now(),
    );
  }

  Future<Result<Config>> saveConfig() {
    if (_savingComparedProfile) {
      return Future.syncValue(Failure(domain_errors.ConfigurationFailure('Profile save in progress')));
    }
    _saveRequested = true;
    final inFlightSave = _saveLoopFuture;
    if (inFlightSave != null) {
      return inFlightSave;
    }

    final saveLoop = _drainSaveRequests().whenComplete(() {
      _saveLoopFuture = null;
    });
    _saveLoopFuture = saveLoop;
    return saveLoop;
  }

  Future<Result<Config>> _drainSaveRequests() async {
    Result<Config>? latestResult;
    while (_saveRequested) {
      _saveRequested = false;
      latestResult = await _performSingleSaveConfig();
    }
    return latestResult ??
        Failure(
          domain_errors.ValidationFailure('Nenhuma configuração para salvar'),
        );
  }

  Future<Result<Config>> _performSingleSaveConfig() async {
    if (_currentConfig == null) {
      _applyFailure(
        domain_errors.ValidationFailure('Nenhuma configuração para salvar'),
      );
      notifyListeners();
      return Failure(
        domain_errors.ValidationFailure('Nenhuma configuração para salvar'),
      );
    }

    _isLoading = true;
    _clearErrorState();
    notifyListeners();

    final connectionString = _configService.generateConnectionStringForPersistence(
      _currentConfig!,
    );
    final configWithConnectionString = _currentConfig!.copyWith(
      connectionString: connectionString,
      updatedAt: DateTime.now(),
    );

    final result = await _saveConfigUseCase(configWithConnectionString);

    result.fold(
      (savedConfig) {
        _currentConfig = savedConfig;
        _clearErrorState();
        AppLogger.info('Config saved successfully');
        unawaited(_activeConfigResolver.setActiveConfigId(savedConfig.id));
      },
      _applyFailure,
    );

    _isLoading = false;
    notifyListeners();
    return result;
  }

  void batchUpdate(VoidCallback action) {
    _batchDepth++;
    try {
      action();
    } finally {
      _batchDepth--;
      if (_batchDepth == 0 && _batchedStateChanged) {
        _batchedStateChanged = false;
        notifyListeners();
      }
    }
  }

  void _ensureConfigExists() {
    if (_currentConfig == null) {
      _createDefaultConfig();
    }
  }

  void updateServerUrl(String serverUrl) {
    _updateCurrentConfig(
      (config) => config.copyWith(serverUrl: normalizeServerUrl(serverUrl)),
    );
  }

  /// Publish only after persistence. Recovery must never inherit a provisional JWT.
  Future<Result<Config>> saveRecoveredConfig(Config previous, Config recovered) async {
    if (!identical(_currentConfig, previous) || isLoading || _saveLoopFuture != null || previous.id != recovered.id) {
      return Failure(domain_errors.ConfigurationFailure('Configuration changed during recovery'));
    }
    _isLoading = true;
    notifyListeners();
    try {
      final result = await _saveConfigUseCase(recovered);
      if (result.isError()) return Failure(result.exceptionOrNull()!);
      _currentConfig = result.getOrThrow();
      await _activeConfigResolver.setActiveConfigId(recovered.id);
      _clearErrorState();
      return result;
    } finally {
      _isLoading = false;
      notifyListeners();
    }
  }

  void updateAgentId(String agentId) {
    _updateCurrentConfig((config) => config.copyWith(agentId: agentId));
  }

  void updateDriverName(String driverName) {
    _updateCurrentConfig((config) => config.copyWith(driverName: driverName));
    _validateIncrementalField('driver', _currentConfig);
  }

  void updateOdbcDriverName(String odbcDriverName) {
    _updateCurrentConfig(
      (config) => config.copyWith(odbcDriverName: odbcDriverName),
    );
  }

  void updateUsername(String username) {
    _updateCurrentConfig((config) => config.copyWith(username: username));
  }

  void updatePassword(String password) {
    _updateCurrentConfig((config) => config.copyWith(password: password));
  }

  void updateAuthUsername(String? authUsername) {
    _updateCurrentConfig(
      (config) => config.copyWith(authUsername: authUsername),
    );
  }

  void updateAuthPassword(String? authPassword) {
    _updateCurrentConfig(
      (config) => config.copyWith(authPassword: authPassword),
    );
  }

  void updateDatabaseName(String databaseName) {
    _updateCurrentConfig(
      (config) => config.copyWith(databaseName: databaseName),
    );
  }

  void updateHost(String host) {
    _updateCurrentConfig((config) => config.copyWith(host: host));
    _validateIncrementalField('host', _currentConfig);
  }

  void updatePort(int port) {
    _updateCurrentConfig((config) => config.copyWith(port: port));
    _validateIncrementalField('port', _currentConfig);
  }

  void updateNome(String nome) {
    _updateCurrentConfig((config) => config.copyWith(nome: nome.trim()));
  }

  void updateNomeFantasia(String nomeFantasia) {
    _updateCurrentConfig(
      (config) => config.copyWith(nomeFantasia: nomeFantasia.trim()),
    );
  }

  void updateCnaeCnpjCpf(String cnaeCnpjCpf) {
    _updateCurrentConfig(
      (config) => config.copyWith(cnaeCnpjCpf: cnaeCnpjCpf.trim()),
    );
  }

  void updateTelefone(String telefone) {
    _updateCurrentConfig(
      (config) => config.copyWith(telefone: telefone.trim()),
    );
  }

  void updateCelular(String celular) {
    _updateCurrentConfig(
      (config) => config.copyWith(celular: celular.trim()),
    );
  }

  void updateEmail(String email) {
    _updateCurrentConfig((config) => config.copyWith(email: email.trim()));
  }

  void updateEndereco(String endereco) {
    _updateCurrentConfig(
      (config) => config.copyWith(endereco: endereco.trim()),
    );
  }

  void updateNumeroEndereco(String numeroEndereco) {
    _updateCurrentConfig(
      (config) => config.copyWith(numeroEndereco: numeroEndereco.trim()),
    );
  }

  void updateBairro(String bairro) {
    _updateCurrentConfig((config) => config.copyWith(bairro: bairro.trim()));
  }

  void updateCep(String cep) {
    _updateCurrentConfig((config) => config.copyWith(cep: cep.trim()));
  }

  void updateNomeMunicipio(String nomeMunicipio) {
    _updateCurrentConfig(
      (config) => config.copyWith(nomeMunicipio: nomeMunicipio.trim()),
    );
  }

  void updateUfMunicipio(String ufMunicipio) {
    _updateCurrentConfig(
      (config) => config.copyWith(ufMunicipio: ufMunicipio.trim()),
    );
  }

  void updateObservacao(String observacao) {
    _updateCurrentConfig(
      (config) => config.copyWith(observacao: observacao.trim()),
    );
  }

  Future<Result<void>> verifyProfileSnapshot(Config expected) async {
    final stored = await _activeConfigResolver.resolveExplicit(expected.id, metadataOnly: true);
    if (stored.isError()) return Failure(stored.exceptionOrNull()!);
    final current = _currentConfig;
    if (_savingComparedProfile ||
        _saveLoopFuture != null ||
        isLoading ||
        current == null ||
        !expected.sameProfileSnapshot(current) ||
        !expected.sameProfileSnapshot(stored.getOrThrow())) {
      return Failure(domain_errors.ProfileVersionConflictFailure('Local profile changed'));
    }
    return const Success(unit);
  }

  Future<Result<void>> persistComparedProfile(
    Config expected,
    AgentProfile profile,
    int version,
    String? updatedAt,
  ) async {
    final current = _currentConfig;
    if (current == null ||
        !expected.sameProfileSnapshot(current) ||
        isLoading ||
        _savingComparedProfile ||
        _saveLoopFuture != null) {
      return Failure(domain_errors.ProfileVersionConflictFailure('Local profile changed'));
    }
    _savingComparedProfile = true;
    try {
      Config apply(Config config) => profile
          .applyToConfig(config)
          .copyWith(hubProfileVersion: version, hubProfileUpdatedAt: updatedAt, updatedAt: DateTime.now());
      final next = apply(current);
      final result = await _saveConfigUseCase.saveProfileSnapshot(current, next);
      if (result.isError()) return result;
      final latest = _currentConfig;
      if (latest == null || !current.sameProfileSnapshot(latest)) {
        return Failure(domain_errors.ProfileVersionConflictFailure('Configuration changed during profile save'));
      }
      _currentConfig = identical(latest, current) ? next : apply(latest);
      _clearErrorState();
      notifyListeners();
      return result;
    } finally {
      _savingComparedProfile = false;
    }
  }

  void updateAgentProfile(AgentProfile profile) {
    _updateCurrentConfig(profile.applyToConfig);
  }

  /// Persists hub catalog revision after a successful profile PATCH (CAS for next push).
  Future<Result<void>> persistHubProfileCatalogSync({
    required int profileVersion,
    String? profileUpdatedAtIso,
  }) async {
    if (_currentConfig == null) {
      return Failure(
        domain_errors.ValidationFailure('Nenhuma configuração para salvar'),
      );
    }

    _updateCurrentConfig(
      (config) => config.copyWith(
        hubProfileVersion: profileVersion,
        hubProfileUpdatedAt: profileUpdatedAtIso,
        updatedAt: DateTime.now(),
      ),
    );

    final saveResult = await saveConfig();
    return saveResult.fold(
      (_) => const Success(unit),
      Failure.new,
    );
  }

  void togglePasswordVisibility() {
    _isPasswordVisible = !_isPasswordVisible;
    notifyListeners();
  }

  void clearError() {
    if (_errorState == null) {
      return;
    }
    _clearErrorState();
    notifyListeners();
  }

  void _applyFailure(Object failure) {
    _errorState = PresentationErrorState.fromFailure(failure);
  }

  void _clearErrorState() {
    _errorState = null;
  }

  void _validateIncrementalField(String field, Config? config) {
    if (config == null) {
      return;
    }
    final validation = _configValidator.validate(config);
    validation.fold(
      (_) {
        if (_errorState != null) {
          _clearErrorState();
          _notifyStateChanged();
        }
      },
      (failure) {
        final message = failure is domain_errors.Failure ? failure.message : failure.toString();
        if (!message.toLowerCase().contains(field.toLowerCase())) {
          return;
        }
        _errorState = PresentationErrorState.fromFailure(failure, log: false);
        _notifyStateChanged();
      },
    );
  }

  String getConnectionString() {
    if (_currentConfig == null) return '';
    return _configService.generateConnectionString(_currentConfig!);
  }

  void _updateCurrentConfig(Config Function(Config current) transform) {
    _ensureConfigExists();
    final currentConfig = _currentConfig!;
    final nextConfig = transform(currentConfig);
    if (_configContentsEqual(currentConfig, nextConfig)) {
      return;
    }
    _currentConfig = nextConfig;
    _notifyStateChanged();
  }

  void _notifyStateChanged() {
    if (_batchDepth > 0) {
      _batchedStateChanged = true;
      return;
    }
    notifyListeners();
  }

  bool _configContentsEqual(Config left, Config right) {
    return left.id == right.id &&
        left.serverUrl == right.serverUrl &&
        left.agentId == right.agentId &&
        left.authToken == right.authToken &&
        left.refreshToken == right.refreshToken &&
        left.authUsername == right.authUsername &&
        left.authPassword == right.authPassword &&
        left.driverName == right.driverName &&
        left.odbcDriverName == right.odbcDriverName &&
        left.connectionString == right.connectionString &&
        left.username == right.username &&
        left.password == right.password &&
        left.databaseName == right.databaseName &&
        left.host == right.host &&
        left.port == right.port &&
        left.nome == right.nome &&
        left.nomeFantasia == right.nomeFantasia &&
        left.cnaeCnpjCpf == right.cnaeCnpjCpf &&
        left.telefone == right.telefone &&
        left.celular == right.celular &&
        left.email == right.email &&
        left.endereco == right.endereco &&
        left.numeroEndereco == right.numeroEndereco &&
        left.bairro == right.bairro &&
        left.cep == right.cep &&
        left.nomeMunicipio == right.nomeMunicipio &&
        left.ufMunicipio == right.ufMunicipio &&
        left.observacao == right.observacao &&
        left.hubProfileVersion == right.hubProfileVersion &&
        left.hubProfileUpdatedAt == right.hubProfileUpdatedAt &&
        left.createdAt == right.createdAt &&
        left.updatedAt == right.updatedAt;
  }
}
