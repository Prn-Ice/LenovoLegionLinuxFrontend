import 'dart:async';
import 'dart:convert';
import 'dart:ffi';
import 'dart:io';
import 'dart:isolate';

typedef CpuProcessUsage = ({int pid, String name, double percent});
typedef InterruptActivity = ({int irq, String? handlers, int count});
typedef CpuWorkload = ({String group, List<String> commands, double percent});

class CpuActivity {
  const CpuActivity({
    required this.processes,
    required this.busyPercent,
    this.workloads = const [],
    this.interruptPercent = 0,
    this.busiestInterrupt,
  });

  final List<CpuProcessUsage> processes;
  final double busyPercent;
  final List<CpuWorkload> workloads;
  final double interruptPercent;
  final InterruptActivity? busiestInterrupt;
}

typedef _ProcessTime = ({
  String name,
  int parent,
  int start,
  int ticks,
  String? group,
});
typedef _Counters = ({
  int total,
  int idle,
  int irqTime,
  int? uptimeTicks,
  Map<String, int> groupMicros,
  Map<int, _ProcessTime> processes,
  List<int> interrupts,
});

class CpuActivityService {
  CpuActivityService({
    this.procRoot = '/proc',
    this.irqRoot = '/sys/kernel/irq',
    this.cgroupRoot = '/sys/fs/cgroup',
    int? ticksPerSecond,
  }) : ticksPerSecond = ticksPerSecond ?? _linuxClockTicks();

  final String procRoot;
  final String irqRoot;
  final String cgroupRoot;
  final int ticksPerSecond;
  _Counters? _previous;
  Future<_CpuCounterWorker?>? _workerFuture;
  _CpuCounterWorker? _worker;
  bool _closed = false;

