import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import '../models/gpu_process.dart';
import '../models/gpu_process_scan.dart';
import 'session_process_owners.dart';

typedef _ProcfsClient = ({
  int pid,
  String name,
  int? memory,
  List<String> devices,
});

typedef _ProcfsScanResult = ({
  List<_ProcfsClient> clients,
  bool readDrmClient,
  bool readPciAddress,
  bool visibilityLimited,
  List<String> enabledOutputs,
});

final _drmNode = RegExp(r'^(card|controlD|renderD)[0-9]+$');
final _soundCard = RegExp(r'^card[0-9]+$');
final _driverNode = RegExp(r'^nvidia[0-9]+$');
final _pciAddressPattern = RegExp(
  r'^[0-9a-f]{4}:[0-9a-f]{2}:[0-9a-f]{2}\.[0-7]$',
);
final _memoryLinePattern = RegExp(
  r'^drm-memory-[^:]+:\s*(\d+)\s*(KiB|MiB)\s*$',
);

/// Reads the GPU device handles and DRM client statistics visible in procfs.
class DrmProcessService {
  DrmProcessService({
    this.procPath = '/proc',
    this.pciPath = '/sys/bus/pci',
    this.devicePath = '/dev',
    this.minimumInterval = const Duration(seconds: 15),
    DateTime Function()? clock,
    Future<Map<int, String>> Function(Iterable<int>)? readOwners,
    this._readDescriptorTarget,
  }) : _clock = clock ?? DateTime.now,
       _readOwners = readOwners ?? readSessionProcessOwners;

  final String procPath;
  final String pciPath;
  final String devicePath;

  /// Reuse recent process scans between sensor polls.
  final Duration minimumInterval;
  final DateTime Function() _clock;
  final Future<Map<int, String>> Function(Iterable<int>) _readOwners;
  final Future<String> Function(Link)? _readDescriptorTarget;

  final _cache = <(String, bool), ({DateTime at, GpuProcessScan? scan})>{};
  final _inFlight = <(String, bool), Future<GpuProcessScan?>>{};

  /// Finds processes whose DRM client statistics identify the requested GPU.
  Future<GpuProcessScan?> readProcesses(String pciAddress) =>
      _read(pciAddress, includeMemory: true);

  /// Finds open devices by reading links without opening GPU devices or fdinfo.
  Future<GpuProcessScan?> readOpenDevices(String pciAddress) =>
      _read(pciAddress, includeMemory: false);

  Future<GpuProcessScan?> _read(
    String pciAddress, {
    required bool includeMemory,
  }) {
    final key = (pciAddress, includeMemory);
    final cached = _cache[key];
    if (cached != null && _clock().difference(cached.at) < minimumInterval) {
      return Future.value(cached.scan);
    }

    final pending = _inFlight[key];
    if (pending != null) return pending;

    final future = _refreshScan(key, pciAddress, includeMemory: includeMemory);
    _inFlight[key] = future;
    return future;
  }

  Future<GpuProcessScan?> _refreshScan(
    (String, bool) key,
    String pciAddress, {
    required bool includeMemory,
  }) async {
    try {
      final scan = await _scan(pciAddress, includeMemory: includeMemory);
      // Record completion time so slow scans do not immediately expire their cache entry.
      _cache[key] = (at: _clock(), scan: scan);
      return scan;
    } finally {
      _inFlight.remove(key);
    }
  }

