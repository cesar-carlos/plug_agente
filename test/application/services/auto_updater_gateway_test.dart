import 'dart:async';

import 'package:auto_updater_platform_interface/auto_updater_platform_interface.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:plug_agente/application/services/auto_updater_gateway.dart';
import 'package:plug_agente/application/services/updater_event.dart';
import 'package:winsparkle/winsparkle.dart';

class _Windows extends Mock implements WinSparkle {}

class _Plugin extends AutoUpdaterPlatform {
  final controller = StreamController<Map<Object?, Object?>>.broadcast();

  @override
  Stream<Map<Object?, Object?>> get sparkleEvents => controller.stream;
}

void main() {
  test('disables native checks without passing zero as an interval', () async {
    final native = _Windows();
    final gateway = AutoUpdaterGateway(windows: native);
    await gateway.setScheduledCheckInterval(0);
    verify(() => native.win_sparkle_set_automatic_check_for_updates(0)).called(1);
    verifyNoMoreInteractions(native);
  });

  test('enables checks only after the native interval is set and supports disabling again', () async {
    final native = _Windows();
    final gateway = AutoUpdaterGateway(windows: native);
    await gateway.setScheduledCheckInterval(7200);
    await gateway.setScheduledCheckInterval(0);
    verifyInOrder([
      () => native.win_sparkle_set_update_check_interval(7200),
      () => native.win_sparkle_set_automatic_check_for_updates(1),
      () => native.win_sparkle_set_automatic_check_for_updates(0),
    ]);
    verifyNoMoreInteractions(native);
  });

  test('missing interval symbol cannot enable native checks', () async {
    final native = _Windows();
    when(() => native.win_sparkle_set_update_check_interval(3600)).thenThrow(ArgumentError('missing symbol'));
    final gateway = AutoUpdaterGateway(windows: native);
    await expectLater(gateway.setScheduledCheckInterval(3600), throwsA(isA<Exception>()));
    verifyNever(() => native.win_sparkle_set_automatic_check_for_updates(1));
  });

  test('forwards Windows callbacks without an appcast item or invented version', () async {
    final old = AutoUpdaterPlatform.instance;
    final plugin = _Plugin();
    AutoUpdaterPlatform.instance = plugin;
    addTearDown(() async {
      AutoUpdaterPlatform.instance = old;
      await plugin.controller.close();
    });
    final gateway = AutoUpdaterGateway();
    final events = expectLater(
      gateway.events,
      emitsInOrder([
        isA<UpdaterCheckingForUpdate>().having((event) => event.itemCount, 'items', isNull),
        isA<UpdaterUpdateAvailable>().having((event) => event.version, 'version', isNull),
        isA<UpdaterUpdateNotAvailable>(),
        isA<UpdaterUpdateDownloaded>().having((event) => event.version, 'version', isNull),
        isA<UpdaterBeforeQuitForUpdate>().having((event) => event.version, 'version', isNull),
        isA<UpdaterErrorEvent>().having((event) => event.message, 'error', contains('fixture')),
      ]),
    );
    plugin.controller
      ..add({'type': 'checking-for-update'})
      ..add({'type': 'update-available'})
      ..add({'type': 'update-not-available'})
      ..add({'type': 'update-downloaded'})
      ..add({'type': 'before-quit-for-update'})
      ..add({
        'type': 'error',
        'data': {'error': 'fixture'},
      });
    await events;
  });
}
