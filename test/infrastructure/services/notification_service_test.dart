import 'package:flutter/foundation.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:plug_agente/domain/errors/failures.dart' as domain;
import 'package:plug_agente/infrastructure/services/notification_service.dart';

class _WindowsNotifications extends FlutterLocalNotificationsWindows {
  late WindowsInitializationSettings received;
  bool enabled = true;

  @override
  Future<bool> initialize({
    required WindowsInitializationSettings settings,
    DidReceiveNotificationResponseCallback? onDidReceiveNotificationResponse,
  }) async {
    received = settings;
    return enabled;
  }
}

void main() {
  late _WindowsNotifications plugin;

  setUp(() {
    debugDefaultTargetPlatformOverride = TargetPlatform.windows;
    plugin = _WindowsNotifications();
    FlutterLocalNotificationsPlatform.instance = plugin;
  });
  tearDown(() {
    debugDefaultTargetPlatformOverride = null;
    FlutterLocalNotificationsPlatform.instance = FlutterLocalNotificationsWindows();
  });

  test('Inno installations use a stable group for cancellation by ID', () async {
    final result = await NotificationService().initialize();
    expect(result.isSuccess(), isTrue);
    expect(plugin.received.groupName, 'PlugAgente');
  });

  test('isolated settings survive initialization failure', () async {
    const settings = WindowsInitializationSettings(
      appName: 'Test',
      appUserModelId: 'PlugDatabase.Homologacao.Test',
      guid: '119386C3-B7C3-45C5-A8B5-41B29D04225D',
    );
    plugin.enabled = false;
    final result = await NotificationService(windowsSettings: settings).initialize();
    expect(plugin.received, same(settings));
    expect(result.exceptionOrNull(), isA<domain.NotificationFailure>());
  });
}
