import 'package:hive_ce/hive.dart';

class DesktopNotificationsStore {
  const DesktopNotificationsStore(this._preferences);

  final Box<dynamic> _preferences;

  bool get enabled => _preferences.get('desktopNotifications') == true;

  Future<void> save(bool enabled) =>
      _preferences.put('desktopNotifications', enabled);
}
