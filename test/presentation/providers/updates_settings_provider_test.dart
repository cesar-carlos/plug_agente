import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:plug_agente/application/observability/update_check_diagnostics.dart';
import 'package:plug_agente/application/services/manual_check_outcome.dart';
import 'package:plug_agente/application/services/silent_update_outcome.dart';
import 'package:plug_agente/core/config/auto_update_feed_config.dart';
import 'package:plug_agente/core/runtime/runtime_capabilities.dart';
import 'package:plug_agente/core/services/i_auto_update_orchestrator.dart';
import 'package:plug_agente/l10n/app_localizations.dart';
import 'package:plug_agente/presentation/providers/updates_settings_provider.dart';
import 'package:result_dart/result_dart.dart';

class _FakeOrchestrator implements IAutoUpdateOrchestrator {
  _FakeOrchestrator({
    this.automaticSilentUpdatesEnabled = true,
    this.updateNotificationsEnabled = true,
    this.lastManualDiagnostics,
    this.lastBackgroundDiagnostics,
  });

  @override
  final bool isAvailable = true;

  @override
  bool automaticSilentUpdatesEnabled;

  @override
  bool automaticSilentUpdatesAutoApplyEnabled = true;

  @override
  bool updateNotificationsEnabled;

  @override
  bool isSilentCheckInProgress = false;

  @override
  bool hasUpdateAwaitingUserConsent = false;

  bool hasPendingDownloadedUpdateValue = false;

  @override
  UpdateCheckDiagnostics? lastManualDiagnostics;

  @override
  UpdateCheckDiagnostics? lastBackgroundDiagnostics;

  @override
  UpdateCheckDiagnostics? lastAutomaticDiagnostics;

  final _changesController = StreamController<void>.broadcast();

  @override
  Stream<void> get changes => _changesController.stream;

  Future<bool> Function()? readiness;
  @override
  Future<bool> get hasPendingDownloadedUpdate async =>
      readiness == null ? hasPendingDownloadedUpdateValue : await readiness!();

  void emitChange() {
    _changesController.add(null);
  }

  Future<Result<ManualCheckOutcome>> Function()? manualCheck;

  @override
  Future<Result<ManualCheckOutcome>> checkManual() async =>
      manualCheck == null ? const Success(ManualCheckOutcome.noUpdate) : await manualCheck!();

  @override
  Future<void> checkInBackground() async {}

  @override
  Future<Result<SilentUpdateOutcome>> checkSilently() async => const Success(SilentUpdateOutcome.noNewVersion);

  @override
  Future<Result<void>> initialize() async => const Success(unit);

  @override
  Future<Result<void>> setAutomaticSilentUpdatesEnabled(bool enabled) async {
    automaticSilentUpdatesEnabled = enabled;
    return const Success(unit);
  }

  @override
  Future<Result<void>> setAutomaticSilentUpdatesAutoApplyEnabled(bool enabled) async {
    automaticSilentUpdatesAutoApplyEnabled = enabled;
    return const Success(unit);
  }

  @override
  Future<Result<void>> setUpdateNotificationsEnabled(bool enabled) async {
    updateNotificationsEnabled = enabled;
    return const Success(unit);
  }

  @override
  Future<void> startAutomaticChecks() async {}

  @override
  Future<Result<void>> applyManualOnlyUpdateMode() async => const Success(unit);

  @override
  Future<Result<void>> applyPendingSilentUpdate({
    String? noticeTitle,
    String? noticeBody,
    bool triggerAppClose = true,
  }) async => const Success(unit);

  @override
  Future<Result<void>> applyAvailableUpdate({
    String? noticeTitle,
    String? noticeBody,
  }) async => const Success(unit);

  @override
  Future<void> dispose() async {}
}

