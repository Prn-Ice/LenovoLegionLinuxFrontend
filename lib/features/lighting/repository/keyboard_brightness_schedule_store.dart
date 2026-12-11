import 'package:hive_ce/hive.dart';

/// Fixed daily brightness levels for the keyboard schedule.
enum KeyboardBrightnessPeriod {
  day('Daytime', 7, 100),
  evening('Evening', 19, 50),
  night('Night', 22, 10);

  const KeyboardBrightnessPeriod(
    this.label,
    this.startHour,
    this.brightnessPercent,
  );

  final String label;
  final int startHour;
  final int brightnessPercent;

  static KeyboardBrightnessPeriod forTime(DateTime now) {
    final hour = now.hour;
    if (hour >= 7 && hour < 19) return day;
    if (hour >= 19 && hour < 22) return evening;
    return night;
  }

  KeyboardBrightnessPeriod get next => switch (this) {
    day => evening,
    evening => night,
    night => day,
  };

  String get formattedStartHour => '${startHour.toString().padLeft(2, '0')}:00';
}

/// Persists whether keyboard brightness follows the fixed time-of-day schedule.
class KeyboardBrightnessScheduleStore {
  const KeyboardBrightnessScheduleStore(this._preferences);

  final Box<dynamic> _preferences;
  static const _enabledKey = 'keyboardBrightnessScheduleEnabled';

  bool get enabled => _preferences.get(_enabledKey) == true;

  Future<void> save(bool enabled) => _preferences.put(_enabledKey, enabled);
}