  Future<GpuProcessScan?> _scan(
    String pciAddress, {
    required bool includeMemory,
  }) async {
    final readDescriptorTarget = _readDescriptorTarget;
    final raw = readDescriptorTarget == null
        ? await _runProcfsScanInIsolate(
            procPath: procPath,
            pciPath: pciPath,
            devicePath: devicePath,
            pciAddress: pciAddress,
            includeMemory: includeMemory,
          )
        : await _scanProcfsAsync(
            pciAddress,
            includeMemory: includeMemory,
            readDescriptorTarget: readDescriptorTarget,
          );
    if (raw == null) return null;

    var owners = <int, String>{};
    if (raw.clients.isNotEmpty) {
      try {
        owners = await _readOwners(raw.clients.map((client) => client.pid));
      } catch (_) {
        // Procfs still supplies the process rows when the session bus is unavailable.
      }
    }
    final processes = [
      for (final client in raw.clients)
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
    final reporting = switch ((
      includeMemory,
      raw.readDrmClient,
      raw.readPciAddress,
    )) {
      (false, _, _) when processes.isNotEmpty => GpuProcessReporting.reported,
      (true, _, true) => GpuProcessReporting.reported,
      (true, true, false) => GpuProcessReporting.notReported,
      _ => GpuProcessReporting.noClients,
    };
    return GpuProcessScan(
      processes: processes,
      reporting: reporting,
      enabledOutputs: raw.enabledOutputs..sort(),
      visibilityLimited: !includeMemory && raw.visibilityLimited,
    );
  }

  Future<_ProcfsScanResult?> _scanProcfsAsync(
    String pciAddress, {
    required bool includeMemory,
    required Future<String> Function(Link) readDescriptorTarget,
  }) async {
    final clients = <_ProcfsClient>[];
    var readDrmClient = false;
    var readPciAddress = false;
    var visibilityLimited = false;
    final enabledOutputs = <String>[];

    try {
      final nodes = await _deviceNodesAsync(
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
              final target = await readDescriptorTarget(fd);
              if (!_matchesGpuNode(target, nodes, devicePath)) continue;
              if (!includeMemory) {
                openDevices.add(target);
                continue;
              }

              readDrmClient = true;
              final contents = await File(
                '${process.path}/fdinfo/${_basename(fd.path)}',
              ).readAsString();
              final parsed = _parseFdInfoMemory(contents, pciAddress);
              if (parsed.hasPciAddress) readPciAddress = true;
              if (parsed.memoryKib != null) {
                memoryKib = (memoryKib ?? 0) + parsed.memoryKib!;
              }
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
          name: await _readNameAsync(pid),
          memory: memoryKib == null ? null : memoryKib ~/ 1024,
          devices: openDevices.toList()..sort(),
        ));
      }
    } on FileSystemException {
      return null;
    }

