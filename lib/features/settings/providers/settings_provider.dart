import 'package:riverbloc/riverbloc.dart';

import '../bloc/settings_bloc.dart';
import '../bloc/settings_state.dart';
import '../repository/appearance_store.dart';
import '../repository/background_telemetry_store.dart';
import '../repository/desktop_notifications_store.dart';
import '../repository/login_start_store.dart';

// main supplies the opened Hive store. Tests can keep in-memory preferences.
final appearanceStoreProvider = Provider<AppearanceStore?>((ref) => null);
final backgroundTelemetryStoreProvider = Provider<BackgroundTelemetryStore?>(
  (ref) => null,
);
final desktopNotificationsStoreProvider = Provider<DesktopNotificationsStore?>(
  (ref) => null,
);
final loginStartStoreProvider = Provider<LoginStartStore?>((ref) => null);

final settingsBlocProvider =
    BlocProvider.autoDispose<SettingsBloc, SettingsState>((ref) {
      return SettingsBloc(
        appearanceStore: ref.watch(appearanceStoreProvider),
        telemetryStore: ref.watch(backgroundTelemetryStoreProvider),
        notificationsStore: ref.watch(desktopNotificationsStoreProvider),
        loginStartStore: ref.watch(loginStartStoreProvider),
      );
    });
