import 'package:hive_ce/hive.dart';

class BackgroundTelemetryStore {
  const BackgroundTelemetryStore(this._preferences);

  final Box<dynamic> _preferences;

  bool get enabled => _preferences.get('backgroundTelemetry') == true;

  Future<void> save(bool enabled) =>
      _preferences.put('backgroundTelemetry', enabled);
}