    return (
      clients: clients,
      readDrmClient: readDrmClient,
      readPciAddress: readPciAddress,
      visibilityLimited: visibilityLimited,
      enabledOutputs: enabledOutputs,
    );
  }

  Future<Set<String>> _deviceNodesAsync(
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

    nodes.addAll(await _audioNodesAsync(pciAddress));

    // Numbered driver files belong to one GPU. Control and capability files
    // are shared by GPUs bound to the NVIDIA driver.
    final driver = Directory('$pciPath/drivers/nvidia');
    if (!await driver.exists()) return nodes;
    final boundGpus = await driver
        .list(followLinks: false)
        .map((entry) => _basename(entry.path))
        .where(_pciAddressPattern.hasMatch)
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

  Future<Set<String>> _audioNodesAsync(String pciAddress) async {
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

  Future<String> _readNameAsync(int pid) async {
    final process = '$procPath/$pid';
    for (final path in ['$process/comm', '$process/cmdline']) {
      try {
        final bytes = await File(path).readAsBytes();
        final name = _decodeProcessName(bytes);
        if (name == null) continue;
        return await _unwrapNameAsync(process, name);
      } on FileSystemException {
        continue;
      }
    }
    return 'Unknown process';
  }

  Future<String> _unwrapNameAsync(String process, String name) async {
    final unwrapped = _unwrapWrapperName(name);
    if (unwrapped != null) return unwrapped;
    if (!name.startsWith('.')) return name;
    try {
      // The executable can supply the full Nix wrapper name when comm truncates it.
      final executable = _basename(await Link('$process/exe').target());
      return _unwrapTruncatedWrapperName(name, executable);
    } on FileSystemException {
      return name;
    }
  }
}

Future<_ProcfsScanResult?> _runProcfsScanInIsolate({
  required String procPath,
  required String pciPath,
  required String devicePath,
  required String pciAddress,
  required bool includeMemory,
}) => Isolate.run(
  () => _scanProcfsSync(
    procPath: procPath,
    pciPath: pciPath,
    devicePath: devicePath,
    pciAddress: pciAddress,
    includeMemory: includeMemory,
  ),
);

/// Scans `/proc` synchronously inside a worker isolate so UI frames stay smooth.
_ProcfsScanResult? _scanProcfsSync({
  required String procPath,
  required String pciPath,
  required String devicePath,
  required String pciAddress,
  required bool includeMemory,
}) {
  final clients = <_ProcfsClient>[];
  var readDrmClient = false;
  var readPciAddress = false;
  var visibilityLimited = false;
  final enabledOutputs = <String>[];

  try {
    final nodes = _deviceNodesSync(
      pciPath: pciPath,
      devicePath: devicePath,
      pciAddress: pciAddress,
      enabledOutputs: includeMemory ? null : enabledOutputs,
    );
    if (nodes.isEmpty) return null;

    for (final process in Directory(procPath).listSync(followLinks: false)) {
      final pid = int.tryParse(_basename(process.path));
      if (pid == null) continue;

      final openDevices = <String>{};
      int? memoryKib;
      try {
        final descriptors = Directory('${process.path}/fd');
        for (final fd in descriptors.listSync(followLinks: false)) {
          if (fd is! Link) continue;
          try {
            // Reading the link leaves its target unopened.
            final target = fd.targetSync();
            if (!_matchesGpuNode(target, nodes, devicePath)) continue;
            if (!includeMemory) {
              openDevices.add(target);
              continue;
            }

            readDrmClient = true;
            final contents = File(
              '${process.path}/fdinfo/${_basename(fd.path)}',
            ).readAsStringSync();
            final parsed = _parseFdInfoMemory(contents, pciAddress);
            if (parsed.hasPciAddress) readPciAddress = true;
            if (parsed.memoryKib != null) {
              memoryKib = (memoryKib ?? 0) + parsed.memoryKib!;
            }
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
        name: _readNameSync(procPath, pid),
        memory: memoryKib == null ? null : memoryKib ~/ 1024,
        devices: openDevices.toList()..sort(),
      ));
    }
  } on FileSystemException {
    return null;
  }

  return (
    clients: clients,
    readDrmClient: readDrmClient,
    readPciAddress: readPciAddress,
    visibilityLimited: visibilityLimited,
    enabledOutputs: enabledOutputs,
  );
}

Set<String> _deviceNodesSync({
  required String pciPath,
  required String devicePath,
  required String pciAddress,
  required List<String>? enabledOutputs,
}) {
  final nodes = <String>{};
  final drm = Directory('$pciPath/devices/$pciAddress/drm');
  if (drm.existsSync()) {
    for (final entry in drm.listSync(followLinks: false)) {
      final name = _basename(entry.path);
      if (!_drmNode.hasMatch(name)) continue;
      nodes.add('$devicePath/dri/$name');
      if (enabledOutputs != null && name.startsWith('card')) {
        for (final connector in Directory(
          entry.path,
        ).listSync(followLinks: false)) {
          final connectorName = _basename(connector.path);
          if (!connectorName.startsWith('$name-')) continue;
          try {
            final enabled = File('${connector.path}/enabled')
                .readAsStringSync();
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

  nodes.addAll(_audioNodesSync(pciPath, devicePath, pciAddress));

  // Numbered driver files belong to one GPU. Control and capability files
  // are shared by GPUs bound to the NVIDIA driver.
  final driver = Directory('$pciPath/drivers/nvidia');
  if (!driver.existsSync()) return nodes;
  final boundGpus = driver
      .listSync(followLinks: false)
      .map((entry) => _basename(entry.path))
      .where(_pciAddressPattern.hasMatch)
      .toList();
  if (!boundGpus.contains(pciAddress)) return nodes;

  final numbered = <String>[];
  for (final entry in Directory(devicePath).listSync(followLinks: false)) {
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

Set<String> _audioNodesSync(
  String pciPath,
  String devicePath,
  String pciAddress,
) {
  final nodes = <String>{};
  final slot = pciAddress.split('.').first;
  for (final function in Directory(
    '$pciPath/devices',
  ).listSync(followLinks: false)) {
    if (!_basename(function.path).startsWith('$slot.')) continue;
    final sound = Directory('${function.path}/sound');
    if (!sound.existsSync()) continue;
    for (final card in sound.listSync(followLinks: false)) {
      if (!_soundCard.hasMatch(_basename(card.path))) continue;
      for (final entry in Directory(card.path).listSync(followLinks: false)) {
        if (entry is Directory && File('${entry.path}/dev').existsSync()) {
          nodes.add('$devicePath/snd/${_basename(entry.path)}');
        }
      }
    }
  }
  return nodes;
}

String _readNameSync(String procPath, int pid) {
  final process = '$procPath/$pid';
  for (final path in ['$process/comm', '$process/cmdline']) {
    try {
      final bytes = File(path).readAsBytesSync();
      final name = _decodeProcessName(bytes);
      if (name == null) continue;
      final unwrapped = _unwrapWrapperName(name);
      if (unwrapped != null) return unwrapped;
      if (!name.startsWith('.')) return name;
      try {
        // The executable can supply the full Nix wrapper name when comm truncates it.
        final executable = _basename(Link('$process/exe').targetSync());
        return _unwrapTruncatedWrapperName(name, executable);
      } on FileSystemException {
        return name;
      }
    } on FileSystemException {
      continue;
    }
  }
  return 'Unknown process';
}

bool _matchesGpuNode(String target, Set<String> nodes, String devicePath) {
  if (nodes.contains(target)) return true;
  return target.startsWith('$devicePath/nvidia') &&
      nodes.contains('${File(target).parent.path}/');
}

({bool hasPciAddress, int? memoryKib}) _parseFdInfoMemory(
  String contents,
  String pciAddress,
) {
  final lines = contents.split('\n');
  final address = lines
      .where((line) => line.startsWith('drm-pdev:'))
      .firstOrNull;
  if (address == null) return (hasPciAddress: false, memoryKib: null);
  if (_valueOf(address) != pciAddress) {
    return (hasPciAddress: true, memoryKib: null);
  }
  final totalKib = lines
      .where((line) => line.startsWith('drm-memory-'))
      .fold<int>(0, (sum, line) => sum + _memoryKib(line));
  return (hasPciAddress: true, memoryKib: totalKib);
}

// Linux reports EPERM or EACCES when procfs blocks access.
bool _isAccessDenied(FileSystemException error) =>
    switch (error.osError?.errorCode) {
      1 || 13 => true,
      _ => false,
    };

int _memoryKib(String line) {
  final match = _memoryLinePattern.firstMatch(line.trim());
  if (match == null) return 0;
  final amount = int.tryParse(match.group(1)!) ?? 0;
  return match.group(2) == 'MiB' ? amount * 1024 : amount;
}

String _valueOf(String line) => line.substring(line.indexOf(':') + 1).trim();

String? _decodeProcessName(List<int> bytes) {
  final value = utf8.decode(bytes, allowMalformed: true).trim();
  if (value.isEmpty) return null;
  return _basename(value.split('\u0000').first);
}

String? _unwrapWrapperName(String name) {
  const suffix = '-wrapped';
  if (name.startsWith('.') && name.endsWith(suffix)) {
    return name.substring(1, name.length - suffix.length);
  }
  return null;
}

String _unwrapTruncatedWrapperName(String name, String executable) {
  const suffix = '-wrapped';
  if (executable.startsWith(name) && executable.endsWith(suffix)) {
    return executable.substring(1, executable.length - suffix.length);
  }
  return name;
}

String _basename(String path) => path.split('/').last;
