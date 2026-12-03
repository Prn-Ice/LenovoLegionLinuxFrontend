import 'dart:convert';
import 'dart:io';

import '../models/gpu_process.dart';
import '../models/gpu_process_scan.dart';
import 'session_process_owners.dart';

/// Reads the GPU device handles and DRM client statistics visible in procfs.
class DrmProcessService {
  DrmProcessService({
    this.procPath = '/proc',
    this.pciPath = '/sys/bus/pci',
    this.devicePath = '/dev',
    this.minimumInterval = const Duration(seconds: 15),
    DateTime Function()? clock,
    Future<Map<int, String>> Function(Iterable<int>)? readOwners,
    Future<String> Function(Link)? readDescriptorTarget,
  }) : _clock = clock ?? DateTime.now,
       _readOwners = readOwners ?? readSessionProcessOwners,
       _readDescriptorTarget =
           readDescriptorTarget ?? ((link) => link.target());

  final String procPath;
  final String pciPath;
  final String devicePath;

  /// Reuse recent process scans between sensor polls.
  final Duration minimumInterval;
  final DateTime Function() _clock;
  final Future<Map<int, String>> Function(Iterable<int>) _readOwners;
  final Future<String> Function(Link) _readDescriptorTarget;

  static final _drmNode = RegExp(r'^(card|controlD|renderD)[0-9]+$');
  static final _soundCard = RegExp(r'^card[0-9]+$');
  static final _driverNode = RegExp(r'^nvidia[0-9]+$');
  static final _pciAddress = RegExp(
    r'^[0-9a-f]{4}:[0-9a-f]{2}:[0-9a-f]{2}\.[0-7]$',
  );

  final _cache = <(String, bool), ({DateTime at, GpuProcessScan? scan})>{};

  /// Finds processes whose DRM client statistics identify the requested GPU.
  Future<GpuProcessScan?> readProcesses(String pciAddress) =>
      _read(pciAddress, includeMemory: true);

  /// Finds open devices by reading links without opening GPU devices or fdinfo.
  Future<GpuProcessScan?> readOpenDevices(String pciAddress) =>
      _read(pciAddress, includeMemory: false);

  Future<GpuProcessScan?> _read(
    String pciAddress, {
    required bool includeMemory,
  }) async {
    final now = _clock();
    final key = (pciAddress, includeMemory);
    final cached = _cache[key];
    if (cached != null && now.difference(cached.at) < minimumInterval) {
      return cached.scan;
    }

    final scan = await _scan(pciAddress, includeMemory: includeMemory);
    _cache[key] = (at: now, scan: scan);
    return scan;
  }

  Future<GpuProcessScan?> _scan(
    String pciAddress, {
    required bool includeMemory,
  }) async {
    final clients =
        <({int pid, String name, int? memory, List<String> devices})>[];
    var readDrmClient = false;
    var readPciAddress = false;
    var visibilityLimited = false;
    final enabledOutputs = <String>[];

    try {
      final nodes = await _deviceNodes(
        pciAddress,
        enabledOutputs: includeMemory ? null : enabledOutputs,
      );
      if (nodes.isEmpty) return null;

      await for (final process in Directory(
        procPath,
      ).list(followLinks: false)) {
        final pid = int.tryParse(_basename(process.path));
        if (pid == null) continue;

        final openDevices = <String>{};
        int? memoryKib;
        try {
          final descriptors = Directory('${process.path}/fd');
          await for (final fd in descriptors.list(followLinks: false)) {
            if (fd is! Link) continue;
            try {
              // Reading the link leaves its target unopened.
              final target = await _readDescriptorTarget(fd);
              if (!nodes.contains(target) &&
                  !(target.startsWith('$devicePath/nvidia') &&
                      nodes.contains('${File(target).parent.path}/'))) {
                continue;
              }
              if (!includeMemory) {
                openDevices.add(target);
                continue;
              }

              readDrmClient = true;
              final contents = await File(
                '${process.path}/fdinfo/${_basename(fd.path)}',
              ).readAsString();
              final lines = contents.split('\n');
              final address = lines
                  .where((line) => line.startsWith('drm-pdev:'))
                  .firstOrNull;
              if (address == null) continue;
              readPciAddress = true;
              if (_valueOf(address) != pciAddress) continue;

              memoryKib = lines
                  .where((line) => line.startsWith('drm-memory-'))
                  .fold<int>(
                    memoryKib ?? 0,
                    (sum, line) => sum + _memoryKib(line),
                  );
            } on FileSystemException catch (error) {
              visibilityLimited |= _isAccessDenied(error);
            }
          }
        } on FileSystemException catch (error) {
          visibilityLimited |= _isAccessDenied(error);
        }

        if (openDevices.isEmpty && memoryKib == null) continue;
        clients.add((
          pid: pid,
          name: await _readName(pid),
          memory: memoryKib == null ? null : memoryKib ~/ 1024,
          devices: openDevices.toList()..sort(),
        ));
      }
    } on FileSystemException {
      return null;
    }

    var owners = <int, String>{};
    if (clients.isNotEmpty) {
      try {
        owners = await _readOwners(clients.map((client) => client.pid));
      } catch (_) {
        // Procfs still supplies the process rows when the session bus is unavailable.
      }
    }
    final processes = [
      for (final client in clients)
        GpuProcess(
          pid: client.pid,
          name: client.name,
          owner: owners[client.pid],
          usedMemoryMib: client.memory,
          devices: client.devices,
        ),
    ];
    processes.sort((a, b) {
      final byName = (a.owner ?? a.name).compareTo(b.owner ?? b.name);
      return byName != 0 ? byName : a.pid.compareTo(b.pid);
    });
    final reporting = switch ((includeMemory, readDrmClient, readPciAddress)) {
      (false, _, _) when processes.isNotEmpty => GpuProcessReporting.reported,
      (true, _, true) => GpuProcessReporting.reported,
      (true, true, false) => GpuProcessReporting.notReported,
      _ => GpuProcessReporting.noClients,
    };
    return GpuProcessScan(
      processes: processes,
      reporting: reporting,
      enabledOutputs: enabledOutputs..sort(),
      visibilityLimited: !includeMemory && visibilityLimited,
    );
  }

