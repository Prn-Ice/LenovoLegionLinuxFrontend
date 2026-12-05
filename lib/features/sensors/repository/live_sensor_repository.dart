import '../../../core/models/gpu_process_scan.dart';
import '../../../core/services/igpu_sysfs_service.dart';
import '../../../core/services/legion_sysfs_service.dart';
import '../../../core/services/nvidia_smi_service.dart';
import '../../../core/services/package_power_telemetry_service.dart';
import '../models/live_sensor_scope.dart';
import '../models/live_sensor_snapshot.dart';

class LiveSensorRepository {
  const LiveSensorRepository({
    required LegionSysfsService sysfsService,
    required NvidiaSmiService nvidiaSmiService,
    required IgpuSysfsService igpuSysfsService,
    required PackagePowerTelemetryClient packagePowerTelemetryClient,
  }) : _sysfs = sysfsService,
       _nvidia = nvidiaSmiService,
       _igpu = igpuSysfsService,
       _packagePowerTelemetry = packagePowerTelemetryClient;

  final LegionSysfsService _sysfs;
  final NvidiaSmiService _nvidia;
  final IgpuSysfsService _igpu;
  final PackagePowerTelemetryClient _packagePowerTelemetry;

  /// Loads live hardware readings, starting from [baseline] when refreshing.
  ///
  /// When [onReading] is provided, fast sysfs fan and temperature updates
  /// publish before slower readers such as CPU utilization or `nvidia-smi`
  /// finish. [scope] limits polling to the readings used by the active page.
  Future<LiveSensorSnapshot> loadSnapshot({
    LiveSensorSnapshot? baseline,
    void Function(LiveSensorSnapshot)? onReading,
    LiveSensorScope scope = LiveSensorScope.full,
  }) async {
    var cpuName = baseline?.cpuName;
    var cpuTempC = baseline?.cpuTempC;
    var cpuUtil = baseline?.cpuUtilPercent;
    var cpuClock = baseline?.cpuClockGhz;
    var cpuPackagePower = baseline?.cpuPackagePowerW;
    var fan1 = baseline?.fan1Rpm;
    var fan1Max = baseline?.fan1MaxRpm;
    var fan2 = baseline?.fan2Rpm;
    var fan2Max = baseline?.fan2MaxRpm;
    var fan3 = baseline?.fan3Rpm;
    var fan3Max = baseline?.fan3MaxRpm;
    var moboTemp = baseline?.motherboardTempC;
    var batteryDraw = baseline?.batteryPowerDrawW;
    var diskTemp = baseline?.diskTempC;
    var batteryPercent = baseline?.batteryPercent;
    var batteryCharging = baseline?.batteryCharging;
    var nvidia = baseline?.dgpu;
    var igpu = baseline?.igpu;
    final igpuProcesses = baseline?.igpuProcesses;

    LiveSensorSnapshot snapshot() => LiveSensorSnapshot(
      cpuName: cpuName,
      cpuTempC: cpuTempC,
      cpuUtilPercent: cpuUtil,
      cpuClockGhz: cpuClock,
      cpuPackagePowerW: cpuPackagePower,
      fan1Rpm: fan1,
      fan1MaxRpm: fan1Max,
      fan2Rpm: fan2,
      fan2MaxRpm: fan2Max,
      fan3Rpm: fan3,
      fan3MaxRpm: fan3Max,
      igpu: igpu,
      igpuProcesses: igpuProcesses,
      dgpu: nvidia,
      motherboardTempC: moboTemp,
      batteryPercent: batteryPercent,
      batteryCharging: batteryCharging,
      batteryPowerDrawW: batteryDraw,
      diskTempC: diskTemp,
    );

    if (scope == LiveSensorScope.cpuPower) {
      final results = await Future.wait([
        _sysfs.readAverageCpuClockGhz(),
        _packagePowerTelemetry.readPackagePowerWatts(),
      ]);
      cpuClock = results[0];
      cpuPackagePower = results[1];
      return snapshot();
    }

    final full = scope == LiveSensorScope.full;
    final includeFans = full || scope == LiveSensorScope.fans;

    Future<void> readFast<T>(Future<T> result, void Function(T) record) async {
      record(await result);
      if (baseline == null) onReading?.call(snapshot());
    }

    Future<void> loadFastSysfs() async {
      await Future.wait([
        if (full && cpuName == null)
          readFast(_sysfs.readCpuName(), (value) => cpuName = value),
        if (includeFans) ...[
          readFast(_sysfs.readCpuTempC(), (value) => cpuTempC = value),
          readFast(_sysfs.readFan1Rpm(), (value) => fan1 = value),
          readFast(_sysfs.readFan1MaxRpm(), (value) => fan1Max = value),
          readFast(_sysfs.readFan2Rpm(), (value) => fan2 = value),
          readFast(_sysfs.readFan2MaxRpm(), (value) => fan2Max = value),
          readFast(_sysfs.readFan3Rpm(), (value) => fan3 = value),
          readFast(_sysfs.readFan3MaxRpm(), (value) => fan3Max = value),
        ],
        if (full) ...[
          readFast(
            _sysfs.readAverageCpuClockGhz(),
            (value) => cpuClock = value,
          ),
          readFast(_sysfs.readMotherboardTempC(), (value) => moboTemp = value),
          readFast(
            _sysfs.readBatteryPowerDrawW(),
            (value) => batteryDraw = value,
          ),
          readFast(_sysfs.readDiskTempC(), (value) => diskTemp = value),
          readFast(
            _sysfs.readBatteryPercent(),
            (value) => batteryPercent = value,
          ),
          readFast(
            _sysfs.readBatteryStatus(),
            (value) =>
                batteryCharging = value == null ? null : value == 'Charging',
          ),
        ],
        readFast(_igpu.readSnapshot(), (value) => igpu = value),
      ]);
      if (baseline != null) onReading?.call(snapshot());
    }

    Future<void> readSlow<T>(Future<T> result, void Function(T) record) async {
      record(await result);
      onReading?.call(snapshot());
    }

    await Future.wait([
      loadFastSysfs(),
      if (full) ...[
        readSlow(
          _sysfs.readCpuUtilisationPercent(),
          (value) => cpuUtil = value,
        ),
        readSlow(
          _packagePowerTelemetry.readPackagePowerWatts(),
          (value) => cpuPackagePower = value,
        ),
      ],
      readSlow(_nvidia.readSnapshot(), (value) => nvidia = value),
    ]);
    return snapshot();
  }

  /// Reads processes attributed to the integrated GPU separately from fast sensors.
  Future<GpuProcessScan?> loadIgpuProcesses() => _igpu.readProcesses();
}
