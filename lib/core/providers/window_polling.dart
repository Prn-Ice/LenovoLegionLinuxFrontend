// Dashboard and other live views use windowPollingProvider to refresh readings
// while the window is visible. The telemetry recorder uses its own schedule
// so it can also run when the user enables background recording.

import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/misc.dart' show ProviderListenable;
import 'package:riverbloc/riverbloc.dart';

/// At startup, main sets this from the launch mode (visible or in the tray).
/// It then forwards visibility changes from the GTK window.
final windowVisibleProvider = NotifierProvider<WindowVisibility, bool>(
  WindowVisibility.new,
);

class WindowVisibility extends Notifier<bool> {
  @override
  bool build() => true;

  void setVisible(bool visible) => state = visible;
}

final windowPollingProvider = Provider(
  (ref) => PollingSchedule.whileEnabled(ref, windowVisibleProvider),
);

/// Lets each caller choose its polling interval and share the rule for when
/// to poll. A schedule created with no arguments always allows polling.
class PollingSchedule {
  const PollingSchedule([this._enabled]);

  /// Follows [enabled] so each timer can pause and resume while its Bloc keeps
  /// its state. The provider owns the shared [ValueNotifier].
  factory PollingSchedule.whileEnabled(
    Ref ref,
    ProviderListenable<bool> enabled,
  ) {
    final value = ValueNotifier(ref.read(enabled));
    ref.listen(enabled, (_, next) => value.value = next);
    ref.onDispose(value.dispose);
    return PollingSchedule(value);
  }

  final ValueListenable<bool>? _enabled;
  bool get isEnabled => _enabled?.value ?? true;

  /// Calls [tick] after each [interval] while enabled. Disabling the schedule
  /// stops future ticks. A reading already underway can finish. Enabling it
  /// again calls [tick] immediately so the view shows a fresh reading.
  ///
  /// Each call owns a timer and returns a callback that cancels it and removes
  /// its listener. The Bloc calls that callback when it stops polling or closes.
  VoidCallback every(Duration interval, VoidCallback tick) {
    Timer? timer;
    void start() => timer = Timer.periodic(interval, (_) => tick());
    void visibilityChanged() {
      timer?.cancel();
      if (isEnabled) {
        start();
        tick();
      }
    }

    if (isEnabled) start();
    _enabled?.addListener(visibilityChanged);
    return () {
      timer?.cancel();
      _enabled?.removeListener(visibilityChanged);
    };
  }
}