  // Linux reports EPERM or EACCES when procfs blocks access.
  static bool _isAccessDenied(FileSystemException error) =>
      switch (error.osError?.errorCode) {
        1 || 13 => true,
        _ => false,
      };

  Future<Set<String>> _deviceNodes(
    String pciAddress, {
    required List<String>? enabledOutputs,
  }) async {
    final nodes = <String>{};
    final drm = Directory('$pciPath/devices/$pciAddress/drm');
    if (await drm.exists()) {
      await for (final entry in drm.list(followLinks: false)) {
        final name = _basename(entry.path);
        if (!_drmNode.hasMatch(name)) continue;
        nodes.add('$devicePath/dri/$name');
        if (enabledOutputs != null && name.startsWith('card')) {
          await for (final connector in Directory(
            entry.path,
          ).list(followLinks: false)) {
            final connectorName = _basename(connector.path);
            if (!connectorName.startsWith('$name-')) continue;
            try {
              final enabled = await File('${connector.path}/enabled')
                  .readAsString();
              if (enabled.trim() == 'enabled') {
                enabledOutputs.add(connectorName);
              }
            } on PathNotFoundException {
              // A connector can disappear during a hotplug.
              continue;
            }
          }
        }
      }
    }
    if (enabledOutputs == null) return nodes;

    nodes.addAll(await _audioNodes(pciAddress));

    // Numbered driver files belong to one GPU. Control and capability files
    // are shared by GPUs bound to the NVIDIA driver.
    final driver = Directory('$pciPath/drivers/nvidia');
    if (!await driver.exists()) return nodes;
    final boundGpus = await driver
        .list(followLinks: false)
        .map((entry) => _basename(entry.path))
        .where(_pciAddress.hasMatch)
        .toList();
    if (!boundGpus.contains(pciAddress)) return nodes;

    final numbered = <String>[];
    await for (final entry in Directory(devicePath).list(followLinks: false)) {
      final name = _basename(entry.path);
      if (!name.startsWith('nvidia')) continue;
      if (entry is Directory) {
        // Capability directories can be searchable only by root. A procfs
        // link still identifies a handle inside one of these directories.
        nodes.add('${entry.path}/');
      } else if (_driverNode.hasMatch(name)) {
        numbered.add(entry.path);
      } else if (entry is File) {
        nodes.add(entry.path);
      }
    }
    if (boundGpus.length == 1 && numbered.length == 1) {
      nodes.add(numbered.single);
    }
    return nodes;
  }

  Future<Set<String>> _audioNodes(String pciAddress) async {
    final nodes = <String>{};
    final slot = pciAddress.split('.').first;
    await for (final function in Directory(
      '$pciPath/devices',
    ).list(followLinks: false)) {
      if (!_basename(function.path).startsWith('$slot.')) continue;
      final sound = Directory('${function.path}/sound');
      if (!await sound.exists()) continue;
      await for (final card in sound.list(followLinks: false)) {
        if (!_soundCard.hasMatch(_basename(card.path))) continue;
        await for (final entry in Directory(
          card.path,
        ).list(followLinks: false)) {
          if (entry is Directory && await File('${entry.path}/dev').exists()) {
            nodes.add('$devicePath/snd/${_basename(entry.path)}');
          }
        }
      }
    }
    return nodes;
  }

  int _memoryKib(String line) {
    final match = RegExp(r'^drm-memory-[^:]+:\s*(\d+)\s*(KiB|MiB)\s*$')
        .firstMatch(line.trim());
    if (match == null) return 0;
    final amount = int.tryParse(match.group(1)!) ?? 0;
    return match.group(2) == 'MiB' ? amount * 1024 : amount;
  }

  String _valueOf(String line) => line.substring(line.indexOf(':') + 1).trim();

  Future<String> _readName(int pid) async {
    final process = '$procPath/$pid';
    for (final path in ['$process/comm', '$process/cmdline']) {
      try {
        final bytes = await File(path).readAsBytes();
        final value = utf8.decode(bytes, allowMalformed: true).trim();
        if (value.isEmpty) continue;
        final name = _basename(value.split('\u0000').first);
        return await _unwrapName(process, name);
      } on FileSystemException {
        continue;
      }
    }
    return 'Unknown process';
  }

  Future<String> _unwrapName(String process, String name) async {
    if (!name.startsWith('.')) return name;
    const suffix = '-wrapped';
    if (name.endsWith(suffix)) {
      return name.substring(1, name.length - suffix.length);
    }
    try {
      // The executable can supply the full Nix wrapper name when comm truncates it.
      final executable = _basename(await Link('$process/exe').target());
      if (executable.startsWith(name) && executable.endsWith(suffix)) {
        return executable.substring(1, executable.length - suffix.length);
      }
    } on FileSystemException {
      return name;
    }
    return name;
  }

  static String _basename(String path) => path.split('/').last;
}