  /// Compares Linux CPU counters across readings. The first sets the baseline.
  Future<CpuActivity?> sample() async {
    if (_closed) return null;
    final previous = _previous;
    _previous = null;
    final worker = await (_workerFuture ??= _spawnWorker());
    if (_closed || worker == null) return null;
    final current = await worker.readCounters(
      procRoot,
      cgroupRoot,
      ticksPerSecond,
    );
    if (_closed || current == null) return null;
    _previous = current;
    if (previous == null || current.total <= previous.total) return null;
    final elapsed = current.total - previous.total;
    final processes = <CpuProcessUsage>[];
    for (final entry in current.processes.entries) {
      final before = previous.processes[entry.key];
      final after = entry.value;
      // Linux can assign an exited process's PID to a new process.
      final int used;
      if (before != null && before.start == after.start) {
        used = after.ticks - before.ticks;
      } else if (previous.uptimeTicks case final baseline?
          when after.start > baseline) {
        used = after.ticks;
      } else {
        continue;
      }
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
      workloads: _rankWorkloads(previous, current, processes, elapsed / ticksPerSecond),
      interruptPercent: (100 * (current.irqTime - previous.irqTime) / elapsed)
          .clamp(0, 100),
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

  Future<_CpuCounterWorker?> _spawnWorker() async {
    try {
      final worker = await _CpuCounterWorker.spawn(
        onDone: (instance) {
          if (identical(_worker, instance)) {
            _worker = null;
            _workerFuture = null;
          }
        },
      );
      if (_closed) {
        worker.close();
        return null;
      }
      _worker = worker;
      return worker;
    } catch (_) {
      _workerFuture = null;
      if (_closed) return null;
      rethrow;
    }
  }

  /// Stops the background counter isolate and releases its ports.
  void close() {
    if (_closed) return;
    _closed = true;
    _worker?.close();
    _worker = null;
    _workerFuture = null;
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

typedef _WorkerRequest = ({
  int id,
  String root,
  String cgroupRoot,
  int hz,
  SendPort replyTo,
});

typedef _WorkerResponse = ({
  int id,
  _Counters? counters,
  Object? error,
  StackTrace? stack,
});

/// Persistent isolate that scans `/proc` and caches `(pid, start) -> cgroup`.
class _CpuCounterWorker {
  _CpuCounterWorker._(
    this._isolate,
    this._sendPort,
    this._receivePort,
    this._exitPort,
    this._onDone,
  ) {
    _receivePort.listen(_handleResponse);
    _exitPort.listen((_) => _handleExit());
  }

  final Isolate _isolate;
  final SendPort _sendPort;
  final ReceivePort _receivePort;
  final ReceivePort _exitPort;
  final void Function(_CpuCounterWorker) _onDone;
  final Map<int, Completer<_Counters?>> _pending = {};
  int _nextId = 0;
  bool _closed = false;

  static Future<_CpuCounterWorker> spawn({
    required void Function(_CpuCounterWorker) onDone,
  }) async {
    final readyPort = ReceivePort();
    final exitPort = ReceivePort();
    final receivePort = ReceivePort();
    try {
      final isolate = await Isolate.spawn(
        _workerMain,
        readyPort.sendPort,
        onExit: exitPort.sendPort,
      );
      final sendPort = await readyPort.first as SendPort;
      readyPort.close();
      return _CpuCounterWorker._(
        isolate,
        sendPort,
        receivePort,
        exitPort,
        onDone,
      );
    } catch (_) {
      readyPort.close();
      exitPort.close();
      receivePort.close();
      rethrow;
    }
  }

  Future<_Counters?> readCounters(String root, String cgroupRoot, int hz) {
    if (_closed) return Future.value(null);
    final id = _nextId++;
    final completer = Completer<_Counters?>();
    _pending[id] = completer;
    _sendPort.send((
      id: id,
      root: root,
      cgroupRoot: cgroupRoot,
      hz: hz,
      replyTo: _receivePort.sendPort,
    ));
    return completer.future;
  }

  void _handleResponse(Object? message) {
    if (message is! _WorkerResponse) return;
    final completer = _pending.remove(message.id);
    if (completer == null || completer.isCompleted) return;
    if (message.error != null) {
      completer.completeError(
        message.error!,
        message.stack ?? StackTrace.current,
      );
    } else {
      completer.complete(message.counters);
    }
  }

  void _handleExit() {
    if (_closed) return;
    _closed = true;
    _receivePort.close();
    _exitPort.close();
    for (final completer in _pending.values) {
      if (!completer.isCompleted) completer.complete(null);
    }
    _pending.clear();
    _onDone(this);
  }

  void close() {
    if (_closed) return;
    _closed = true;
    for (final completer in _pending.values) {
      if (!completer.isCompleted) completer.complete(null);
    }
    _pending.clear();
    _receivePort.close();
    _exitPort.close();
    _isolate.kill(priority: Isolate.immediate);
  }
}

void _workerMain(SendPort initPort) {
  final requests = ReceivePort();
  final cgroupCache = <int, ({int start, String? group})>{};
  initPort.send(requests.sendPort);
  requests.listen((message) {
    if (message is! _WorkerRequest) return;
    try {
      final counters = _readCounters(
        message.root,
        message.cgroupRoot,
        message.hz,
        cgroupCache: cgroupCache,
      );
      message.replyTo.send((
        id: message.id,
        counters: counters,
        error: null,
        stack: null,
      ));
    } catch (error, stack) {
      message.replyTo.send((
        id: message.id,
        counters: null,
        error: error,
        stack: stack,
      ));
    }
  });
}

// Linux supplies the procfs clock frequency in the AT_CLKTCK auxiliary entry.
int _linuxClockTicks() => DynamicLibrary.process()
    .lookupFunction<UnsignedLong Function(UnsignedLong), int Function(int)>(
      'getauxval',
    )(17);

List<CpuWorkload> _rankWorkloads(
  _Counters before,
  _Counters after,
  List<CpuProcessUsage> rankedProcesses,
  double capacitySeconds,
) {
  final busiestMember = <String, int>{};
  for (final process in rankedProcesses) {
    final group = after.processes[process.pid]?.group;
    if (group != null) busiestMember.putIfAbsent(group, () => process.pid);
  }
  final inclusive = <String, int>{};
  for (final entry in after.groupMicros.entries) {
    final baseline = before.groupMicros[entry.key];
    if (baseline != null && baseline <= entry.value) {
      inclusive[entry.key] = entry.value - baseline;
    }
  }
  // A terminal's counter includes its tabs. Subtract each measured child
  // from its nearest measured ancestor so both can appear in the ranking.
  final exclusive = Map.of(inclusive);
  for (final entry in inclusive.entries) {
    var path = entry.key;
    while (path.lastIndexOf('/') > 0) {
      path = path.substring(0, path.lastIndexOf('/'));
      if (exclusive.containsKey(path)) {
        exclusive[path] = exclusive[path]! - entry.value;
        break;
      }
    }
  }
  final workloads = <CpuWorkload>[];
  for (final entry in exclusive.entries) {
    if (entry.value <= 0) continue;
    final usedSeconds = entry.value / Duration.microsecondsPerSecond;
    final commands = <String>[];
    final visited = <int>{};
    var pid = busiestMember[entry.key];
    while (pid != null && visited.add(pid)) {
      final member = after.processes[pid];
      if (member == null || member.group != entry.key) break;
      if (commands.lastOrNull != member.name) commands.add(member.name);
      pid = member.parent;
    }
    workloads.add((
      group: entry.key,
      commands: commands.reversed.toList(),
      percent: (100 * usedSeconds / capacitySeconds).clamp(0, 100),
    ));
  }
  workloads.sort((a, b) => b.percent.compareTo(a.percent));
  return workloads.take(3).toList();
}

String? _readText(String path) {
  try {
    return utf8
        .decode(File(path).readAsBytesSync(), allowMalformed: true)
        .trim();
  } on FileSystemException {
    return null;
  }
}

/// Reads the process's unified cgroup path, relative to the cgroup mount.
String? _workloadGroup(String? membership) {
  if (membership == null) return null;
  for (final line in membership.split('\n')) {
    if (!line.startsWith('0::/')) continue;
    final parts = line.substring(4).split('/');
    if (parts.any((part) => part.isEmpty || part == '..' || part == '.')) {
      return null;
    }
    return line.substring(3);
  }
  return null;
}

final _whitespace = RegExp(r'\s+');
final _controlChars = RegExp(r'[\x00-\x1f\x7f]');

_Counters _readCounters(
  String root,
  String cgroupRoot,
  int hz, {
  Map<int, ({int start, String? group})>? cgroupCache,
}) {
  final uptime = _readText('$root/uptime')?.split(' ').first;
  final uptimeSeconds = double.tryParse(uptime ?? '');
  final stat = File('$root/stat').readAsLinesSync();
  final cpu = stat.first.split(_whitespace);
  if (cpu.first != 'cpu' || cpu.length < 6) {
    throw const FormatException('Missing CPU counters');
  }
  // Guest time is already included in the user and nice fields.
  final ticks = cpu.skip(1).take(8).map(int.parse).toList();
  final intr = stat.where((line) => line.startsWith('intr ')).firstOrNull;
  final interrupts = intr
      ?.trim()
      .split(_whitespace)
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
      final fields = line.substring(close + 1).trim().split(_whitespace);
      if (fields.length < 20) continue;
      final start = int.parse(fields[19]);
      final cached = cgroupCache?[pid];
      final String? group;
      if (cached != null && cached.start == start) {
        group = cached.group;
      } else {
        group = _workloadGroup(_readText('${dir.path}/cgroup'));
        if (cgroupCache != null) {
          cgroupCache[pid] = (start: start, group: group);
        }
      }
      processes[pid] = (
        parent: int.parse(fields[1]),
        group: group,
        name: line.substring(open + 1, close).replaceAll(_controlChars, ' '),
        start: start,
        ticks: int.parse(fields[11]) + int.parse(fields[12]),
      );
    } on FileSystemException {
      // A process may exit or restrict access during a scan.
    } on FormatException {
      continue;
    }
  }
  cgroupCache?.removeWhere((pid, _) => !processes.containsKey(pid));
  if (processes.isEmpty) {
    throw const FormatException('No readable process counters');
  }
  final groupMicros = <String, int>{};
  for (final group in processes.values.map((p) => p.group).nonNulls.toSet()) {
    final stat = _readText('$cgroupRoot$group/cpu.stat');
    if (stat == null) continue;
    final usageMicros = _parseUsageMicros(stat);
    if (usageMicros != null) groupMicros[group] = usageMicros;
  }
  return (
    total: ticks.reduce((a, b) => a + b),
    groupMicros: groupMicros,
    uptimeTicks: uptimeSeconds == null ? null : (uptimeSeconds * hz).floor(),
    irqTime: ticks.skip(5).take(2).fold(0, (sum, value) => sum + value),
    idle: ticks[3] + ticks[4],
    interrupts: interrupts ?? const [],
    processes: processes,
  );
}

int? _parseUsageMicros(String stat) {
  for (final line in stat.split('\n')) {
    if (!line.startsWith('usage_usec ')) continue;
    return int.tryParse(line.substring('usage_usec '.length).trim());
  }
  return null;
}
