import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:hive_ce_flutter/hive_flutter.dart';
import 'package:window_manager/window_manager.dart';
import 'package:yaru/yaru.dart';

import 'app/app.dart';
import 'app/view/package_power_prompt.dart';
import 'core/providers/window_polling.dart';
import 'features/analytics/models/sensor_record.dart';
import 'features/dashboard/providers/dashboard_readings_provider.dart';
import 'features/dashboard/repository/dashboard_readings_store.dart';
import 'features/lighting/providers/lighting_provider.dart';
import 'features/lighting/repository/keyboard_brightness_schedule_store.dart';
import 'features/lighting/repository/keyboard_idle_store.dart';
import 'features/navigation/bloc/navigation_event.dart';
import 'features/navigation/providers/navigation_provider.dart';
import 'features/navigation/view/navigation_shell.dart';
import 'features/platform_surfaces/notifications/desktop_notifications_provider.dart';
import 'features/platform_surfaces/tray/app_window_tray.dart';
import 'features/platform_surfaces/tray/dbus_tray_transport.dart';
import 'features/platform_surfaces/tray/platform_tray.dart';
import 'features/platform_surfaces/tray/tray_quick_actions.dart';
import 'features/sensors/repository/package_power_preferences.dart';
import 'features/settings/providers/settings_provider.dart';
import 'features/settings/repository/appearance_store.dart';
import 'features/settings/repository/background_telemetry_store.dart';
import 'features/settings/repository/desktop_notifications_store.dart';
import 'features/settings/repository/login_start_store.dart';

Future<void> main(List<String> args) async {
  WidgetsFlutterBinding.ensureInitialized();
  final window = await YaruWindow.ensureInitialized();
  await window.hideTitle();
  final startHidden = args.contains('--start-hidden');
  final container = await _openStoresAndCreateContainer();

  // GTK visibility controls display polling. On a tray launch, its first
  // visible event also lets NavigationShell show the package power prompt.
  final visibility = container.read(windowVisibleProvider.notifier);
  visibility.setVisible(!startHidden);
  final firstVisible = Completer<void>();
  const channel = EventChannel('io.github.prnice.legion/window_visibility');
  final visibleStates = channel.receiveBroadcastStream().cast<bool>();
  final windowChanges = visibleStates.listen((visible) {
    visibility.setVisible(visible);
    if (visible && !firstVisible.isCompleted) firstVisible.complete();
  });

  final tray = await _configureWindowTray(window, container, windowChanges);
  runApp(
    UncontrolledProviderScope(
      container: container,
      child: LegionFrontendApp(
        home: NavigationShell(
          onReady: (context, ref) async {
            if (startHidden) await firstVisible.future;
            if (context.mounted) await requestPackagePowerAccess(context, ref);
          },
        ),
      ),
    ),
  );
  unawaited(tray.start(startHidden: startHidden));
}

Future<ProviderContainer> _openStoresAndCreateContainer() async {
  await Hive.initFlutter();
  Hive.registerAdapter(SensorRecordAdapter());
  await Hive.openBox<SensorRecord>('sensor_records');
  await Hive.openBox<dynamic>('rgb_lighting');
  final preferences = await Hive.openBox<dynamic>('preferences');
  return ProviderContainer(
    overrides: [
      keyboardBrightnessScheduleStoreProvider.overrideWithValue(
        KeyboardBrightnessScheduleStore(preferences),
      ),
      keyboardIdleStoreProvider.overrideWithValue(
        KeyboardIdleStore(preferences),
      ),
      loginStartStoreProvider.overrideWithValue(
        LoginStartStore(Platform.environment),
      ),
      backgroundTelemetryStoreProvider.overrideWithValue(
        BackgroundTelemetryStore(preferences),
      ),
      desktopNotificationsStoreProvider.overrideWithValue(
        DesktopNotificationsStore(preferences),
      ),
      appearanceStoreProvider.overrideWithValue(AppearanceStore(preferences)),
      dashboardReadingsStoreProvider.overrideWithValue(
        DashboardReadingsStore(preferences),
      ),
      packagePowerPreferencesProvider.overrideWithValue(
        PackagePowerPreferences(preferences),
      ),
    ],
  );
}

Future<AppWindowTray> _configureWindowTray(
  YaruWindowInstance window,
  ProviderContainer container,
  StreamSubscription<bool> windowChanges,
) async {
  late final AppWindowTray tray;
  final quickActions = TrayQuickActionsBridge(
    container: container,
    onSnapshotChanged: (snapshot) => tray.updateQuickActions(snapshot),
    onActionFailed: (section) async {
      container
          .read(navigationBlocProvider.bloc)
          .add(NavigationSectionSelected(section));
      await tray.presentWindow();
    },
  );
  tray = AppWindowTray(
    tray: PlatformTray(DBusTrayTransport()),
    showWindow: window.show,
    presentWindow: windowManager.focus,
    hideWindow: window.hide,
    onSelectPowerMode: quickActions.selectPowerMode,
    onSetBatteryConservation: quickActions.setBatteryConservation,
    onSetRapidCharging: quickActions.setRapidCharging,
    onAboutToShow: quickActions.refreshBeforeShow,
    beforeQuit: () async {
      quickActions.dispose();
      if (container.read(desktopNotificationsProvider.exists)) {
        await container.read(desktopNotificationsProvider).close();
      }
      if (container.read(rgbLightingBlocProvider.exists)) {
        await container.read(rgbLightingBlocProvider.bloc).prepareToQuit();
      }
    },
    closeWindow: () async {
      await windowManager.destroy();
      await windowChanges.cancel();
    },
  );
  quickActions.start();
  await windowManager.ensureInitialized();
  windowManager.addListener(tray);
  await windowManager.setPreventClose(true);
  return tray;
}