void main() {
  testWidgets('manual completion updates state after the initiating page unmounts', (tester) async {
    final completion = Completer<Result<ManualCheckOutcome>>();
    final orchestrator = _FakeOrchestrator()..manualCheck = () => completion.future;
    final provider = UpdatesSettingsProvider(orchestrator);
    addTearDown(provider.dispose);
    late BuildContext pageContext;
    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Builder(
          builder: (context) {
            pageContext = context;
            return const SizedBox();
          },
        ),
      ),
    );
    final check = provider.checkUpdates(pageContext);
    expect(provider.isCheckingUpdates, isTrue);
    await tester.pumpWidget(const SizedBox());
    completion.complete(const Success(ManualCheckOutcome.noUpdate));
    await check;
    expect(provider.isCheckingUpdates, isFalse);
    expect(provider.updateCheckInlineNotice, isNotNull);
  });

  test('publishes checking status before pending installer lookup completes', () async {
    final orchestrator = _FakeOrchestrator();
    final provider = UpdatesSettingsProvider(orchestrator);
    addTearDown(provider.dispose);
    await Future<void>.delayed(Duration.zero);
    final readiness = Completer<bool>();
    orchestrator.readiness = () => readiness.future;
    var observedChecking = false;
    provider.addListener(() => observedChecking = provider.isCheckingAutomaticUpdates);
    orchestrator.isSilentCheckInProgress = true;
    orchestrator.emitChange();
    await Future<void>.delayed(Duration.zero);
    expect(observedChecking, isTrue);
    readiness.complete(false);
    await Future<void>.delayed(Duration.zero);
  });

  test('late readiness and failure cannot leave an enabled stale banner', () async {
    final orchestrator = _FakeOrchestrator();
    final provider = UpdatesSettingsProvider(orchestrator);
    await Future<void>.delayed(Duration.zero);
    final stale = Completer<bool>();
    orchestrator.readiness = () => stale.future;
    orchestrator.emitChange();
    await Future<void>.delayed(Duration.zero);
    orchestrator.readiness = () async => throw StateError('unreadable');
    orchestrator.emitChange();
    await Future<void>.delayed(Duration.zero);
    stale.complete(true);
    await Future<void>.delayed(Duration.zero);
    expect(provider.hasPendingDownloadedUpdate, isFalse);
    provider.dispose();
  });

  late AppLocalizations l10n;

  setUpAll(() async {
    l10n = await AppLocalizations.delegate.load(const Locale('en'));
  });

  test('notifies listeners on every orchestrator change', () async {
    final orchestrator = _FakeOrchestrator(
      automaticSilentUpdatesEnabled: false,
      lastBackgroundDiagnostics: UpdateCheckDiagnostics(
        checkedAt: DateTime(2026, 5, 8, 9, 15),
        configuredFeedUrl: officialAutoUpdateFeedUrl,
        requestedFeedUrl: officialAutoUpdateFeedUrl,
        currentVersion: '1.0.0+1',
      ),
    );
    final provider = UpdatesSettingsProvider(
      orchestrator,
      capabilities: RuntimeCapabilities.full(),
    );
    addTearDown(provider.dispose);

    var notifications = 0;
    provider.addListener(() => notifications += 1);
    await Future<void>.delayed(Duration.zero);

    orchestrator.lastBackgroundDiagnostics = UpdateCheckDiagnostics(
      checkedAt: DateTime(2026, 5, 9, 10, 30),
      configuredFeedUrl: officialAutoUpdateFeedUrl,
      requestedFeedUrl: officialAutoUpdateFeedUrl,
      currentVersion: '1.0.0+1',
    );
    orchestrator.emitChange();
    await Future<void>.delayed(Duration.zero);

    expect(notifications, greaterThanOrEqualTo(2));
    expect(
      provider.lastBackgroundUpdateLabel(l10n),
      contains('09/05/2026 10:30'),
    );
  });

  test('refreshes pending notice when staged update appears', () async {
    final orchestrator = _FakeOrchestrator(
      updateNotificationsEnabled: false,
    );
    final provider = UpdatesSettingsProvider(orchestrator);
    addTearDown(provider.dispose);
    await Future<void>.delayed(Duration.zero);

    expect(provider.pendingUpdateNotice(l10n), isNull);

    orchestrator.hasPendingDownloadedUpdateValue = true;
    orchestrator.emitChange();
    await Future<void>.delayed(Duration.zero);

    expect(provider.hasPendingDownloadedUpdate, isTrue);
    expect(provider.pendingUpdateNotice(l10n), l10n.configUpdatePendingReadyNotice);
  });

  test('hides background label when automatic silent updates are enabled', () {
    final orchestrator = _FakeOrchestrator(
      lastBackgroundDiagnostics: UpdateCheckDiagnostics(
        checkedAt: DateTime(2026, 5, 8, 9, 15),
        configuredFeedUrl: officialAutoUpdateFeedUrl,
        requestedFeedUrl: officialAutoUpdateFeedUrl,
        currentVersion: '1.0.0+1',
      ),
    );
    final provider = UpdatesSettingsProvider(orchestrator);
    addTearDown(provider.dispose);

    expect(provider.lastBackgroundUpdateLabel(l10n), isEmpty);
  });

  test('resolves last manual check from orchestrator diagnostics', () {
    final orchestrator = _FakeOrchestrator(
      lastManualDiagnostics: UpdateCheckDiagnostics(
        checkedAt: DateTime(2026, 4, 2, 14, 45),
        configuredFeedUrl: officialAutoUpdateFeedUrl,
        requestedFeedUrl: officialAutoUpdateFeedUrl,
        currentVersion: '1.0.0+1',
      ),
    );
    final provider = UpdatesSettingsProvider(orchestrator);
    addTearDown(provider.dispose);

    expect(
      provider.lastUpdateCheckLabel(l10n),
      '${l10n.configLastUpdatePrefix}02/04/2026 14:45',
    );
  });
}
