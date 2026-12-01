import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:window_manager/window_manager.dart';

import 'platform_tray.dart';
import 'tray_menu.dart';

/// Keeps the main window reachable through the desktop tray.
class AppWindowTray with WindowListener {
  AppWindowTray({
    required this._tray,
    required this._showWindow,
    required this._presentWindow,
    required this._hideWindow,
    required this._closeWindow,
  });

  final PlatformTray _tray;
  final Future<void> Function() _showWindow;
  final Future<void> Function() _presentWindow;
  final Future<void> Function() _hideWindow;
  final Future<void> Function() _closeWindow;
  StreamSubscription<TrayRegistration>? _changes;
  bool _hidden = false;
  bool _quitting = false;

  Future<void> start({required bool startHidden}) async {
    _hidden = startHidden;
    await _tray
        .start(
          menu: [
            TrayMenuItem(
              id: 1,
              label: 'Open',
              enabled: true,
              onActivate: _open,
            ),
            TrayMenuItem(
              id: 2,
              label: 'Quit',
              enabled: true,
              onActivate: _quit,
            ),
          ],
        )
        .timeout(const Duration(seconds: 3), onTimeout: () {});
    if (_quitting) return;

    _changes = _tray.changes.listen((state) {
      if (state != TrayRegistration.hosted) unawaited(_restoreWindow());
    });
    if (_tray.state != TrayRegistration.hosted) await _restoreWindow();
  }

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
      await _dispose();
      await _closeWindow();
    } catch (error) {
      _quitting = false;
      debugPrint('Could not close the app window: $error');
    }
  }

  Future<void> _dispose() async {
    try {
      await _changes?.cancel();
      await _tray.dispose();
    } catch (error) {
      debugPrint('Could not close the desktop tray connection: $error');
    }
  }
}
