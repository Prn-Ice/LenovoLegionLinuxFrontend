import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:legion_frontend/core/services/cpu_activity_service.dart';

void main() {
  late Directory root;
  late CpuActivityService service;

  setUp(() {
    root = Directory.systemTemp.createTempSync('cpu-activity-');
    service = CpuActivityService(
      procRoot: root.path,
      irqRoot: '${root.path}/irq',
      cgroupRoot: '${root.path}/groups',
      ticksPerSecond: 100,
    );
  });
  tearDown(() {
    service.close();
    root.deleteSync(recursive: true);
  });

  void cpu(int user, {int idle = 100, String interrupts = ''}) {
    // Guest ticks are already counted in user time.
    File('${root.path}/stat')
        .writeAsStringSync('cpu  $user 0 0 $idle 0 0 0 0 $user 0\n$interrupts');
  }

  void process(
    int pid,
    String name,
    int user, {
    int system = 0,
    int start = 42,
    int parent = 1,
  }) {
    final dir = Directory('${root.path}/$pid')..createSync();
    final fields = ['R', ...List.filled(19, '0')];
    fields[1] = '$parent';
    fields[11] = '$user';
    fields[12] = '$system';
    fields[19] = '$start';
    File('${dir.path}/stat')
        .writeAsStringSync('$pid ($name) ${fields.join(' ')}');
  }

  test(
    'attributes completed workers to the build and measures new workers',
    () async {
      const group =
          '/user.slice/user@1000.service/app.slice/app-terminal.scope';
      final dir = Directory('${root.path}/groups$group')
        ..createSync(recursive: true);
      final terminal = File('${dir.path}/cpu.stat')
        ..writeAsStringSync('usage_usec 20000000\n');
      final tab = Directory('${dir.path}/tab.scope')..createSync();
      final usage = File('${tab.path}/cpu.stat')
        ..writeAsStringSync('usage_usec 12000000\n');
      final uptime = File('${root.path}/uptime')
        ..writeAsStringSync('10.00 5.00');
      void membership(int pid) =>
          File('${root.path}/$pid/cgroup')
              .writeAsStringSync('0::$group/tab.scope\n');
      cpu(500);
      process(10, 'terminal', 0);
      File('${root.path}/10/cgroup').writeAsStringSync('0::$group\n');
      process(11, 'make', 7);
      process(12, 'cc1', 22, parent: 11);
      membership(11);
      membership(12);
      await service.sample();

      Directory('${root.path}/12').deleteSync(recursive: true);
      cpu(900);
      uptime.writeAsStringSync('11.00 5.00');
      usage.writeAsStringSync('usage_usec 15800000\n');
      terminal.writeAsStringSync('usage_usec 23900000\n');
      process(20, 'cc1', 30, start: 1050, parent: 11);
      membership(20);
      // A long-running PID that becomes visible has CPU time from before the sample.
      process(21, 'old process', 3000, start: 100);
      final sample = (await service.sample())!;
      expect(sample.busyPercent, 100);
      expect(sample.processes.single, (pid: 20, name: 'cc1', percent: 7.5));
      final build = sample.workloads.first;
      expect(build.group, '$group/tab.scope');
      expect(build.commands, ['make', 'cc1']);
      expect(build.percent, 95);
      expect(sample.workloads.last.percent, 2.5);
    },
  );

  test('ranks the five busiest visible processes across all cores', () async {
    cpu(100, interrupts: 'intr 315 200 115\n');
    Directory('${root.path}/irq/1').createSync(recursive: true);
    File('${root.path}/irq/1/actions').writeAsStringSync('xhci_hcd, shared\n');
    for (var i = 1; i <= 8; i++) {
      process(i, 'worker $i', 80);
    }
    expect(await service.sample(), isNull);

    cpu(175, idle: 125, interrupts: 'intr 342 202 140\n');
    for (var i = 1; i <= 6; i++) {
      process(i, 'worker $i', 80 + i);
    }
    process(4, 'worker ) pool', 84, system: 10);
    process(7, 'reused', 500, start: 60);
    Directory('${root.path}/8').deleteSync(recursive: true);
    process(9, 'new process', 1000);
    final activity = (await service.sample())!;
    expect(activity.busyPercent, 75);
    expect(activity.processes.map((p) => p.pid), [4, 6, 5, 3, 2]);
    expect(activity.processes.first, (
      pid: 4,
      name: 'worker ) pool',
      percent: 14.0,
    ));
    expect(activity.busiestInterrupt, (
      irq: 1,
      handlers: 'xhci_hcd, shared',
      count: 25,
    ));
  });

  test('keeps idle samples and processes readable without IRQ names', () async {
    cpu(100, interrupts: 'intr 99 99\n');
    process(1, 'init', 2);
    Directory('${root.path}/2').createSync();
    File('${root.path}/2/stat').writeAsStringSync('incomplete');
    await service.sample();
    cpu(100, idle: 120, interrupts: 'intr 102 102\n');
    final idle = (await service.sample())!;
    expect(idle.processes, isEmpty);
    expect(idle.busyPercent, 0);
    expect(idle.busiestInterrupt, (irq: 0, handlers: null, count: 3));
    cpu(105, idle: 125);
    process(1, 'init', 7);
    final active = (await service.sample())!;
    expect(active.processes.single.percent, 50);
    expect(active.busiestInterrupt, isNull);
  });

  test(
    'starts a fresh baseline after process counters become unavailable',
    () async {
      cpu(100);
      process(1, 'init', 2);
      await service.sample();
      File('${root.path}/1/stat').deleteSync();
      await expectLater(service.sample(), throwsFormatException);
      process(1, 'init', 5);
      cpu(120);
      expect(await service.sample(), isNull);
    },
  );

  test(
    'reuses cached cgroups for unchanged PID start times and updates on PID reuse',
    () async {
      const groupA =
          '/user.slice/user@1000.service/app.slice/app-alpha.scope';
      const groupB =
          '/user.slice/user@1000.service/app.slice/app-beta.scope';
      for (final pair in [(groupA, 1000000), (groupB, 2000000)]) {
        final dir = Directory('${root.path}/groups${pair.$1}')
          ..createSync(recursive: true);
        File('${dir.path}/cpu.stat').writeAsStringSync('usage_usec ${pair.$2}\n');
      }
      File('${root.path}/uptime').writeAsStringSync('10.00 5.00');
      cpu(100);
      process(42, 'alpha', 10, start: 50);
      process(43, 'holder', 10, start: 50);
      final cgroupFile = File('${root.path}/42/cgroup')
        ..writeAsStringSync('0::$groupA\n');
      File('${root.path}/43/cgroup').writeAsStringSync('0::$groupB\n');
      expect(await service.sample(), isNull);

      // Delete /proc/42/cgroup while keeping the same start time; the worker
      // reuses its cached cgroup rather than dropping the process's workload.
      cgroupFile.deleteSync();
      cpu(200);
      process(42, 'alpha', 20, start: 50);
      File('${root.path}/groups$groupA/cpu.stat')
          .writeAsStringSync('usage_usec 1500000\n');
      final cachedSample = (await service.sample())!;
      expect(cachedSample.workloads.single.group, groupA);
      expect(cachedSample.workloads.single.commands, ['alpha']);

      // Reusing PID 42 with a new start time invalidates the cached cgroup.
      cgroupFile.writeAsStringSync('0::$groupB\n');
      File('${root.path}/uptime').writeAsStringSync('12.00 5.00');
      cpu(300);
      process(42, 'beta', 30, start: 1050);
      File('${root.path}/groups$groupB/cpu.stat')
          .writeAsStringSync('usage_usec 2500000\n');
      final reusedSample = (await service.sample())!;
      expect(reusedSample.workloads.single.group, groupB);
      expect(reusedSample.workloads.single.commands, ['beta']);
    },
  );
}
