import 'package:equatable/equatable.dart';
import 'package:material_ui/material_ui.dart';
import 'package:yaru/yaru.dart';

import '../models/fan_visual_style.dart';

sealed class SettingsEvent extends Equatable {
  const SettingsEvent();

  @override
  List<Object?> get props => const [];
}

sealed class AppearanceChanged extends SettingsEvent {
  const AppearanceChanged();
}

final class BackgroundTelemetryChanged extends SettingsEvent {
  const BackgroundTelemetryChanged(this.enabled);
  final bool enabled;
  @override
  List<Object?> get props => [enabled];
}

final class DesktopNotificationsChanged extends SettingsEvent {
  const DesktopNotificationsChanged(this.enabled);
  final bool enabled;
  @override
  List<Object?> get props => [enabled];
}

final class LoginStartChanged extends SettingsEvent {
  const LoginStartChanged(this.enabled);
  final bool enabled;
  @override
  List<Object?> get props => [enabled];
}

final class AccentFollowsPowerModeChanged extends AppearanceChanged {
  const AccentFollowsPowerModeChanged(this.enabled);
  final bool enabled;
  @override
  List<Object?> get props => [enabled];
}

final class ThemeModeChanged extends AppearanceChanged {
  const ThemeModeChanged(this.themeMode);
  final ThemeMode themeMode;
  @override
  List<Object?> get props => [themeMode];
}

final class YaruVariantChanged extends AppearanceChanged {
  const YaruVariantChanged(this.variant);
  final YaruVariant? variant;
  @override
  List<Object?> get props => [variant];
}

final class FanVisualStyleChanged extends AppearanceChanged {
  const FanVisualStyleChanged(this.style);
  final FanVisualStyle style;
  @override
  List<Object?> get props => [style];
}
