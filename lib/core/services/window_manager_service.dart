import 'dart:ffi';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:logger/logger.dart';
import 'package:plug_agente/core/constants/app_constants.dart';
import 'package:plug_agente/core/constants/window_constraints.dart';
import 'package:plug_agente/core/constants/window_timings.dart';
import 'package:plug_agente/core/di/service_locator.dart';
import 'package:plug_agente/core/services/i_window_manager_service.dart';
import 'package:result_dart/result_dart.dart';
import 'package:window_manager/window_manager.dart';

class WindowManagerService implements IDesktopWindowService, IWindowRenderActivity {
  WindowManagerService({Future<Window> Function()? resolveWindow, Future<void> Function()? shutdown})
    : _resolveWindow = resolveWindow ?? _runnerWindow,
      _shutdown = shutdown ?? shutdownApp;

  final Future<Window> Function() _resolveWindow;
  final Future<void> Function() _shutdown;
  late Window _window;
  ListenerId? _listener;

  static Future<Window> _runnerWindow() async {
    // GetActiveWindow cannot identify the hidden runner at auto-start.
    const channel = MethodChannel('plug_agente/runtime');
    final handle = await channel.invokeMethod<int>('getWindowHandle');
    if (handle == null || handle == 0) throw StateError('Missing runner window handle.');
    final window = Window.createWithNativeWindow(Pointer<Void>.fromAddress(handle));
    if (window == null) throw StateError('Failed to attach to the runner window.');
    return window;
  }

  final Logger _logger = Logger();
  final ValueNotifier<bool> _renderingEnabled = ValueNotifier(true);

  @override
  ValueListenable<bool> get renderingEnabled => _renderingEnabled;
  bool _isInitialized = false;
  bool _minimizeToTray = false;
  bool _closeToTray = false;
  bool _isClosing = false;
  bool _isShutdownInProgress = false;

  VoidCallback? _onMinimize;
  VoidCallback? _onClose;
  VoidCallback? _onFocus;

  @override
  Future<void> initialize({
    ui.Size? size,
    ui.Size? minimumSize,
    bool center = true,
    String? title,
    bool startMinimized = false,
  }) async {
    final windowTitle = title ?? AppConstants.appName;
    if (_isInitialized) return;

    _window = await _resolveWindow();
    final defaultMinimumSize = minimumSize ?? WindowConstraints.getMainWindowMinSize();
    _window
      ..titleBarStyle = TitleBarStyle.normal
      ..setSize((size ?? const ui.Size(1280, 800)).toNative(), false)
      ..minimumSize = defaultMinimumSize.toNative()
      ..backgroundColor = const ui.Color(0x00000000).toNative()
      ..isVisibleInTaskbar = !startMinimized
      ..title = windowTitle;
    if (center) _window.center();

    if (startMinimized) {
      await _ensureWindowHiddenAtStartup();
    } else {
      await show();
    }
    final listener = _window.addListener(_onWindowEvent);
    if (listener == 0) throw StateError('Failed to subscribe to window events.');
    _listener = listener;
    _isInitialized = true;

    _logger.i(
      'Window manager initialized - minimum size: ${defaultMinimumSize.width}x${defaultMinimumSize.height}',
    );
  }

  Future<void> _ensureWindowHiddenAtStartup() async {
    _window.isVisibleInTaskbar = false;
    _window.hide();

    for (var attempt = 1; attempt <= WindowTimings.startupHideRetryCount; attempt++) {
      await Future<void>.delayed(WindowTimings.startupHideRetryDelay);
      final isVisible = _window.isVisible;

      if (!isVisible) {
        _renderingEnabled.value = false;
        _logger.i('Application started minimized - window hidden');
        return;
      }

      _logger.w(
        'Window visible at minimized startup (attempt $attempt), forcing hide again...',
      );
      _window.hide();
      _window.isVisibleInTaskbar = false;
      final isMinimized = _window.isMinimized;
      if (!isMinimized) {
        _window.minimize();
      }
    }

    final isStillVisible = _window.isVisible;
    if (isStillVisible) {
      _logger.e(
        'Failed to hide window at minimized startup after '
        '${WindowTimings.startupHideRetryCount} attempts',
      );
    }
  }

  void setCallbacks({
    VoidCallback? onMinimize,
    VoidCallback? onClose,
    VoidCallback? onFocus,
  }) {
    _onMinimize = onMinimize;
    _onClose = onClose;
    _onFocus = onFocus;
  }

