import 'package:dbus/dbus.dart';

/// Asks the user's systemd manager which application group contains each PID.
Future<Map<int, String>> readSessionProcessOwners(Iterable<int> pids) async {
  if (pids.isEmpty) return {};
  const service = 'org.freedesktop.systemd1';
  final bus = DBusClient.session();
  try {
    final manager = DBusRemoteObject(
      bus,
      name: service,
      path: DBusObjectPath('/org/freedesktop/systemd1'),
    );
    final descriptions = <DBusObjectPath, Future<String?>>{};

    Future<String?> description(DBusObjectPath path) async {
      final unit = DBusRemoteObject(bus, name: service, path: path);
      final properties = await unit.getAllProperties('$service.Unit');
      final id = properties['Id']?.asString();
      final label = properties['Description']?.asString().trim();
      if (label == null || label.isEmpty || label == id) return null;
      return label;
    }

    Future<MapEntry<int, String>?> lookup(int pid) async {
      try {
        final result = await manager.callMethod(
          '$service.Manager',
          'GetUnitByPID',
          [DBusUint32(pid)],
          replySignature: DBusSignature('o'),
          noAutoStart: true,
        );
        final path = result.returnValues.single.asObjectPath();
        final label = await (descriptions[path] ??= description(path));
        return label == null ? null : MapEntry(pid, label);
      } catch (_) {
        // Processes may exit or belong to another session manager.
        return null;
      }
    }

    final labels = await Future.wait(pids.map(lookup))
        .timeout(const Duration(seconds: 2));
    return Map.fromEntries(labels.nonNulls);
  } finally {
    await bus.close();
  }
}
