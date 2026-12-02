import 'package:flutter/services.dart';

/// Reports idle and resumed activity for the desktop seat used by the window.
class DesktopIdleMonitor {
  static const _channel = MethodChannel('io.github.prnice.legion/desktop_idle');
  int _generation = 0;

  Future<bool> get available async {
    try {
      return await _channel.invokeMethod<bool>('available') ?? false;
    } on MissingPluginException {
      return false;
    }
  }

  Future<void> watch(Duration timeout, void Function(bool idle) changed) async {
    final generation = ++_generation;
    _channel.setMethodCallHandler((call) async {
      if (call.arguments == generation) {
        if (call.method == 'idled') changed(true);
        if (call.method == 'resumed') changed(false);
      }
    });
    if (await _configure(timeout) != true) {
      throw StateError('The desktop idle monitor is unavailable.');
    }
  }

  Future<void> stop() async {
    ++_generation;
    _channel.setMethodCallHandler(null);
    await _configure(Duration.zero);
  }

  Future<bool?> _configure(Duration timeout) => _channel.invokeMethod<bool>(
    'watch',
    {'milliseconds': timeout.inMilliseconds, 'generation': _generation},
  );
}
