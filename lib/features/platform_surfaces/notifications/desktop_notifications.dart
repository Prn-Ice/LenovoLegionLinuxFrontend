import 'dart:async';
import 'dart:io';

import 'package:dbus/dbus.dart';

import '../models/platform_event.dart';

const _desktopEntry = 'io.github.prnice.legion_linux_frontend';
const _notificationTimeoutMs = 2500;

enum NotificationDelivery { sent, suppressed, unavailable, disposed }

/// Sends notifications over the session bus. The first send opens the connection.
class DesktopNotifications {
  DesktopNotifications({
    DBusClient Function()? createClient,
    this._checkSessionLocked,
    String? appIcon,
  }) : _createClient = createClient ?? DBusClient.session,
       _appIcon = appIcon ?? _resolveAppIcon();

  final DBusClient Function() _createClient;
  final Future<bool> Function(DBusClient client)? _checkSessionLocked;
  final String _appIcon;
  DBusClient? _client;
  String? _serverOwner;
  final Map<Type, int> _replacementIds = {};
  Future<void> _pending = Future.value();
  Future<void>? _closing;
  Completer<void>? _activeOperation;
  bool _disposed = false;

  /// Sends a change when notifications are enabled and the result is out of view.
  Future<NotificationDelivery> show(
    PlatformEvent event, {
    bool enabled = false,
    bool resultVisible = true,
  }) {
    if (_disposed) return Future.value(NotificationDelivery.disposed);
    final content = _content(event);
    if (!enabled || resultVisible || content == null) {
      return Future.value(NotificationDelivery.suppressed);
    }
    final result = _pending.then((_) => _send(event.runtimeType, content));
    _pending = result.then((_) {});
    return result;
  }

  Future<NotificationDelivery> _send(
    Type kind,
    ({String summary, String body}) content,
  ) async {
    if (_disposed) return NotificationDelivery.disposed;
    try {
      final client = _client ??= _createClient();
      if (_checkSessionLocked != null) {
        var locked = false;
        try {
          locked = await _untilDisposed(_checkSessionLocked(client));
        } catch (_) {
          if (_disposed) return NotificationDelivery.disposed;
          // Missing screensaver services must not block notifications.
          locked = false;
        }
        if (_disposed) return NotificationDelivery.disposed;
        if (locked) return NotificationDelivery.suppressed;
      }

      // A restarted notification server assigns its own replacement IDs.
      final owner = await _untilDisposed(
        client.getNameOwner('org.freedesktop.Notifications'),
      );
      if (_disposed) return NotificationDelivery.disposed;
      if (owner != _serverOwner) {
        _serverOwner = owner;
        _replacementIds.clear();
      }
      if (owner == null) return NotificationDelivery.unavailable;
      final response = await _untilDisposed(
        client.callMethod(
          destination: owner,
          path: DBusObjectPath('/org/freedesktop/Notifications'),
          interface: 'org.freedesktop.Notifications',
          name: 'Notify',
          values: [
            const DBusString('Legion'),
            DBusUint32(_replacementIds[kind] ?? 0),
            DBusString(_appIcon),
            DBusString(content.summary),
            DBusString(_escapeBody(content.body)),
            DBusArray.string([]),
            DBusDict.stringVariant({
              'desktop-entry': const DBusString(_desktopEntry),
              'category': const DBusString('device'),
              'transient': const DBusBoolean(true),
            }),
            const DBusInt32(_notificationTimeoutMs),
          ],
          replySignature: DBusSignature('u'),
          noAutoStart: true,
        ),
      );
      if (_disposed) return NotificationDelivery.disposed;
      _replacementIds[kind] =
          (response.returnValues.single as DBusUint32).value;
      return NotificationDelivery.sent;
    } catch (_) {
      _replacementIds.clear();
      _serverOwner = null;
      final client = _client;
      _client = null;
      if (client != null) {
        try {
          await client.close();
        } catch (_) {
          // Desktop feedback must not turn a completed hardware action into an error.
        }
      }
      return _disposed
          ? NotificationDelivery.disposed
          : NotificationDelivery.unavailable;
    }
  }

