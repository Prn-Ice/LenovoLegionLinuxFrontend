import 'package:equatable/equatable.dart';

/// A process that the kernel or vendor tool associates with a GPU.
class GpuProcess extends Equatable {
  const GpuProcess({
    required this.pid,
    required this.name,
    this.owner,
    this.usedMemoryMib,
    this.devices = const [],
  });

  final int pid;
  final String name;

  /// Description of the session service or application group containing [pid].
  final String? owner;
  final int? usedMemoryMib;
  final List<String> devices;

  /// Reads the PID, executable name, and memory use from NVIDIA compute rows.
  static List<GpuProcess> parseNvidiaSmiOutput(String output) {
    final processes = <GpuProcess>[];
    for (final line in output.trim().split('\n')) {
      final trimmed = line.trim();
      if (trimmed.isEmpty) continue;
      final parts = trimmed.split(',');
      if (parts.length < 3) continue;
      final pid = int.tryParse(parts[0].trim());
      if (pid == null) continue;
      final rawName = parts[1].trim();
      final name = rawName.contains('/') ? rawName.split('/').last : rawName;
      // Keep the process when the driver omits its memory use.
      final mem = int.tryParse(parts[2].trim()) ?? 0;
      processes.add(GpuProcess(pid: pid, name: name, usedMemoryMib: mem));
    }
    return processes;
  }

  @override
  List<Object?> get props => [pid, name, owner, usedMemoryMib, devices];
}
