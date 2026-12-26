import 'package:riverbloc/riverbloc.dart';

import '../repository/appearance_store.dart';
import '../repository/background_telemetry_store.dart';
import '../repository/desktop_notifications_store.dart';
import '../repository/login_start_store.dart';
import 'settings_event.dart';
import 'settings_state.dart';

class SettingsBloc extends Bloc<SettingsEvent, SettingsState> {
  SettingsBloc({
    AppearanceStore? appearanceStore,
    BackgroundTelemetryStore? telemetryStore,
    DesktopNotificationsStore? notificationsStore,
    LoginStartStore? loginStartStore,
  }) : _appearanceStore = appearanceStore,
       super(
         _loadSettings(appearanceStore, loginStartStore).copyWith(
           backgroundTelemetry: telemetryStore?.enabled,
           desktopNotifications: notificationsStore?.enabled,
         ),
       ) {
    on<SettingsEvent>((event, emit) async {
      switch (event) {
        case AppearanceChanged():
          await _onAppearanceChanged(event, emit);
        case BackgroundTelemetryChanged():
          try {
            await telemetryStore?.save(event.enabled);
            emit(
              state.copyWith(
                backgroundTelemetry: event.enabled,
                telemetryErrorMessage: null,
              ),
            );
          } catch (error) {
            emit(
              state.copyWith(
                telemetryErrorMessage:
                    "Could not save the background recording setting. Check that the app data folder is writable and try again.\n$error",
              ),
            );
          }
        case DesktopNotificationsChanged():
          try {
            await notificationsStore?.save(event.enabled);
            emit(
              state.copyWith(
                desktopNotifications: event.enabled,
                notificationsErrorMessage: null,
              ),
            );
          } catch (error) {
            emit(
              state.copyWith(
                notificationsErrorMessage:
                    'Could not save the desktop notifications setting. Check that the app data folder is writable and try again.\n$error',
              ),
            );
          }
        case LoginStartChanged():
          emit(state.copyWith(loginErrorMessage: null));
          try {
            final enabled = loginStartStore?.setEnabled(event.enabled);
            emit(state.copyWith(startAtLogin: enabled));
          } catch (error) {
            emit(
              state.copyWith(
                loginErrorMessage:
                    'Could not change Start at login. Check that your autostart folder is writable, then try again.\n$error',
              ),
            );
          }
      }
    }, transformer: (events, mapper) => events.asyncExpand(mapper));
  }

  final AppearanceStore? _appearanceStore;

  static SettingsState _loadSettings(
    AppearanceStore? appearance,
    LoginStartStore? login,
  ) {
    final state = _initialState(appearance);
    try {
      return state.copyWith(startAtLogin: login?.load(refreshPath: true));
    } catch (error) {
      return state.copyWith(
        loginErrorMessage:
            'Could not read Start at login. Check your autostart folder permissions, then reopen the app.\n$error',
      );
    }
  }

  static SettingsState _initialState(AppearanceStore? store) {
    try {
      return store?.load() ?? SettingsState.initial();
    } catch (error) {
      return SettingsState.initial().copyWith(
        appearanceErrorMessage:
            'Could not load appearance preferences. System appearance '
            'is being used. Check that your application data is readable, then '
            'restart the app. Technical details: $error',
      );
    }
  }

  Future<void> _onAppearanceChanged(
    AppearanceChanged event,
    Emitter<SettingsState> emit,
  ) async {
    final next = switch (event) {
      ThemeModeChanged() => state.copyWith(themeMode: event.themeMode),
      YaruVariantChanged() => state.copyWith(yaruVariant: event.variant),
      FanVisualStyleChanged() => state.copyWith(fanVisualStyle: event.style),
      AccentFollowsPowerModeChanged() => state.copyWith(
        accentFollowsPowerMode: event.enabled,
      ),
    };
    emit(state.copyWith(appearanceErrorMessage: null));
    try {
      await _appearanceStore?.save(next);
      if (emit.isDone) return;
      emit(next.copyWith(appearanceErrorMessage: null));
    } catch (error) {
      if (emit.isDone) return;
      emit(
        state.copyWith(
          appearanceErrorMessage:
              'Could not save appearance preferences. Your previous appearance '
              'is unchanged. Check free disk space and that your application data '
              'is writable, then try the change again. Technical details: $error',
        ),
      );
    }
  }
}
