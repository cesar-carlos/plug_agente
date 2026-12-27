import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:plug_agente/core/services/window_manager_service.dart';
import 'package:plug_agente/presentation/boot/desktop_render_activity.dart';
import 'package:window_manager/window_manager.dart';

class _Window extends Mock implements Window {
  late FutureOr<void> Function(WindowEvent) emit;

  @override
  ListenerId addListener(FutureOr<void> Function(WindowEvent) callback) {
    emit = callback;
    return 1;
  }
}

class _Request extends Mock implements EventRequest {}

class _Decision extends Mock implements EventDecision {}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late WindowManagerService window;
  late _Window native;
  late _Request request;
  late _Decision decision;
  late Completer<void> shutdown;

  setUp(() async {
    native = _Window();
    request = _Request();
    decision = _Decision();
    shutdown = Completer<void>();
    when(() => native.isMinimized).thenReturn(false);
    when(() => native.isVisible).thenReturn(false);
    when(() => native.removeListener(1)).thenReturn(true);
    when(() => native.close()).thenReturn(true);
    when(() => request.isCancelled).thenReturn(false);
    when(() => request.isCancelable).thenReturn(true);
    when(() => request.cancel()).thenReturn(true);
    when(() => request.defer()).thenReturn(decision);
    when(() => decision.accept()).thenReturn(true);
    when(() => decision.cancel()).thenReturn(true);
    window = WindowManagerService(resolveWindow: () async => native, shutdown: () => shutdown.future);
    await window.initialize();
    clearInteractions(native);
  });
  tearDown(() {
    window.dispose();
    verify(() => native.removeListener(1)).called(1);
  });

  Future<void> closeRequest() async {
    await native.emit(WindowCloseRequestedEvent(windowId: 1, request: request));
  }

  test('hidden auto-start stays off the taskbar until requested', () async {
    final hidden = WindowManagerService(resolveWindow: () async => native);
    await hidden.initialize(startMinimized: true);
    verifyNever(() => native.show());
    verify(() => native.isVisibleInTaskbar = false).called(greaterThanOrEqualTo(1));
    expect(hidden.renderingEnabled.value, isFalse);
    await hidden.show();
    verify(() => native.isVisibleInTaskbar = true).called(1);
    verify(() => native.focus()).called(1);
    expect(hidden.renderingEnabled.value, isTrue);
    hidden.dispose();
    clearInteractions(native);
  });

  test('normal close waits for shutdown without a second request', () async {
    final closing = closeRequest();
    verify(() => request.defer()).called(1);
    verifyNever(() => decision.accept());
    shutdown.complete();
    await closing;
    verify(() => decision.accept()).called(1);
    verifyNever(() => native.close());
  });

  test('failed shutdown vetoes the close and leaves the window responsive', () async {
    final closing = closeRequest();
    shutdown.completeError(Exception('busy'));
    await closing;
    verify(() => decision.cancel()).called(1);
    verifyNever(() => decision.accept());
    await window.setCloseToTray(value: true);
    await closeRequest();
    verify(() => request.cancel()).called(1);
  });

  test('cooperative update shutdown bypasses the tray and closes once', () async {
    await window.setCloseToTray(value: true);
    await window.allowQuitForUpdate();
    shutdown.complete();
    await window.close();
    await closeRequest();
    verify(() => native.close()).called(1);
    verifyNever(() => request.cancel());
    verifyNever(() => native.hide());
  });

  testWidgets('tray stops frame scheduling without stopping background work or losing widget state', (tester) async {
    final key = GlobalKey<_ActivityProbeState>();
    await tester.pumpWidget(
      DesktopRenderActivity(
        activity: window,
        child: _ActivityProbe(key: key),
      ),
    );
    await tester.pump(const Duration(milliseconds: 100));
    final state = key.currentState!;
    expect(tester.binding.hasScheduledFrame, isTrue);

    (await window.setCloseToTray(value: true)).getOrThrow();
    await closeRequest();
    verify(() => request.cancel()).called(1);
    verify(() => native.hide()).called(1);
    await tester.pump();
    final ticks = state.animationTicks;
    final work = state.backgroundTicks;
    await tester.pump(const Duration(seconds: 2));
    expect(state.animationTicks, ticks);
    expect(tester.binding.hasScheduledFrame, isFalse);
    expect(state.backgroundTicks, greaterThan(work));

    await window.show();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    expect(key.currentState, same(state));
    expect(state.animationTicks, greaterThan(ticks));
    expect(tester.binding.hasScheduledFrame, isTrue);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  test('minimize suspends animations, blur does not, and restore resumes', () async {
    await native.emit(const WindowBlurredEvent(windowId: 1));
    expect(window.renderingEnabled.value, isTrue);
    await native.emit(const WindowMinimizedEvent(windowId: 1));
    expect(window.renderingEnabled.value, isFalse);
    await native.emit(const WindowRestoredEvent(windowId: 1));
    expect(window.renderingEnabled.value, isTrue);
  });

  test('failed hide keeps visible UI animations enabled', () async {
    when(() => native.hide()).thenThrow(PlatformException(code: 'hide_failed'));
    await expectLater(window.hide(), throwsA(isA<PlatformException>()));
    expect(window.renderingEnabled.value, isTrue);
  });

  test('close prevented by another operation keeps animations enabled', () async {
    when(() => request.isCancelled).thenReturn(true);
    await closeRequest();
    verifyNever(() => request.defer());
    expect(window.renderingEnabled.value, isTrue);
  });
}

class _ActivityProbe extends StatefulWidget {
  const _ActivityProbe({super.key});
  @override
  State<_ActivityProbe> createState() => _ActivityProbeState();
}

class _ActivityProbeState extends State<_ActivityProbe> with SingleTickerProviderStateMixin {
  late final AnimationController controller;
  late final Timer background;
  int animationTicks = 0;
  int backgroundTicks = 0;
  @override
  void initState() {
    super.initState();
    controller = AnimationController(vsync: this, duration: const Duration(seconds: 1))
      ..addListener(() => animationTicks++)
      ..repeat();
    background = Timer.periodic(const Duration(milliseconds: 100), (_) => backgroundTicks++);
  }

  @override
  void dispose() {
    controller.dispose();
    background.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => const SizedBox.shrink();
}
