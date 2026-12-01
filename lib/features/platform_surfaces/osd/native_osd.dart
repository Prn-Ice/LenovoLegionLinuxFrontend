import 'package:flutter/services.dart';

import '../models/platform_event.dart';

enum OsdDelivery { shown, suppressed, unavailable }

/// Shows a temporary popup through the Linux runner.
class NativeOsd {
  NativeOsd({MethodChannel? channel})
    : _channel =
          channel ??
          const MethodChannel('io.github.prnice.legion/platform_osd');

  final MethodChannel _channel;
  bool _disposed = false;
  Future<void>? _disposal;

  /// The Linux runner supports popup placement on X11.
  Future<bool> isSupported() async {
    if (_disposed) return false;
    try {
      return await _channel.invokeMethod<bool>('capabilities') ?? false;
    } on MissingPluginException {
      return false;
    } on PlatformException {
      return false;
    }
  }

  Future<OsdDelivery> showConfirmed(
    PlatformEvent event, {
    required bool enabled,
    required bool mainWindowVisible,
    Duration duration = const Duration(seconds: 2),
  }) async {
    if (_disposed || !enabled || mainWindowVisible) {
      return OsdDelivery.suppressed;
    }
    final value = event.displayValue;
    if (value == null) return OsdDelivery.suppressed;
    try {
      final shown = await _channel.invokeMethod<bool>('show', {
        'title': event.title,
        'value': String.fromCharCodes(value.runes.take(240)),
        'durationMs': duration.inMilliseconds.clamp(500, 5000),
      });
      return shown == true ? OsdDelivery.shown : OsdDelivery.unavailable;
    } on MissingPluginException {
      return OsdDelivery.unavailable;
    } on PlatformException {
      return OsdDelivery.unavailable;
    }
  }

  /// Also call when the preference is disabled or the main window is revealed.
  Future<void> hide() async {
    if (_disposed) return;
    await _hide();
  }

  Future<void> _hide() async {
    try {
      await _channel.invokeMethod<void>('hide');
    } on MissingPluginException {
      // Unsupported platforms have no owned popup to release.
    } on PlatformException {
      // Native teardown remains responsible for releasing its popup and timer.
    }
  }

  Future<void> dispose() {
    if (_disposal != null) return _disposal!;
    _disposed = true;
    return _disposal = _hide();
  }
}
