import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:legion_frontend/core/models/gpu_process_scan.dart';
import 'package:legion_frontend/core/services/drm_process_service.dart';

void main() {
  const integrated = '0000:05:00.0';
  const discrete = '0000:01:00.0';
  late Directory proc;
  late DrmProcessService service;
  late String devicePath;

  setUp(() async {
    proc = await Directory.systemTemp.createTemp('drm-process-');
    devicePath = '${proc.path}/dev';
    service = DrmProcessService(
      procPath: proc.path,
      pciPath: '${proc.path}/pci',
      devicePath: devicePath,
      readOwners: (_) async => {},
    );
    await Directory('${service.pciPath}/devices/$integrated/drm/renderD128')
        .create(recursive: true);
    addTearDown(() async {
      if (await proc.exists()) await proc.delete(recursive: true);
    });
  });

  Future<void> process(
    int pid, {
    required String name,
    required List<String> fdinfo,
    String? commandLine,
    String? executable,
    List<String> devices = const [],
  }) async {
    final directory = Directory('${proc.path}/$pid');
    await directory.create(recursive: true);
    if (name.isNotEmpty) {
      await File('${directory.path}/comm').writeAsString('$name\n');
    }
    if (commandLine != null) {
      await File('${directory.path}/cmdline').writeAsString(commandLine);
    }
    if (executable != null) {
      await Link('${directory.path}/exe').create(executable);
    }
    for (var index = 0; index < fdinfo.length; index++) {
      final file = File('${directory.path}/fdinfo/$index');
      await file.parent.create(recursive: true);
      await file.writeAsString(fdinfo[index]);
    }
    final handles = devices.isEmpty
        ? List.filled(fdinfo.length, 'dri/renderD128')
        : devices;
    for (final (index, device) in handles.indexed) {
      final link = Link('${directory.path}/fd/$index');
      await link.parent.create(recursive: true);
      await link.create('$devicePath/$device');
    }
  }

  Future<void> addNvidiaDevices() async {
    for (final name in ['card0', 'renderD129', 'card0-HDMI-A-1']) {
      await Directory('${service.pciPath}/devices/$discrete/drm/$name')
          .create(recursive: true);
    }
    await Directory('${service.pciPath}/drivers/nvidia/$discrete')
        .create(recursive: true);
    await Directory(devicePath).create();
    await File('$devicePath/nvidia0').create();
  }

  test('finds NVIDIA clients from links alone', () async {
    await addNvidiaDevices();
    await process(
      2182,
      name: '.kwin_wayland-w',
      executable: '/nix/store/kwin/bin/.kwin_wayland-wrapped',
      fdinfo: const [],
      devices: const ['dri/card0'],
    );
    await process(
      2283,
      name: 'Xwayland',
      fdinfo: const [],
      devices: const ['dri/card0'],
    );
    await process(
      269541,
      name: '.lutris-wrapped',
      fdinfo: const [],
      devices: const ['dri/renderD129', 'nvidia0', 'nvidia0'],
    );
    await process(
      3000,
      name: 'iGPU client',
      fdinfo: const [],
      devices: const ['dri/renderD128'],
    );
    await process(
      3001,
      name: 'control only',
      fdinfo: const [],
      devices: const ['nvidiactl'],
    );

    final scan = await service.readOpenDevices(discrete);

    expect(scan?.visibilityLimited, isFalse);
    expect(scan?.processes.map((process) => process.name), [
      'Xwayland',
      'kwin_wayland',
      'lutris',
    ]);
    expect(scan?.processes[1].devices, ['$devicePath/dri/card0']);
    expect(scan?.processes.last.devices, [
      '$devicePath/dri/renderD129',
      '$devicePath/nvidia0',
    ]);
    expect(scan?.processes.last.usedMemoryMib, isNull);
    expect(
      (await service.readProcesses(integrated))?.reporting,
      GpuProcessReporting.notReported,
    );
  });

  test(
    'includes audio and shared driver handles belonging to NVIDIA',
    () async {
      await addNvidiaDevices();
      for (final (slot, card, name) in [
        ('0000:01:00.1', 'card7', 'controlC7'),
        ('0000:01:00.1', 'card7', 'pcmC7D3p'),
        ('0000:01:00.1', 'card7', 'hwC7D0'),
        ('0000:05:00.1', 'card2', 'controlC2'),
      ]) {
        await File('${service.pciPath}/devices/$slot/sound/$card/$name/dev')
            .create(recursive: true);
      }
      final card = '${service.pciPath}/devices/$discrete/drm/card0';
      for (final (name, state) in [('DP-2', 'enabled'), ('DP-3', 'disabled')]) {
        final enabled = File('$card/card0-$name/enabled');
        await enabled.parent.create(recursive: true);
        await enabled.writeAsString(state);
      }
      await File('$devicePath/nvidiactl').create();
      await File('$devicePath/nvidia-uvm').create();
      await Directory('$devicePath/nvidia-caps').create();
      await process(
        70,
        name: 'audio service',
        fdinfo: [],
        devices: [
          'snd/controlC7',
          'snd/hwC7D0',
          'snd/pcmC7D3p',
          'snd/controlC2',
        ],
      );
      await process(
        100,
        name: 'compute',
        fdinfo: [],
        devices: ['nvidia-caps/nvidia-cap9', 'nvidia-uvm', 'nvidiactl'],
      );
      await process(
        101,
        name: 'file browser',
        fdinfo: [],
        devices: ['nvidia-caps'],
      );

      final scan = (await service.readOpenDevices(discrete))!;
      expect(scan.enabledOutputs, ['card0-DP-2']);
      final rows = scan.processes;
      expect(rows.map((p) => p.pid), [70, 100]);
      expect(rows.first.devices, [
        '$devicePath/snd/controlC7',
        '$devicePath/snd/hwC7D0',
        '$devicePath/snd/pcmC7D3p',
      ]);
      expect(rows.last.devices, [
        '$devicePath/nvidia-caps/nvidia-cap9',
        '$devicePath/nvidia-uvm',
        '$devicePath/nvidiactl',
      ]);
    },
  );

  test(
    'keeps readable NVIDIA clients when Linux denies access to a link',
    () async {
      await addNvidiaDevices();
      await process(17, name: 'hidden', fdinfo: [], devices: ['nvidia0']);
      await process(18, name: 'visible', fdinfo: [], devices: ['nvidia0']);
      final reader = DrmProcessService(
        procPath: proc.path,
        pciPath: service.pciPath,
        devicePath: devicePath,
        readOwners: (_) async => {},
        readDescriptorTarget: (link) async {
          if (link.path == '${proc.path}/17/fd/0') {
            throw FileSystemException(
              'Cannot read link',
              link.path,
              const OSError('Permission denied', 13),
            );
          }
          return link.target();
        },
      );

      final scan = (await reader.readOpenDevices(discrete))!;

      expect(scan.visibilityLimited, isTrue);
      expect(scan.processes.single.pid, 18);
    },
  );

  test('a closed descriptor leaves the NVIDIA scan complete', () async {
    await addNvidiaDevices();
    await process(17, name: 'exiting', fdinfo: [], devices: ['nvidia0']);
    final reader = DrmProcessService(
      procPath: proc.path,
      pciPath: service.pciPath,
      devicePath: devicePath,
      readDescriptorTarget: (link) async {
        await link.delete();
        return link.target();
      },
    );

    expect(await reader.readOpenDevices(discrete), GpuProcessScan.noClients);
  });

  test(
    'excludes an ambiguous driver node when more than one NVIDIA GPU is bound',
    () async {
      await addNvidiaDevices();
      await Directory('${service.pciPath}/drivers/nvidia/0000:02:00.0')
          .create();
      await process(
        42,
        name: 'renderer',
        fdinfo: const [],
        devices: const ['dri/renderD129', 'nvidia0'],
      );

      final scan = await service.readOpenDevices(discrete);

      expect(scan?.processes.single.devices, ['$devicePath/dri/renderD129']);
    },
  );

  test(
    'reports unavailable when the GPU device nodes cannot be identified',
    () async {
      expect(await service.readOpenDevices(discrete), isNull);
    },
  );

  test(
    'collects processes for the requested GPU and sums their memory',
    () async {
      await process(
        100,
        name: 'video-editor',
        fdinfo: [
          'pos:\t0\n'
              'drm-driver:\tamdgpu\n'
              'drm-pdev:\t0000:05:00.0\n'
              'drm-client-id:\t7\n'
              'drm-memory-vram:\t2048 KiB\n'
              'drm-memory-gtt:\t4096 KiB\n',
        ],
      );
      await process(
        200,
        name: 'browser',
        fdinfo: [
          'pos:\t0\n'
              'drm-pdev:\t0000:05:00.0\n'
              'drm-client-id:\t8\n',
        ],
      );
      await process(
        300,
        name: 'other-gpu',
        fdinfo: [
          'pos:\t0\n'
              'drm-pdev:\t0000:01:00.0\n'
              'drm-memory-vram:\t8192 KiB\n',
        ],
      );

      final scan = (await service.readProcesses('0000:05:00.0'))!;

      expect(scan.reporting, GpuProcessReporting.reported);
      expect(scan.processes.map((process) => (process.pid, process.name)), [
        (200, 'browser'),
        (100, 'video-editor'),
      ]);
      expect(scan.processes.last.usedMemoryMib, 6);
      expect(scan.processes.first.usedMemoryMib, 0);
    },
  );

  test('combines separate DRM clients owned by one process', () async {
    await process(
      42,
      name: 'compositor',
      fdinfo: [
        'drm-pdev:\t0000:05:00.0\n'
            'drm-memory-vram:\t1024 KiB\n',
        'drm-pdev:\t0000:05:00.0\n'
            'drm-memory-gtt:\t3072 KiB\n',
      ],
    );

    final scan = (await service.readProcesses('0000:05:00.0'))!;

    expect(scan.processes.single.pid, 42);
    expect(scan.processes.single.usedMemoryMib, 4);
  });

  test(
    'adds session labels to visible GPU clients and keeps their process names',
    () async {
      await addNvidiaDevices();
      await process(17, name: 'decoder', devices: ['nvidia0'], fdinfo: []);
      await process(18, name: 'renderer', devices: ['nvidia0'], fdinfo: []);
      await process(19, name: 'other', devices: ['nvidiactl'], fdinfo: []);
      final reader = DrmProcessService(
        procPath: proc.path,
        pciPath: service.pciPath,
        devicePath: devicePath,
        readOwners: (pids) async {
          expect(pids, unorderedEquals([17, 18]));
          return {17: 'Example Video Editor'};
        },
      );
      final rows = (await reader.readOpenDevices(discrete))!.processes;
      expect(rows.map((p) => (p.name, p.owner)), [
        ('decoder', 'Example Video Editor'),
        ('renderer', null),
      ]);
    },
  );

  test(
    'keeps process names and memory when the session manager is unavailable',
    () async {
      await process(
        42,
        name: 'renderer',
        fdinfo: ['drm-pdev: $integrated\ndrm-memory-vram: 2048 KiB'],
      );
      final reader = DrmProcessService(
        procPath: proc.path,
        pciPath: service.pciPath,
        devicePath: devicePath,
        readOwners: (_) async => throw StateError('No session bus'),
      );
      final row = (await reader.readProcesses(integrated))!.processes.single;
      expect((row.name, row.owner, row.usedMemoryMib), ('renderer', null, 2));
    },
  );

  test('reports when DRM clients exist without a GPU address', () async {
    await process(
      42,
      name: 'compositor',
      fdinfo: ['drm-driver:\ti915\ndrm-client-id:\t2\n'],
    );

    final scan = (await service.readProcesses('0000:05:00.0'))!;

    expect(scan.reporting, GpuProcessReporting.notReported);
    expect(scan.processes, isEmpty);
  });

  test('reports no clients when procfs has no DRM file descriptors', () async {
    await process(42, name: 'shell', fdinfo: const []);
    await Directory('${proc.path}/not-a-pid').create();

    final scan = (await service.readProcesses('0000:05:00.0'))!;

    expect(scan.reporting, GpuProcessReporting.noClients);
    expect(scan.processes, isEmpty);
  });

  test('reports DRM clients without statistics as not reported', () async {
    await process(42, name: 'compositor', fdinfo: ['pos:\t0\n']);

    final scan = (await service.readProcesses('0000:05:00.0'))!;

    expect(scan.reporting, GpuProcessReporting.notReported);
    expect(scan.processes, isEmpty);
  });

  test('falls back to the command line for a missing process name', () async {
    await process(
      42,
      name: '',
      commandLine: '/usr/bin/renderer\u0000--flag\u0000',
      fdinfo: ['drm-pdev:\t0000:05:00.0\n'],
    );

    final scan = (await service.readProcesses('0000:05:00.0'))!;

    expect(scan.processes.single.name, 'renderer');
  });

  test('reuses a recent scan until the minimum interval passes', () async {
    var now = DateTime(2026, 1, 1);
    final service = DrmProcessService(
      procPath: proc.path,
      pciPath: '${proc.path}/pci',
      devicePath: devicePath,
      minimumInterval: const Duration(seconds: 10),
      clock: () => now,
      readOwners: (_) async => {},
    );
    await process(42, name: 'first', fdinfo: ['drm-pdev:\t0000:05:00.0\n']);

    final first = await service.readProcesses('0000:05:00.0');
    expect(first?.processes.single.name, 'first');

    await process(43, name: 'second', fdinfo: ['drm-pdev:\t0000:05:00.0\n']);
    now = now.add(const Duration(seconds: 5));
    final cached = await service.readProcesses('0000:05:00.0');
    expect(cached?.processes.map((process) => process.name), ['first']);

    now = now.add(const Duration(seconds: 6));
    final refreshed = await service.readProcesses('0000:05:00.0');
    expect(refreshed?.processes.map((process) => process.name), [
      'first',
      'second',
    ]);
  });

  test('returns unavailable when procfs cannot be read', () async {
    await proc.delete(recursive: true);

    expect(await service.readProcesses('0000:05:00.0'), isNull);
  });

  test('cache expiration starts when a scan completes', () async {
    var now = DateTime(2026, 1, 1);
    final pendingOwnerLookup = Completer<Map<int, String>>();
    final scanStarted = Completer<void>();
    var ownerLookups = 0;

    final service = DrmProcessService(
      procPath: proc.path,
      pciPath: '${proc.path}/pci',
      devicePath: devicePath,
      minimumInterval: const Duration(seconds: 10),
      clock: () => now,
      readOwners: (_) {
        ownerLookups++;
        if (!scanStarted.isCompleted) scanStarted.complete();
        return pendingOwnerLookup.future;
      },
    );
    await process(42, name: 'first', fdinfo: ['drm-pdev:\t0000:05:00.0\n']);

    final scanFuture = service.readProcesses('0000:05:00.0');
    await scanStarted.future;

    // Simulate a slow scan whose runtime exceeds minimumInterval before finishing.
    now = now.add(const Duration(seconds: 12));
    pendingOwnerLookup.complete({});
    final first = await scanFuture;
    expect(first?.processes.single.name, 'first');

    // Immediately after completion, a follow-up read reuses the fresh cache.
    await process(43, name: 'second', fdinfo: ['drm-pdev:\t0000:05:00.0\n']);
    now = now.add(const Duration(seconds: 5));
    final cached = await service.readProcesses('0000:05:00.0');
    expect(cached?.processes.map((process) => process.name), ['first']);
    expect(ownerLookups, 1);
  });

  test('concurrent calls share a single in-flight scan', () async {
    final pendingOwnerLookup = Completer<Map<int, String>>();
    final scanStarted = Completer<void>();
    var ownerLookups = 0;

    final service = DrmProcessService(
      procPath: proc.path,
      pciPath: '${proc.path}/pci',
      devicePath: devicePath,
      readOwners: (_) {
        ownerLookups++;
        if (!scanStarted.isCompleted) scanStarted.complete();
        return pendingOwnerLookup.future;
      },
    );
    await process(42, name: 'browser', fdinfo: ['drm-pdev:\t0000:05:00.0\n']);

    final firstFuture = service.readProcesses('0000:05:00.0');
    await scanStarted.future;
    final secondFuture = service.readProcesses('0000:05:00.0');

    pendingOwnerLookup.complete({42: 'Browser Session'});
    final results = await Future.wait([firstFuture, secondFuture]);

    expect(ownerLookups, 1);
    expect(results[0]?.processes.single.owner, 'Browser Session');
    expect(results[1], equals(results[0]));
  });
}
