import 'package:equatable/equatable.dart';
import 'package:material_ui/material_ui.dart';
import 'package:yaru/yaru.dart';

import '../models/fan_visual_style.dart';

class SettingsState extends Equatable {
  const SettingsState({
    required this.themeMode,
    required this.yaruVariant,
    this.fanVisualStyle = FanVisualStyle.flat,
    this.accentFollowsPowerMode = false,
    this.appearanceErrorMessage,
    this.backgroundTelemetry = false,
    this.telemetryErrorMessage,
    this.desktopNotifications = false,
    this.notificationsErrorMessage,
    this.startAtLogin,
    this.loginErrorMessage,
  });

  factory SettingsState.initial() =>
      const SettingsState(themeMode: ThemeMode.system, yaruVariant: null);

  static const _unset = Object();

  final ThemeMode themeMode;
  final YaruVariant? yaruVariant;
  final FanVisualStyle fanVisualStyle;
  final bool accentFollowsPowerMode;
  final String? appearanceErrorMessage;
  final bool backgroundTelemetry;
  final String? telemetryErrorMessage;
  final bool desktopNotifications;
  final String? notificationsErrorMessage;
  final bool? startAtLogin;
  final String? loginErrorMessage;

  SettingsState copyWith({
    ThemeMode? themeMode,
    Object? yaruVariant = _unset,
    FanVisualStyle? fanVisualStyle,
    bool? accentFollowsPowerMode,
    Object? appearanceErrorMessage = _unset,
    bool? backgroundTelemetry,
    Object? telemetryErrorMessage = _unset,
    bool? desktopNotifications,
    Object? notificationsErrorMessage = _unset,
    Object? startAtLogin = _unset,
    Object? loginErrorMessage = _unset,
  }) => SettingsState(
    themeMode: themeMode ?? this.themeMode,
    fanVisualStyle: fanVisualStyle ?? this.fanVisualStyle,
    backgroundTelemetry: backgroundTelemetry ?? this.backgroundTelemetry,
    telemetryErrorMessage: telemetryErrorMessage == _unset
        ? this.telemetryErrorMessage
        : telemetryErrorMessage as String?,
    desktopNotifications: desktopNotifications ?? this.desktopNotifications,
    notificationsErrorMessage: notificationsErrorMessage == _unset
        ? this.notificationsErrorMessage
        : notificationsErrorMessage as String?,
    startAtLogin: startAtLogin == _unset
        ? this.startAtLogin
        : startAtLogin as bool?,
    loginErrorMessage: loginErrorMessage == _unset
        ? this.loginErrorMessage
        : loginErrorMessage as String?,
    yaruVariant: yaruVariant == _unset
        ? this.yaruVariant
        : yaruVariant as YaruVariant?,
    accentFollowsPowerMode:
        accentFollowsPowerMode ?? this.accentFollowsPowerMode,
    appearanceErrorMessage: appearanceErrorMessage == _unset
        ? this.appearanceErrorMessage
        : appearanceErrorMessage as String?,
  );

  @override
  List<Object?> get props => [
    themeMode,
    yaruVariant,
    fanVisualStyle,
    accentFollowsPowerMode,
    appearanceErrorMessage,
    backgroundTelemetry,
    telemetryErrorMessage,
    desktopNotifications,
    notificationsErrorMessage,
    startAtLogin,
    loginErrorMessage,
  ];
}
