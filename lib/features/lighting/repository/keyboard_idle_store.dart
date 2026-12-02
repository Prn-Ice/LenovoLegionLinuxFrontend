import 'package:hive_ce/hive.dart';

enum KeyboardIdleTimeout {
  thirtySeconds(30, '30 seconds'),
  oneMinute(60, '1 minute'),
  twoMinutes(120, '2 minutes'),
  fiveMinutes(300, '5 minutes'),
  tenMinutes(600, '10 minutes');

  const KeyboardIdleTimeout(this.seconds, this.label);
  final int seconds;
  final String label;
}

class KeyboardIdleStore {
  const KeyboardIdleStore(this._preferences);
  final Box<dynamic> _preferences;

  bool get enabled => _preferences.get('keyboardIdleEnabled') == true;

  KeyboardIdleTimeout get timeout => KeyboardIdleTimeout.values.firstWhere(
    (value) => value.seconds == _preferences.get('keyboardIdleSeconds'),
    orElse: () => KeyboardIdleTimeout.oneMinute,
  );

  Future<void> save(bool enabled, KeyboardIdleTimeout timeout) =>
      _preferences.putAll({
        'keyboardIdleEnabled': enabled,
        'keyboardIdleSeconds': timeout.seconds,
      });
}
