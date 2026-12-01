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
    );
  });
  tearDown(() => root.deleteSync(recursive: true));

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
  }) {
    final dir = Directory('${root.path}/$pid')..createSync();
    final fields = ['R', ...List.filled(19, '0')];
    fields[11] = '$user';
    fields[12] = '$system';
    fields[19] = '$start';
    File('${dir.path}/stat')
        .writeAsStringSync('$pid ($name) ${fields.join(' ')}');
  }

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
}
