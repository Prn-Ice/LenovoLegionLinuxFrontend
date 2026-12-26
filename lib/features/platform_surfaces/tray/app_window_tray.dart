import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:window_manager/window_manager.dart';

import '../../power/models/power_mode.dart';
import 'platform_tray.dart';
import 'tray_menu.dart';
import 'tray_quick_actions.dart';

/// Keeps the main window reachable through the desktop tray.
class AppWindowTray with WindowListener {
  AppWindowTray({
    required this._tray,
    required this._showWindow,
    required this._presentWindow,
    required this._hideWindow,
    required this._closeWindow,
    this._beforeQuit,
    this._onSelectPowerMode,
    this._onSetBatteryConservation,
    this._onSetRapidCharging,
    this._onAboutToShow,
  });

  final Future<void> Function()? _beforeQuit;
  final PlatformTray _tray;
  final Future<void> Function() _showWindow;
  final Future<void> Function() _presentWindow;
  final Future<void> Function() _hideWindow;
  final Future<void> Function() _closeWindow;
  final void Function(PowerMode mode)? _onSelectPowerMode;
  final void Function(bool enabled)? _onSetBatteryConservation;
  final void Function(bool enabled)? _onSetRapidCharging;
  final Future<bool> Function(int menuId)? _onAboutToShow;
  StreamSubscription<TrayRegistration>? _changes;
  TrayQuickActionsSnapshot _quickActions =
      const TrayQuickActionsSnapshot.empty();
  bool _hidden = false;
  bool _started = false;
  bool _disposed = false;
  bool _quitting = false;

  Future<void> start({required bool startHidden}) async {
    _hidden = startHidden;
    _started = true;
    final firstHost = Completer<void>();
    _changes = _tray.changes.listen((state) {
      if (state == TrayRegistration.hosted) {
        if (!firstHost.isCompleted) firstHost.complete();
      } else if (firstHost.isCompleted) {
        unawaited(_restoreWindow());
      }
    });
    final started = _tray.start(
      menu: _buildMenu(),
      onAboutToShow: _onAboutToShow,
    );
    if (!startHidden) return started;
    // Plasma may start its tray host after the desktop starts login apps.
    await firstHost.future.timeout(
      const Duration(seconds: 5),
      onTimeout: () {},
    );
    if (_tray.state != TrayRegistration.hosted) await _restoreWindow();
  }

  /// Replaces the tray menu when the confirmed quick-action state changes.
  Future<void> updateQuickActions(TrayQuickActionsSnapshot snapshot) async {
    if (_quitting || _disposed || snapshot == _quickActions) return;
    _quickActions = snapshot;
    if (!_started) return;
    try {
      await _tray.updateMenu(_buildMenu());
    } catch (error) {
      debugPrint('Could not update the desktop tray menu: $error');
    }
  }

  /// Shows and focuses the main window, e.g. to display a tray action failure.
  Future<void> presentWindow() => _presentAppWindow();

  List<TrayMenuItem> _buildMenu() => buildTrayMenuItems(
    snapshot: _quickActions,
    onOpen: _open,
    onQuit: _quit,
    onSelectPowerMode: _onSelectPowerMode,
    onSetBatteryConservation: _onSetBatteryConservation,
    onSetRapidCharging: _onSetRapidCharging,
  );

  @override
  void onWindowFocus() => _hidden = false;

  @override
  Future<void> onWindowClose() async {
    if (_quitting) return;
    if (_tray.state == TrayRegistration.hosted) {
      try {
        await _hideWindow();
        _hidden = true;
        if (_tray.state != TrayRegistration.hosted) await _restoreWindow();
        return;
      } catch (error) {
        debugPrint('Could not hide the app window: $error');
      }
    }

    await _quitApp();
  }

  void _open() => unawaited(_presentAppWindow());

  Future<void> _presentAppWindow() async {
    if (_quitting) return;
    try {
      await _presentWindow();
      _hidden = false;
    } catch (_) {
      await _restoreWindow(force: true);
    }
  }

  Future<void> _restoreWindow({bool force = false}) async {
    if (_quitting || (!_hidden && !force)) return;
    _hidden = false;
    try {
      await _showWindow();
    } catch (error) {
      debugPrint('Could not show the app window: $error');
    }
  }

  void _quit() => unawaited(_quitApp());

  Future<void> _quitApp() async {
    if (_quitting) return;
    _quitting = true;
    try {
      await _beforeQuit?.call();
      await _dispose();
      await _closeWindow();
    } catch (error) {
      _quitting = false;
      await _restoreWindow(force: true);
      debugPrint('Could not close the app window: $error');
    }
  }

  Future<void> _dispose() async {
    if (_disposed) return;
    _disposed = true;
    try {
      await _changes?.cancel();
      await _tray.dispose();
    } catch (error) {
      debugPrint('Could not close the desktop tray connection: $error');
    }
  }
}
