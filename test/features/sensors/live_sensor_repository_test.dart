import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:legion_frontend/core/models/gpu_process.dart';
import 'package:legion_frontend/core/models/gpu_process_scan.dart';
import 'package:legion_frontend/core/models/gpu_reading.dart';
import 'package:legion_frontend/core/services/igpu_sysfs_service.dart';
import 'package:legion_frontend/core/services/legion_sysfs_service.dart';
import 'package:legion_frontend/core/services/nvidia_smi_service.dart';
import 'package:legion_frontend/core/services/package_power_telemetry_service.dart';
import 'package:legion_frontend/features/sensors/models/live_sensor_scope.dart';
import 'package:legion_frontend/features/sensors/models/live_sensor_snapshot.dart';
import 'package:legion_frontend/features/sensors/repository/live_sensor_repository.dart';
import 'package:mocktail/mocktail.dart';

class _MockSysfs extends Mock implements LegionSysfsService {}

class _MockNvidia extends Mock implements NvidiaSmiService {}

class _MockIgpu extends Mock implements IgpuSysfsService {}

class _MockPackagePower extends Mock implements PackagePowerTelemetryClient {}

void main() {
  late _MockSysfs sysfs;
  late _MockNvidia nvidia;
  late _MockIgpu igpu;
  late _MockPackagePower packagePower;
  late LiveSensorRepository repository;

  setUp(() {
    sysfs = _MockSysfs();
    nvidia = _MockNvidia();
    igpu = _MockIgpu();
    packagePower = _MockPackagePower();
    repository = LiveSensorRepository(
      sysfsService: sysfs,
      nvidiaSmiService: nvidia,
      igpuSysfsService: igpu,
      packagePowerTelemetryClient: packagePower,
    );

    when(sysfs.readCpuName).thenAnswer((_) async => 'Test CPU');
    when(sysfs.readCpuTempC).thenAnswer((_) async => 62);
    when(sysfs.readCpuUtilisationPercent).thenAnswer((_) async => 18);
    when(sysfs.readAverageCpuClockGhz).thenAnswer((_) async => 3.1);
    when(sysfs.readFan1Rpm).thenAnswer((_) async => null);
    when(sysfs.readFan1MaxRpm).thenAnswer((_) async => null);
    when(sysfs.readFan2Rpm).thenAnswer((_) async => null);
    when(sysfs.readFan2MaxRpm).thenAnswer((_) async => null);
    when(sysfs.readFan3Rpm).thenAnswer((_) async => null);
    when(sysfs.readFan3MaxRpm).thenAnswer((_) async => null);
    when(sysfs.readMotherboardTempC).thenAnswer((_) async => null);
    when(sysfs.readBatteryPowerDrawW).thenAnswer((_) async => null);
    when(sysfs.readDiskTempC).thenAnswer((_) async => null);
    when(sysfs.readBatteryPercent).thenAnswer((_) async => null);
    when(sysfs.readBatteryStatus).thenAnswer((_) async => null);
    when(igpu.readSnapshot)
        .thenAnswer((_) async => const GpuReading(usagePercent: 12, tempC: 48));
    when(igpu.readProcesses).thenAnswer((_) async => null);
    when(packagePower.readPackagePowerWatts).thenAnswer((_) async => 24.5);
  });

  test('propagates package power into the dGPU snapshot', () async {
    when(nvidia.readSnapshot).thenAnswer(
      (_) async => const GpuReading(
        name: 'Test GPU',
        usagePercent: 65,
        tempC: 62,
        performanceState: 'P2',
      ),
    );

    final snapshot = await repository.loadSnapshot();

    expect(snapshot.cpuPackagePowerW, 24.5);
    expect(snapshot.fan3Rpm, isNull);
    expect(snapshot.dgpu?.performanceState, 'P2');
    expect(snapshot.dgpu?.usagePercent, 65);
    expect(snapshot.dgpu?.tempC, 62);
    expect(snapshot.igpu?.usagePercent, 12);
    expect(snapshot.igpu?.tempC, 48);
    verify(packagePower.readPackagePowerWatts).called(1);
  });

  test('publishes CPU temperature while NVIDIA telemetry is pending', () async {
    final pendingNvidia = Completer<GpuReading?>();
    final temperature = Completer<double>();
    when(nvidia.readSnapshot).thenAnswer((_) => pendingNvidia.future);
    final readings = repository.loadSnapshot(
      onReading: (snapshot) {
        final cpuTemp = snapshot.cpuTempC;
        if (cpuTemp != null && !temperature.isCompleted) {
          temperature.complete(cpuTemp);
        }
      },
    );

    expect(await temperature.future, 62);
    pendingNvidia.complete(const GpuReading(usagePercent: 40, tempC: 59));
    expect((await readings).dgpu?.tempC, 59);
  });

  test('loadSnapshot skips integrated GPU process scans; loadIgpuProcesses reads them', () async {
    when(nvidia.readSnapshot).thenAnswer((_) async => null);
    when(igpu.readProcesses).thenAnswer(
      (_) async => const GpuProcessScan(
        processes: [GpuProcess(pid: 77, name: 'browser', usedMemoryMib: 96)],
        reporting: GpuProcessReporting.reported,
      ),
    );

    final snapshot = await repository.loadSnapshot();
    expect(snapshot.igpuProcesses, isNull);
    verifyNever(igpu.readProcesses);

    final scan = await repository.loadIgpuProcesses();
    expect(scan?.processes.single.pid, 77);
    expect(scan?.reporting, GpuProcessReporting.reported);
    verify(igpu.readProcesses).called(1);
  });

  test('publishes fast fan and temperature updates against baseline while NVIDIA is pending', () async {
    const priorDgpu = GpuReading(usagePercent: 30, tempC: 55);
    const priorProcesses = GpuProcessScan(
      processes: [GpuProcess(pid: 77, name: 'browser')],
      reporting: GpuProcessReporting.reported,
    );
    final baseline = LiveSensorSnapshot(
      cpuName: 'Baseline CPU',
      cpuTempC: 48,
      cpuUtilPercent: 10,
      cpuClockGhz: 2.5,
      cpuPackagePowerW: 18,
      fan1Rpm: 1900,
      fan2Rpm: 1800,
      dgpu: priorDgpu,
      igpuProcesses: priorProcesses,
      motherboardTempC: null,
      batteryPercent: null,
      batteryCharging: null,
      batteryPowerDrawW: null,
      diskTempC: null,
    );

    when(sysfs.readFan1Rpm).thenAnswer((_) async => 2600);
    when(sysfs.readFan2Rpm).thenAnswer((_) async => 2500);
    when(sysfs.readCpuTempC).thenAnswer((_) async => 64);

    final pendingNvidia = Completer<GpuReading?>();
    final fastUpdate = Completer<LiveSensorSnapshot>();
    when(nvidia.readSnapshot).thenAnswer((_) => pendingNvidia.future);

    final readings = repository.loadSnapshot(
      baseline: baseline,
      onReading: (snapshot) {
        if (snapshot.fan1Rpm == 2600 && !fastUpdate.isCompleted) {
          fastUpdate.complete(snapshot);
        }
      },
    );

    final progressive = await fastUpdate.future;
    expect(progressive.cpuName, 'Baseline CPU');
    expect(progressive.fan1Rpm, 2600);
    expect(progressive.fan2Rpm, 2500);
    expect(progressive.cpuTempC, 64);
    expect(progressive.dgpu, priorDgpu);
    expect(progressive.igpuProcesses, priorProcesses);
    verifyNever(sysfs.readCpuName);

    pendingNvidia.complete(const GpuReading(usagePercent: 52, tempC: 61));
    final completed = await readings;
    expect(completed.dgpu?.tempC, 61);
    expect(completed.igpuProcesses, priorProcesses);
  });

  test(
    'propagates optional third fan telemetry without inventing a value',
    () async {
      when(nvidia.readSnapshot).thenAnswer((_) async => null);
      when(sysfs.readFan3Rpm).thenAnswer((_) async => 2300);
      when(sysfs.readFan3MaxRpm).thenAnswer((_) async => 6500);

      final snapshot = await repository.loadSnapshot();

      expect(snapshot.fan3Rpm, 2300);
      expect(snapshot.fan3MaxRpm, 6500);
    },
  );

  test('propagates unavailable package power into the iGPU snapshot', () async {
    when(nvidia.readSnapshot).thenAnswer((_) async => null);
    when(packagePower.readPackagePowerWatts).thenAnswer((_) async => null);

    final snapshot = await repository.loadSnapshot();

    expect(snapshot.cpuPackagePowerW, isNull);
    expect(snapshot.dgpu, isNull);
    expect(snapshot.igpu?.usagePercent, 12);
    verifyNever(sysfs.readGpuTempC);
    verify(packagePower.readPackagePowerWatts).called(1);
  });

  test('missing iGPU does not hide or replace discrete GPU readings', () async {
    when(igpu.readSnapshot).thenAnswer((_) async => null);
    when(nvidia.readSnapshot)
        .thenAnswer((_) async => const GpuReading(usagePercent: 0));
    final snapshot = await repository.loadSnapshot();
    expect(snapshot.igpu, isNull);
    expect(snapshot.dgpu?.usagePercent, 0);
  });

  test('an iGPU-only usage change produces a new snapshot', () async {
    when(nvidia.readSnapshot).thenAnswer((_) async => null);
    final before = await repository.loadSnapshot();
    when(igpu.readSnapshot)
        .thenAnswer((_) async => const GpuReading(usagePercent: 25, tempC: 48));
    final after = await repository.loadSnapshot();
    expect(after, isNot(before));
    expect(after.igpu?.usagePercent, 25);
  });

  test('cpuPower scope reads only clock and package power while preserving baseline', () async {
    const baseline = LiveSensorSnapshot(
      cpuName: 'Baseline CPU',
      cpuTempC: 60,
      cpuUtilPercent: 20,
      cpuClockGhz: 2.0,
      cpuPackagePowerW: 15,
      fan1Rpm: 2100,
      fan2Rpm: 2000,
      motherboardTempC: 41,
      batteryPercent: 80,
      batteryCharging: false,
      batteryPowerDrawW: 10,
      diskTempC: 35,
    );

    final updates = <LiveSensorSnapshot>[];
    final snapshot = await repository.loadSnapshot(
      baseline: baseline,
      scope: LiveSensorScope.cpuPower,
      onReading: updates.add,
    );

    expect(snapshot.cpuClockGhz, 3.1);
    expect(snapshot.cpuPackagePowerW, 24.5);
    expect(snapshot.cpuName, 'Baseline CPU');
    expect(snapshot.fan1Rpm, 2100);
    expect(snapshot.batteryPercent, 80);
    expect(updates, isEmpty);
    verify(sysfs.readAverageCpuClockGhz).called(1);
    verify(packagePower.readPackagePowerWatts).called(1);
    verifyNever(sysfs.readCpuTempC);
    verifyNever(sysfs.readCpuUtilisationPercent);
    verifyNever(sysfs.readFan1Rpm);
    verifyNever(sysfs.readBatteryPercent);
    verifyNever(igpu.readSnapshot);
    verifyNever(nvidia.readSnapshot);
  });

  test('fans scope reads thermal and fan sensors while skipping CPU util and battery', () async {
    when(nvidia.readSnapshot)
        .thenAnswer((_) async => const GpuReading(tempC: 58));

    final snapshot = await repository.loadSnapshot(scope: LiveSensorScope.fans);

    expect(snapshot.cpuTempC, 62);
    expect(snapshot.igpu?.tempC, 48);
    expect(snapshot.dgpu?.tempC, 58);
    verify(sysfs.readCpuTempC).called(1);
    verify(sysfs.readFan1Rpm).called(1);
    verify(sysfs.readFan2Rpm).called(1);
    verify(sysfs.readFan3Rpm).called(1);
    verify(igpu.readSnapshot).called(1);
    verify(nvidia.readSnapshot).called(1);
    verifyNever(sysfs.readCpuName);
    verifyNever(sysfs.readCpuUtilisationPercent);
    verifyNever(sysfs.readAverageCpuClockGhz);
    verifyNever(packagePower.readPackagePowerWatts);
    verifyNever(sysfs.readBatteryPercent);
  });

  test('gpu scope reads only iGPU and dGPU snapshots', () async {
    when(nvidia.readSnapshot)
        .thenAnswer((_) async => const GpuReading(usagePercent: 45));

    final snapshot = await repository.loadSnapshot(scope: LiveSensorScope.gpu);

    expect(snapshot.igpu?.usagePercent, 12);
    expect(snapshot.dgpu?.usagePercent, 45);
    verify(igpu.readSnapshot).called(1);
    verify(nvidia.readSnapshot).called(1);
    verifyNever(sysfs.readCpuTempC);
    verifyNever(sysfs.readFan1Rpm);
    verifyNever(sysfs.readCpuUtilisationPercent);
    verifyNever(sysfs.readAverageCpuClockGhz);
    verifyNever(packagePower.readPackagePowerWatts);
    verifyNever(sysfs.readBatteryPercent);
  });
}
