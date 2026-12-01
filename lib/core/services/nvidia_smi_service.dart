import 'dart:async';
import 'dart:io';

import '../models/gpu_reading.dart';

typedef NvidiaSample = ({DateTime time, GpuReading reading});

class NvidiaSmiService {
  NvidiaSmiService({
    this._pciDevicesPath = '/sys/bus/pci/devices',
    Future<ProcessResult> Function(String, List<String>)? runProcess,
    Duration Function()? elapsed,
  }) : _runProcess = runProcess ?? _runNvidiaSmi,
       _elapsed = elapsed ?? _startClock();

  final String _pciDevicesPath;
  final Future<ProcessResult> Function(String, List<String>) _runProcess;
  final Duration Function() _elapsed;
  Future<GpuReading?>? _pending;
  String? _quietDevice;
  Duration _retryAt = Duration.zero;
  GpuReading? _idleReading;
  NvidiaSample? _latestSample;
  NvidiaSample? _latestBusySample;

  static Duration Function() _startClock() {
    final clock = Stopwatch()..start();
    return () => clock.elapsed;
  }

  /// Keep the last working sample in the interval, even if the GPU idles afterward.
  Future<NvidiaSample?> readHistorySample(DateTime since) async {
    final busy = _latestBusySample;
    if (busy != null && busy.time.isAfter(since)) return busy;
    final sample = _latestSample;
    if (sample != null && sample.time.isAfter(since)) return sample;
    await readSnapshot(allowCached: false);
    final fresh = _latestSample;
    return fresh != null && fresh.time.isAfter(since) ? fresh : null;
  }

  /// The live view keeps the last idle sample until the GPU sleeps.
  Future<GpuReading?> readSnapshot({bool allowCached = true}) async {
    final reading = await (_pending ??= _sample().whenComplete(
      () => _pending = null,
    ));
    return reading ?? (allowCached ? _idleReading : null);
  }

  Future<GpuReading?> _sample() async {
    try {
      final address = await _activeDevice();
      if (address == null) {
        _quietDevice = null;
        _idleReading = null;
        return null;
      }
      if (address == _quietDevice && _elapsed() < _retryAt) return null;
      _idleReading = null;
      final reading = await _query(address);
      if (reading != null) {
        _latestSample = (time: DateTime.now(), reading: reading);
      }
      if ((reading?.usagePercent ?? 0) > 0) {
        _latestBusySample = _latestSample;
        _quietDevice = null;
      } else {
        _idleReading = reading;
        _quietDevice = address;
        _retryAt = _elapsed() + await _quietInterval(address);
      }
      return reading;
    } catch (_) {
      _idleReading = null;
      return null;
    }
  }

  Future<Duration> _quietInterval(String address) async {
    // On the RTX 4060, runtime suspend took about 15 seconds after rendering.
    const minimum = Duration(seconds: 30);
    try {
      final delay = await File(
        '$_pciDevicesPath/$address/power/autosuspend_delay_ms',
      ).readAsString();
      final configured = Duration(
        milliseconds: int.tryParse(delay.trim()) ?? 0,
      );
      if (configured >= minimum) return configured + const Duration(seconds: 2);
    } on FileSystemException {
      // Drivers can manage their own delay.
    }
    return minimum;
  }

  Future<GpuReading?> _query(String address) async {
    try {
      final result = await _runProcess('nvidia-smi', [
        '--id=$address',
        '--query-gpu=name,utilization.gpu,clocks.gr,temperature.gpu,'
            'fan.speed,memory.used,memory.total,power.draw,pstate',
        '--format=csv,noheader,nounits',
      ]);
      if (result.exitCode != 0) return null;
      return parseCsvOutput('${result.stdout}');
    } catch (_) {
      return null;
    }
  }

  static Future<ProcessResult> _runNvidiaSmi(
    String executable,
    List<String> args,
  ) async {
    final process = await Process.start(executable, args);
    final timeout = Timer(
      const Duration(seconds: 4),
      () => process.kill(ProcessSignal.sigkill),
    );
    try {
      final (output, _, code) = await (
        process.stdout.transform(systemEncoding.decoder).join(),
        process.stderr.drain<void>(),
        process.exitCode,
      ).wait;
      return ProcessResult(process.pid, code, output, '');
    } finally {
      timeout.cancel();
    }
  }

  Future<String?> _activeDevice() async {
    final addresses = <String>[];
    await for (final device in Directory(_pciDevicesPath).list()) {
      try {
        final vendor = (await File(
          '${device.path}/vendor',
        ).readAsString()).trim();
        if (vendor != '0x10de') continue;
        final deviceClass = int.tryParse(
          (await File('${device.path}/class').readAsString()).trim(),
        );
        if (deviceClass == null || deviceClass >> 16 != 0x03) continue;
        // Include sleeping GPUs so the PCI address stays unambiguous.
        addresses.add(device.path);
      } on FileSystemException {
        continue;
      }
    }
    if (addresses.length != 1) return null;
    final path = addresses.single;
    final runtime = (await File(
      '$path/power/runtime_status',
    ).readAsString()).trim();
    if (runtime != 'active' && runtime != 'unsupported') return null;
    return path.split('/').last;
  }

  static GpuReading? parseCsvOutput(String output) {
    final lines = output
        .split(RegExp(r'\r?\n'))
        .map((line) => line.trim())
        .where((line) => line.isNotEmpty);
    if (lines.isEmpty) return null;
    final parts = lines.first.split(',').map((part) => part.trim()).toList();
    if (parts.length != 9) return null;

    double? parseDouble(String value) {
      final number = double.tryParse(value.trim());
      return number != null && number.isFinite && number >= 0 ? number : null;
    }

    int? parseInt(String value) =>
        int.tryParse(value.replaceAll('[Not Supported]', '').trim());
    String? parseString(String value) {
      final cleaned = value.trim();
      if (cleaned.isEmpty || cleaned == '[Not Supported]' || cleaned == 'N/A') {
        return null;
      }
      return cleaned;
    }

    final clockMhz = parseDouble(parts[2]);
    final usage = parseDouble(parts[1]);
    final vramUsedMib = parseDouble(parts[5]);
    final vramTotalMib = parseDouble(parts[6]);
    return GpuReading(
      name: parseString(parts[0]),
      usagePercent: usage != null && usage <= 100 ? usage : null,
      clockGhz: clockMhz == null ? null : clockMhz / 1000.0,
      tempC: parseDouble(parts[3]),
      fanPercent: parseInt(parts[4]),
      vramUsedGb: vramUsedMib == null ? null : vramUsedMib / 1024.0,
      vramTotalGb: vramTotalMib == null ? null : vramTotalMib / 1024.0,
      powerDrawW: parseDouble(parts[7]),
      performanceState: parseString(parts[8]),
    );
  }
}
