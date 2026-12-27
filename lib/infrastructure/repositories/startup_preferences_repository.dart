import 'package:plug_agente/core/services/i_startup_service.dart';
import 'package:plug_agente/core/settings/app_settings_keys.dart';
import 'package:plug_agente/core/settings/app_settings_store.dart';
import 'package:plug_agente/domain/errors/failures.dart' as domain;
import 'package:plug_agente/domain/repositories/i_startup_preferences_repository.dart';
import 'package:result_dart/result_dart.dart';

class StartupPreferencesRepository implements IStartupPreferencesRepository {
  StartupPreferencesRepository(
    this._settings, {
    IStartupService? startupService,
  }) : _startupService = startupService;

  final IAppSettingsStore _settings;
  final IStartupService? _startupService;

  @override
  bool get startWithWindows => _settings.getBool(AppSettingsKeys.startWithWindows) ?? false;

  @override
  bool get minimizeToTray => _settings.getBool(AppSettingsKeys.minimizeToTray) ?? true;

  @override
  bool get closeToTray => _settings.getBool(AppSettingsKeys.closeToTray) ?? true;

  @override
  bool get isStartupServiceAvailable => _startupService != null;

  @override
  DateTime? get lastAutostartLaunchAt {
    final raw = _settings.getString(AppSettingsKeys.lastAutostartLaunchAt);
    return raw == null ? null : DateTime.tryParse(raw);
  }

  @override
  Future<Result<Unit>> persistStartWithWindows(bool value) =>
      _persist(AppSettingsKeys.startWithWindows, () => _settings.setBool(AppSettingsKeys.startWithWindows, value));

  @override
  Future<Result<Unit>> persistLastAutostartLaunchAt(DateTime value) => _persist(
    AppSettingsKeys.lastAutostartLaunchAt,
    () => _settings.setString(AppSettingsKeys.lastAutostartLaunchAt, value.toUtc().toIso8601String()),
  );

  @override
  Future<Result<Unit>> persistMinimizeToTray(bool value) =>
      _persist(AppSettingsKeys.minimizeToTray, () => _settings.setBool(AppSettingsKeys.minimizeToTray, value));

  @override
  Future<Result<Unit>> persistCloseToTray(bool value) =>
      _persist(AppSettingsKeys.closeToTray, () => _settings.setBool(AppSettingsKeys.closeToTray, value));

  @override
  Future<Result<bool>> readSystemStartupEnabled() {
    final startupService = _startupService;
    if (startupService == null) {
      return Future.syncValue(
        Failure(
          domain.ConfigurationFailure('Startup service is unavailable'),
        ),
      );
    }
    return startupService.isEnabled();
  }

  @override
  Future<Result<bool>> readStartupDisabledByUser() {
    final startupService = _startupService;
    if (startupService == null) {
      return Future.syncValue(const Success(false));
    }
    return startupService.isDisabledByStartupApps();
  }

  @override
  Future<Result<Unit>> enableSystemStartup() {
    final startupService = _startupService;
    if (startupService == null) {
      return Future.syncValue(
        Failure(
          domain.ConfigurationFailure('Startup service is unavailable'),
        ),
      );
    }
    return startupService.enable();
  }

  @override
  Future<Result<Unit>> disableSystemStartup() {
    final startupService = _startupService;
    if (startupService == null) {
      return Future.syncValue(
        Failure(
          domain.ConfigurationFailure('Startup service is unavailable'),
        ),
      );
    }
    return startupService.disable();
  }

  @override
  Future<Result<StartupLaunchConfigurationStatus>> ensureLaunchConfiguration({
    bool allowElevation = true,
    bool createIfMissing = true,
  }) {
    final startupService = _startupService;
    if (startupService == null) {
      return Future.syncValue(
        Failure(
          domain.ConfigurationFailure('Startup service is unavailable'),
        ),
      );
    }
    return startupService.ensureLaunchConfiguration(
      allowElevation: allowElevation,
      createIfMissing: createIfMissing,
    );
  }

  @override
  Future<Result<Unit>> openStartupSettings() {
    final startupService = _startupService;
    if (startupService == null) {
      return Future.syncValue(
        Failure(
          domain.ConfigurationFailure('Startup service is unavailable'),
        ),
      );
    }
    return startupService.openSystemSettings();
  }

  @override
  Future<Result<String>> buildStartupDiagnosticReport() {
    final startupService = _startupService;
    if (startupService == null) {
      return Future.syncValue(
        Failure(
          domain.ConfigurationFailure('Startup service is unavailable'),
        ),
      );
    }
    return startupService.buildStartupDiagnosticReport();
  }

  Future<Result<Unit>> _persist(String key, Future<void> Function() write) async {
    try {
      await write();
      return const Success(unit);
    } on Object catch (error) {
      return Failure(
        domain.ConfigurationFailure.withContext(
          message: 'Failed to persist setting',
          cause: error,
          context: {'key': key},
        ),
      );
    }
  }
}
