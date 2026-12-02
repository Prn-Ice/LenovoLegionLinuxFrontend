import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/misc.dart' show ProviderListenable;
import 'package:riverbloc/riverbloc.dart';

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

/// Stops the timer while disabled and requests a fresh reading when enabled.
class PollingSchedule {
  const PollingSchedule([this._enabled]);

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
