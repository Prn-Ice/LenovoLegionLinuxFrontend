import 'package:equatable/equatable.dart';
import 'package:material_ui/material_ui.dart';
import 'package:yaru/yaru.dart';

class SettingsState extends Equatable {
  const SettingsState({
    required this.themeMode,
    required this.yaruVariant,
    this.accentFollowsPowerMode = false,
    this.appearanceErrorMessage,
    this.startAtLogin,
    this.loginErrorMessage,
  });

  factory SettingsState.initial() =>
      const SettingsState(themeMode: ThemeMode.system, yaruVariant: null);

  static const _unset = Object();

  final ThemeMode themeMode;
  final YaruVariant? yaruVariant;
  final bool accentFollowsPowerMode;
  final String? appearanceErrorMessage;
  final bool? startAtLogin;
  final String? loginErrorMessage;

  SettingsState copyWith({
    ThemeMode? themeMode,
    Object? yaruVariant = _unset,
    bool? accentFollowsPowerMode,
    Object? appearanceErrorMessage = _unset,
    Object? startAtLogin = _unset,
    Object? loginErrorMessage = _unset,
  }) => SettingsState(
    themeMode: themeMode ?? this.themeMode,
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
    accentFollowsPowerMode,
    appearanceErrorMessage,
    startAtLogin,
    loginErrorMessage,
  ];
}
