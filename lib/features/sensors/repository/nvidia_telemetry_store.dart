import 'package:hive_ce/hive.dart';

/// Persists whether live NVIDIA telemetry via `nvidia-smi` is enabled.
class NvidiaTelemetryStore {
  NvidiaTelemetryStore(this._box);

  final Box<dynamic> _box;
  static const key = 'nvidiaLiveTelemetryEnabled';

  bool load() => _box.get(key) == true;

  Future<void> save(bool enabled) => _box.put(key, enabled);
}
