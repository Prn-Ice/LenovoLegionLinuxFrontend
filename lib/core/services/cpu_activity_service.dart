import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

typedef CpuProcessUsage = ({int pid, String name, double percent});
typedef InterruptActivity = ({int irq, String? handlers, int count});

class CpuActivity {
  const CpuActivity({
    required this.processes,
    required this.busyPercent,
    this.busiestInterrupt,
  });

  final List<CpuProcessUsage> processes;
  final double busyPercent;
  final InterruptActivity? busiestInterrupt;
}

typedef _ProcessTime = ({String name, int start, int ticks});
typedef _Counters = ({
  int total,
  int idle,
  Map<int, _ProcessTime> processes,
  List<int> interrupts,
});

class CpuActivityService {
  CpuActivityService({
    this.procRoot = '/proc',
    this.irqRoot = '/sys/kernel/irq',
  });

  final String procRoot;
  final String irqRoot;
  _Counters? _previous;

  /// Compares Linux CPU counters across readings. The first sets the baseline.
  Future<CpuActivity?> sample() async {
    final root = procRoot;
    final previous = _previous;
    _previous = null;
    final current = await Isolate.run(() => _readCounters(root));
    _previous = current;
    if (previous == null || current.total <= previous.total) return null;
    final elapsed = current.total - previous.total;
    final processes = <CpuProcessUsage>[];
    for (final entry in current.processes.entries) {
      final before = previous.processes[entry.key];
      final after = entry.value;
      // Linux can assign an exited process's PID to a new process.
      if (before == null || before.start != after.start) continue;
      final used = after.ticks - before.ticks;
      if (used <= 0) continue;
      processes.add((
        pid: entry.key,
        name: after.name,
        percent: (100 * used / elapsed).clamp(0, 100),
      ));
    }
    processes.sort((a, b) {
      final order = b.percent.compareTo(a.percent);
      return order == 0 ? a.pid.compareTo(b.pid) : order;
    });
    return CpuActivity(
      processes: processes.take(5).toList(growable: false),
      busyPercent: (100 * (1 - (current.idle - previous.idle) / elapsed)).clamp(
        0,
        100,
      ),
      busiestInterrupt: await _busiestInterrupt(
        previous.interrupts,
        current.interrupts,
      ),
    );
  }

  Future<InterruptActivity?> _busiestInterrupt(
    List<int> before,
    List<int> after,
  ) async {
    int? busiest;
    var count = 0;
    for (var irq = 0; irq < before.length && irq < after.length; irq++) {
      final change = after[irq] - before[irq];
      if (change > count) {
        busiest = irq;
        count = change;
      }
    }
    if (busiest == null) return null;
    String? handlers;
    try {
      final actions = File('$irqRoot/$busiest/actions');
      final names = utf8
          .decode(await actions.readAsBytes(), allowMalformed: true)
          .trim();
      if (names.isNotEmpty) handlers = names;
    } on FileSystemException {
      // Some interrupt lines expose only their number.
    }
    return (irq: busiest, handlers: handlers, count: count);
  }
}

_Counters _readCounters(String root) {
  final stat = File('$root/stat').readAsLinesSync();
  final cpu = stat.first.split(RegExp(r'\s+'));
  if (cpu.first != 'cpu' || cpu.length < 6) {
    throw const FormatException('Missing CPU counters');
  }
  // Guest time is already included in the user and nice fields.
  final ticks = cpu.skip(1).take(8).map(int.parse).toList();
  final intr = stat.where((line) => line.startsWith('intr ')).firstOrNull;
  final interrupts = intr
      ?.trim()
      .split(RegExp(r'\s+'))
      .skip(2)
      .map(int.parse)
      .toList();
  final processes = <int, _ProcessTime>{};
  for (final dir in Directory(root).listSync(followLinks: false)) {
    if (dir is! Directory) continue;
    final pid = int.tryParse(dir.path.split('/').last);
    if (pid == null) continue;
    try {
      final bytes = File('${dir.path}/stat').readAsBytesSync();
      final line = utf8.decode(bytes, allowMalformed: true);
      final open = line.indexOf('(');
      final close = line.lastIndexOf(')');
      if (open < 0 || close <= open) continue;
      // Linux stat fields 14, 15 and 22 give user, system and start time.
      final fields = line.substring(close + 1).trim().split(RegExp(r'\s+'));
      if (fields.length < 20) continue;
      processes[pid] = (
        name: line
            .substring(open + 1, close)
            .replaceAll(RegExp(r'[\x00-\x1f\x7f]'), ' '),
        start: int.parse(fields[19]),
        ticks: int.parse(fields[11]) + int.parse(fields[12]),
      );
    } on FileSystemException {
      // A process may exit or restrict access during a scan.
    } on FormatException {
      continue;
    }
  }
  if (processes.isEmpty) {
    throw const FormatException('No readable process counters');
  }
  return (
    total: ticks.reduce((a, b) => a + b),
    idle: ticks[3] + ticks[4],
    interrupts: interrupts ?? const [],
    processes: processes,
  );
}
