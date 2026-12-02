import 'package:flutter/services.dart';

/// Reports idle and resumed activity for the desktop seat used by the window.
class DesktopIdleMonitor {
  static const _channel = MethodChannel('io.github.prnice.legion/desktop_idle');
  int _watchId = 0;
  bool _watching = false;
  bool _idle = false;

  bool get isWatching => _watching;
  bool get isIdle => _idle;

  Future<bool> get available async {
    try {
      return await _channel.invokeMethod<bool>('available') ?? false;
    } on PlatformException {
      return false;
    } on MissingPluginException {
      return false;
    }
  }

  Future<void> watch(Duration timeout, void Function() changed) async {
    final watchId = ++_watchId;
    _idle = false;
    _watching = true;
    _channel.setMethodCallHandler((call) async {
      if (!_watching || call.arguments != watchId) return;
      switch (call.method) {
        case 'idled':
          _idle = true;
        case 'resumed':
          _idle = false;
        default:
          return;
      }
      changed();
    });
    try {
      if (await _configure(timeout) != true) {
        throw StateError('The desktop idle monitor is unavailable.');
      }
    } catch (_) {
      await stop();
      rethrow;
    }
  }

  Future<void> stop() async {
    if (!_watching) return;
    _watching = false;
    _idle = false;
    _channel.setMethodCallHandler(null);
    await _configure(Duration.zero);
  }

  Future<bool?> _configure(Duration timeout) => _channel.invokeMethod<bool>(
    'watch',
    {'milliseconds': timeout.inMilliseconds, 'generation': _watchId},
  );
}
