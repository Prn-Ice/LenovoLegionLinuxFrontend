/// A setting or automation result for notifications and on-screen displays.
sealed class PlatformEvent {
  const PlatformEvent({this.powerModeValue});

  /// The power profile used to choose the on-screen display's accent color.
  final String? powerModeValue;

  String get title;

  /// The text shown for this reading, or null when the value is unavailable.
  String? get displayValue;
}

final class PowerModeChanged extends PlatformEvent {
  const PowerModeChanged({required this.label, super.powerModeValue});

  final String? label;

  @override
  String get title => 'Power mode';

  @override
  String? get displayValue => _nonBlank(label);
}

final class KeyboardBrightnessChanged extends PlatformEvent {
  const KeyboardBrightnessChanged({
    required this.fraction,
    super.powerModeValue,
  });

  final double? fraction;

  double? get validFraction {
    final value = fraction;
    return value != null && value >= 0 && value <= 1 ? value : null;
  }

  @override
  String get title => 'Keyboard brightness';

  @override
  String? get displayValue {
    final value = validFraction;
    return value == null ? null : '${(value * 100).round()}%';
  }
}

final class FanBoostChanged extends PlatformEvent {
  const FanBoostChanged({required this.enabled, super.powerModeValue});

  final bool? enabled;

  @override
  String get title => 'Fan boost';

  @override
  String? get displayValue => switch (enabled) {
    true => 'On',
    false => 'Off',
    null => null,
  };
}

final class AutomationChanged extends PlatformEvent {
  const AutomationChanged({required this.description, super.powerModeValue});

  final String? description;

  @override
  String get title => 'Automation';

  @override
  String? get displayValue => _nonBlank(description);
}

String? _nonBlank(String? text) =>
    text == null || text.trim().isEmpty ? null : text;
