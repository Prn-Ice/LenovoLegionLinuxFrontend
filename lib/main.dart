import 'dart:async';
import 'dart:io';

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:hive_ce_flutter/hive_flutter.dart';
import 'package:yaru/yaru.dart';
import 'package:window_manager/window_manager.dart';

import 'app/app.dart';
import 'app/view/package_power_prompt.dart';
import 'features/lighting/providers/lighting_provider.dart';
import 'features/lighting/repository/keyboard_idle_store.dart';
import 'features/navigation/view/navigation_shell.dart';
import 'features/analytics/models/sensor_record.dart';
import 'features/dashboard/providers/dashboard_readings_provider.dart';
import 'features/dashboard/repository/dashboard_readings_store.dart';
import 'features/platform_surfaces/tray/app_window_tray.dart';
import 'features/platform_surfaces/tray/dbus_tray_transport.dart';
import 'features/platform_surfaces/tray/platform_tray.dart';
import 'features/sensors/repository/package_power_preferences.dart';
import 'features/settings/providers/settings_provider.dart';
import 'features/settings/repository/appearance_store.dart';
import 'features/settings/repository/login_start_store.dart';

Future<void> main(List<String> args) async {
  WidgetsFlutterBinding.ensureInitialized();
  final window = await YaruWindow.ensureInitialized();
  await window.hideTitle();
  final startHidden = args.contains('--start-hidden');
  await Hive.initFlutter();
  Hive.registerAdapter(SensorRecordAdapter());
  await Hive.openBox<SensorRecord>('sensor_records');
  await Hive.openBox<dynamic>('rgb_lighting');
  final preferences = await Hive.openBox<dynamic>('preferences');
  final container = ProviderContainer(
    overrides: [
      keyboardIdleStoreProvider.overrideWithValue(
        KeyboardIdleStore(preferences),
      ),
      loginStartStoreProvider.overrideWithValue(
        LoginStartStore(Platform.environment),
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
  final trayTransport = DBusTrayTransport();
  final tray = AppWindowTray(
    tray: PlatformTray(trayTransport),
    showWindow: window.show,
    presentWindow: windowManager.focus,
    hideWindow: window.hide,
    beforeQuit: () async {
      if (container.read(rgbLightingBlocProvider.exists)) {
        await container.read(rgbLightingBlocProvider.bloc).prepareToQuit();
      }
    },
    closeWindow: windowManager.destroy,
  );
  await windowManager.ensureInitialized();
  windowManager.addListener(tray);
  await windowManager.setPreventClose(true);
  runApp(
    UncontrolledProviderScope(
      container: container,
      child: LegionFrontendApp(
        home: NavigationShell(
          onReady: (context, ref) async {
            if (startHidden) await _waitForVisibleWindow(window);
            if (context.mounted) await requestPackagePowerAccess(context, ref);
          },
        ),
      ),
    ),
  );
  unawaited(tray.start(startHidden: startHidden));
}

Future<void> _waitForVisibleWindow(YaruWindowInstance window) async {
  final visible = Completer<void>();
  final changes = window.states().listen((state) {
    if (state.isVisible == true && !visible.isCompleted) visible.complete();
  });
  try {
    if ((await window.state()).isVisible != true) await visible.future;
  } finally {
    await changes.cancel();
  }
}
