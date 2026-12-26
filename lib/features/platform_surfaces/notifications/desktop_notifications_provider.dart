import 'dart:async';

import 'package:riverbloc/riverbloc.dart';

import '../../../core/providers/window_polling.dart';
import '../../fans/providers/fans_provider.dart';
import '../../power/providers/power_provider.dart';
import '../../settings/providers/settings_provider.dart';
import 'desktop_notifications.dart';
import 'power_and_fan_change_detector.dart';

final desktopNotificationsProvider = Provider<DesktopNotifications>((ref) {
  final service = DesktopNotifications(
    checkSessionLocked: queryDesktopSessionLocked,
  );
  ref.onDispose(() => unawaited(service.close()));
  return service;
});

/// Watches confirmed power-mode and fan-boost changes while desktop
/// notifications are enabled and forwards events when the window is hidden.
final desktopNotificationsRuntimeProvider = Provider.autoDispose<void>((ref) {
  final enabled = ref.watch(
    settingsBlocProvider.select((state) => state.desktopNotifications),
  );
  if (!enabled) return;

  final notifications = ref.watch(desktopNotificationsProvider);
  final detector = PowerAndFanChangeDetector();
  // Seed current confirmed values so enabling notifications never announces
  // the already-active mode or fan setting.
  detector.observePower(ref.read(powerBlocProvider));
  detector.observeFans(ref.read(fansBlocProvider));

  ref.listen(powerBlocProvider, (_, next) {
    final event = detector.observePower(next);
    if (event != null) {
      unawaited(
        notifications.show(
          event,
          enabled: true,
          resultVisible: ref.read(windowVisibleProvider),
        ),
      );
    }
  });

  ref.listen(fansBlocProvider, (_, next) {
    final event = detector.observeFans(next);
    if (event != null) {
      unawaited(
        notifications.show(
          event,
          enabled: true,
          resultVisible: ref.read(windowVisibleProvider),
        ),
      );
    }
  });
});