  // dbus 0.8.0 close() does not complete outstanding method completers.
  // Use a per-operation signal so completed calls never retain listeners until close().
  Future<T> _untilDisposed<T>(Future<T> operation) {
    if (_disposed) {
      unawaited(operation.then<void>((_) {}, onError: (Object _) {}));
      return Future<T>.error(StateError('Disposed'));
    }
    final cancel = Completer<void>();
    _activeOperation = cancel;
    final result = Completer<T>();

    operation.then(
      (value) {
        if (!result.isCompleted) result.complete(value);
      },
      onError: (Object error, StackTrace stack) {
        if (!result.isCompleted) result.completeError(error, stack);
      },
    );
    cancel.future.then((_) {
      if (!result.isCompleted) {
        result.completeError(StateError('Disposed'));
      }
    });

    return result.future.whenComplete(() {
      if (identical(_activeOperation, cancel)) {
        _activeOperation = null;
      }
    });
  }

  /// Closes the bus connection and cancels queued notifications.
  Future<void> close() => _closing ??= _close();

  Future<void> _close() async {
    _disposed = true;
    final active = _activeOperation;
    _activeOperation = null;
    if (active != null && !active.isCompleted) active.complete();
    final client = _client;
    _client = null;
    _replacementIds.clear();
    try {
      if (client != null) await client.close();
    } finally {
      await _pending;
    }
  }
}

/// Checks whether the desktop screen locker reports an active lock on the
/// session bus. Checks the freedesktop interface (KDE Plasma) first, then
/// GNOME Shell's screensaver interface.
Future<bool> queryDesktopSessionLocked(DBusClient client) async {
  const endpoints = [
    (
      service: 'org.freedesktop.ScreenSaver',
      path: '/org/freedesktop/ScreenSaver',
      interface: 'org.freedesktop.ScreenSaver',
    ),
    (
      service: 'org.gnome.ScreenSaver',
      path: '/org/gnome/ScreenSaver',
      interface: 'org.gnome.ScreenSaver',
    ),
  ];

  for (final endpoint in endpoints) {
    try {
      final owner = await client
          .getNameOwner(endpoint.service)
          .timeout(const Duration(milliseconds: 500));
      if (owner == null) continue;
      final response = await client
          .callMethod(
            destination: owner,
            path: DBusObjectPath(endpoint.path),
            interface: endpoint.interface,
            name: 'GetActive',
            replySignature: DBusSignature('b'),
            noAutoStart: true,
          )
          .timeout(const Duration(milliseconds: 500));
      if (response.returnValues.single.asBoolean()) return true;
    } catch (_) {
      // GNOME returns NotSupported on org.freedesktop.ScreenSaver.GetActive.
      continue;
    }
  }
  return false;
}

String _resolveAppIcon() {
  final bundled = File(Platform.resolvedExecutable).parent.uri
      .resolve('data/flutter_assets/assets/branding/legion_app.png');
  return bundled.isScheme('file') && File.fromUri(bundled).existsSync()
      ? bundled.toString()
      : _desktopEntry;
}

String _escapeBody(String text) => text
    .replaceAll('&', '&amp;')
    .replaceAll('<', '&lt;')
    .replaceAll('>', '&gt;')
    .replaceAll('"', '&quot;')
    .replaceAll("'", '&apos;');

({String summary, String body})? _content(PlatformEvent event) {
  final value = event.displayValue;
  if (value == null) return null;
  return switch (event) {
    PowerModeChanged() => (
      summary: '${event.title}: $value',
      body: _powerModeDescription(event),
    ),
    FanBoostChanged(:final enabled) => (
      summary: 'Fan boost ${enabled == true ? 'enabled' : 'disabled'}',
      body: enabled == true
          ? 'Fans run at maximum speed.'
          : 'Fans returned to automatic control.',
    ),
    KeyboardBrightnessChanged() => (
      summary: '${event.title}: $value',
      body: '',
    ),
    AutomationChanged() => (summary: event.title, body: value),
  };
}

String _powerModeDescription(PowerModeChanged event) {
  final raw = event.powerModeValue?.trim().toLowerCase();
  final key = (raw != null && raw.isNotEmpty)
      ? raw
      : event.label?.trim().toLowerCase();
  return switch (key) {
    'quiet' ||
    'low-power' ||
    'power-saver' => 'Keeps heat, noise, and power use low.',
    'balanced' => 'Balances performance and power use.',
    'performance' => 'Uses more power and cooling for sustained speed.',
    'max-power' ||
    'extreme' => 'Allows the highest performance exposed by the controller.',
    'balanced-performance' ||
    'custom' => 'Uses your controller-provided power and thermal limits.',
    _ => '',
  };
}
