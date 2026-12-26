import 'package:equatable/equatable.dart';

enum _PowerModeFamily { quiet, balanced, performance, custom, extreme }

class PowerMode extends Equatable {
  const PowerMode(this.value);

  factory PowerMode.fromRaw(String raw) {
    final cleaned = raw.replaceAll('[', '').replaceAll(']', '').trim();
    return PowerMode(cleaned);
  }

  final String value;

  String get label {
    switch (value) {
      case 'quiet':
      case 'low-power':
      case 'power-saver':
        return 'Quiet';
      case 'balanced':
        return 'Balanced';
      case 'performance':
        return 'Performance';
      case 'balanced-performance':
      case 'custom':
        return 'Custom';
      case 'max-power':
        return 'Extreme';
      default:
        return value;
    }
  }

  String get description {
    switch (value) {
      case 'quiet':
      case 'low-power':
      case 'power-saver':
        return 'Optimised for silence — fan speed minimised';
      case 'balanced':
        return 'Balanced performance and power consumption';
      case 'performance':
        return 'Maximum performance — higher fan noise and power draw';
      case 'balanced-performance':
      case 'custom':
        return 'Custom tuning (balanced-performance profile)';
      case 'max-power':
        return 'Highest performance exposed by the platform controller';
      default:
        return label;
    }
  }

  bool get isCustom => value == 'custom' || value == 'balanced-performance';

  bool get isVendorMode => isCustom || value == 'max-power';

  _PowerModeFamily? get _family => switch (value) {
    'quiet' || 'low-power' || 'power-saver' => _PowerModeFamily.quiet,
    'balanced' => _PowerModeFamily.balanced,
    'performance' => _PowerModeFamily.performance,
    'balanced-performance' || 'custom' => _PowerModeFamily.custom,
    'max-power' => _PowerModeFamily.extreme,
    _ => null,
  };

  /// Matches equivalent platform-profile aliases (for example `quiet` and
  /// `low-power`). Unknown mode strings compare by exact value.
  bool matches(PowerMode other) {
    final family = _family;
    if (family != null && family == other._family) return true;
    return value == other.value;
  }

  @override
  List<Object?> get props => [value];
}