  @override
  Future<Result<Unit>> setMinimizeToTray({required bool value}) async {
    _minimizeToTray = value;
    _logger.d('Minimize to tray: $value');
    return const Success(unit);
  }

  @override
  Future<Result<Unit>> setCloseToTray({required bool value}) async {
    // A single listener votes on each request using the current preference.
    _closeToTray = value;
    return const Success(unit);
  }

  @override
  Future<void> show() async {
    try {
      _logger.i('Showing window...');

      _window.isVisibleInTaskbar = true;

      if (_window.isMinimized) {
        _window.restore();
        await Future<void>.delayed(WindowTimings.showRestoreDelay);
      }

      _window.show();
      _renderingEnabled.value = true;
      _window.focus();
    } on Exception catch (error, stackTrace) {
      _logger.e('Failed to show window', error: error, stackTrace: stackTrace);
      try {
        _window.restore();
        await Future<void>.delayed(WindowTimings.showRestoreDelay);
        _window.show();
        _renderingEnabled.value = true;
        _window.focus();
      } on Exception catch (retryError) {
        _logger.e('Critical error showing window', error: retryError);
        rethrow;
      }
    }
  }

  Future<void> restore() async {
    _window.restore();
    await Future<void>.delayed(WindowTimings.showRestoreDelay);
    await show();
  }

  Future<void> hide() async {
    _window.hide();
    _renderingEnabled.value = false;
  }

  Future<void> minimize() async {
    _window.minimize();
  }

  Future<void> maximize() async {
    if (_window.isMaximized) {
      _window.unmaximize();
    } else {
      _window.maximize();
    }
  }

  /// Sends a normal title-bar close request, subject to the tray preference.
  void requestWindowClose() {
    if (!_window.close()) throw Exception('Window close request failed.');
  }

  @override
  Future<void> close() async {
    if (_isShutdownInProgress) return;
    _isShutdownInProgress = true;
    _isClosing = true;
    try {
      await _shutdown();
      if (!_isInitialized) exit(0);
      requestWindowClose();
    } on Exception catch (error, stackTrace) {
      _logger.e('Failed to close application', error: error, stackTrace: stackTrace);
      exit(0);
    }
  }

  Future<void> allowQuitForUpdate() async {
    _isClosing = true;
    _closeToTray = false;
  }

  Future<void> setTitle(String title) async {
    _window.title = title;
  }

  @override
  Future<bool> isVisible() async {
    return _window.isVisible;
  }

  Future<bool> isMinimized() async {
    return _window.isMinimized;
  }

  Future<bool> isFocused() async {
    return _window.isFocused;
  }

  Future<void> _onWindowEvent(WindowEvent event) async {
    switch (event) {
      case WindowCloseRequestedEvent(:final request):
        if (_isClosing || request.isCancelled || !request.isCancelable) return;
        if (_closeToTray) {
          if (request.cancel()) await _hideToTray();
          return;
        }
        // Approve this request only after shutdown. A second close would
        // share the pending native request rather than submit a new one.
        final decision = request.defer();
        if (decision == null) return;
        _isClosing = true;
        _isShutdownInProgress = true;
        try {
          _onClose?.call();
          await _shutdown();
          decision.accept();
        } on Object catch (error, stackTrace) {
          decision.cancel();
          _isClosing = false;
          _isShutdownInProgress = false;
          _logger.e('Failed to shut down application', error: error, stackTrace: stackTrace);
        }
      case WindowFocusedEvent():
        _onFocus?.call();
      case WindowMinimizedEvent():
        _renderingEnabled.value = false;
        if (_minimizeToTray) await _hideToTray();
        _onMinimize?.call();
      case WindowRestoredEvent() || WindowMaximizedEvent():
        _renderingEnabled.value = true;
      default:
        break;
    }
  }

  Future<void> _hideToTray() async {
    try {
      await hide();
      _window.isVisibleInTaskbar = false;
    } on Exception catch (error, stackTrace) {
      _logger.e('Failed to hide window to tray', error: error, stackTrace: stackTrace);
      await show();
    }
  }

  void dispose() {
    final listener = _listener;
    if (listener != null) _window.removeListener(listener);
    _renderingEnabled.dispose();
  }
}
