import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:legion_frontend/core/models/hardware_check.dart';
import 'package:legion_frontend/core/models/sysfs_probe.dart';
import 'package:legion_frontend/core/services/legion_sysfs_service.dart';
import 'package:legion_frontend/features/fans/models/fan_curve.dart';

Future<LegionSysfsService> _replayFixture(
  String fixturePath, {
  Map<String, String> overrides = const {},
}) async {
  final root = await Directory.systemTemp.createTemp('legion-recorded-model-');
  addTearDown(() => root.delete(recursive: true));
  final files = jsonDecode(
    await File(fixturePath).readAsString(),
  ) as Map<String, dynamic>;
  for (final entry in {...files, ...overrides}.entries) {
    final file = File('${root.path}/${entry.key}');
    await file.parent.create(recursive: true);
    await file.writeAsString('${entry.value}\n');
  }
  return LegionSysfsService(
    sysRoot: '${root.path}/sys',
    procRoot: '${root.path}/proc',
  );
}

void main() {
  test('82Y4 levels follow the driver write status', () async {
    const fixture = 'test/fixtures/sysfs/82y4-m1cn48ww-kernel734-readonly.json';
    const statusPath =
        'sys/module/legion_laptop/drivers/platform:legion/'
        'legion/fancurve_write_status';
    for (final entry in const {
      'supported': FanCurveWriteStatus.supported,
      'requires-ac': FanCurveWriteStatus.requiresAc,
      'requires-custom': FanCurveWriteStatus.requiresCustom,
      'read-only': FanCurveWriteStatus.readOnly,
      'unexpected': FanCurveWriteStatus.unsupported,
    }.entries) {
      final sysfs = await _replayFixture(
        fixture,
        overrides: {statusPath: entry.key},
      );
      final curve = (await sysfs.readFanCurve())!;
      expect(curve.writeStatus, entry.value);
      expect(curve.canEdit, entry.value == FanCurveWriteStatus.supported);
      expect(curve.canApplyPreset, isFalse);
    }
  });

  test('82Y4 levels resolve upstream write eligibility without fancurve_write_status', () async {
    const fixture = 'test/fixtures/sysfs/82y4-m1cn48ww-kernel734-readonly.json';
    const fan1MaxPath =
        'sys/module/legion_laptop/drivers/platform:legion/'
        'legion/hwmon/hwmon2/fan1_max';
    const acOnlinePath = 'sys/class/power_supply/ACAD/online';
    const profilePath = 'sys/firmware/acpi/platform_profile';
    const biosPath = 'sys/class/dmi/id/bios_version';
    const productPath = 'sys/class/dmi/id/product_name';

    final onBattery = await _replayFixture(
      fixture,
      overrides: const {fan1MaxPath: '4700'},
    );
    final batteryCurve = (await onBattery.readFanCurve())!;
    expect(batteryCurve.writeStatus, FanCurveWriteStatus.requiresAc);
    expect(batteryCurve.canEdit, isFalse);

    final onAcBalanced = await _replayFixture(
      fixture,
      overrides: const {
        fan1MaxPath: '4700',
        acOnlinePath: '1',
        profilePath: 'balanced',
      },
    );
    final balancedCurve = (await onAcBalanced.readFanCurve())!;
    expect(balancedCurve.writeStatus, FanCurveWriteStatus.requiresCustom);
    expect(balancedCurve.canEdit, isFalse);

    final onAcCustom = await _replayFixture(
      fixture,
      overrides: const {
        fan1MaxPath: '4700',
        acOnlinePath: '1',
        profilePath: 'custom',
      },
    );
    final customCurve = (await onAcCustom.readFanCurve())!;
    expect(customCurve.writeStatus, FanCurveWriteStatus.supported);
    expect(customCurve.canEdit, isTrue);
    expect(customCurve.canApplyPreset, isFalse);

    final unvalidatedBios = await _replayFixture(
      fixture,
      overrides: const {
        fan1MaxPath: '4700',
        acOnlinePath: '1',
        profilePath: 'custom',
        biosPath: 'M1CN44WW',
      },
    );
    expect(
      (await unvalidatedBios.readFanCurve())!.writeStatus,
      FanCurveWriteStatus.unvalidated,
    );

    final unqualifiedModel = await _replayFixture(
      fixture,
      overrides: const {
        fan1MaxPath: '4700',
        acOnlinePath: '1',
        profilePath: 'custom',
        productPath: '83DH',
        biosPath: 'NRCN20WW',
      },
    );
    expect(
      (await unqualifiedModel.readFanCurve())!.writeStatus,
      FanCurveWriteStatus.unsupported,
    );
  });

  test('replays the recorded 82Y4 power, fan and adapter paths', () async {
    final sysfs = await _replayFixture(
      'test/fixtures/sysfs/82y4-m1cn48ww-readonly.json',
    );

    expect(await sysfs.readFan1Rpm(), 1800);
    expect(await sysfs.readFan2Rpm(), 1500);
    expect(await sysfs.readOnPowerSupplyMode(), isFalse);
    expect(await sysfs.readBatteryConservationMode(), isFalse);
    expect(await sysfs.readLegionIntFile('cpu_longterm_powerlimit'), 54);

    final results = await sysfs.readHardwareProbes();
    expect(
      results.checks[HardwareCheck.fan1Provider]?.selectedRead?.value,
      'legion_hwmon',
    );
    expect(
      results.checks[HardwareCheck.fan1Rpm]?.selectedRead?.path,
      '/sys/module/legion_laptop/drivers/platform:legion/legion/hwmon/hwmon2/fan1_input',
    );
    expect(
      results.checks[HardwareCheck.acOnline]?.selectedRead?.path,
      '/sys/class/power_supply/ACAD/online',
    );
  });

  test(
    'replays the recorded Kernel 7.3.4 82Y4 level fan curve and probes',
    () async {
      final sysfs = await _replayFixture(
        'test/fixtures/sysfs/82y4-m1cn48ww-kernel734-readonly.json',
      );

      final curve = await sysfs.readFanCurve();
      expect(curve, isNotNull);
      expect(curve!.schema, FanCurveSchema.speedOnly);
      expect(curve.speedUnit, FanSpeedUnit.level);
      expect(curve.writeStatus, FanCurveWriteStatus.unsupported);
      expect(curve.canEdit, isFalse);
      expect(curve.activePointCount, 10);
      expect(curve.fan1LevelRpmTable, const [
        0,
        1800,
        1900,
        2100,
        2400,
        2800,
        2900,
        3600,
        4100,
        4700,
      ]);
      expect(curve.fan2LevelRpmTable, const [
        0,
        1800,
        1900,
        2100,
        2400,
        2800,
        2900,
        3600,
        4100,
        4700,
      ]);
      expect(curve.points.map((point) => point.fan1Level).toList(), const [
        1,
        2,
        3,
        4,
        5,
        6,
        7,
        8,
        8,
        8,
      ]);
      expect(curve.points.map((point) => point.fan1Pwm).toList(), const [
        25,
        51,
        76,
        102,
        127,
        153,
        178,
        204,
        204,
        204,
      ]);
      expect(curve.points.map((point) => point.fan1Rpm).toList(), const [
        0,
        1800,
        1900,
        2100,
        2400,
        2800,
        2900,
        3600,
        3600,
        3600,
      ]);
      expect(curve.points.map((point) => point.fan2Rpm).toList(), const [
        0,
        1800,
        1900,
        2100,
        2400,
        2800,
        2900,
        3600,
        3600,
        3600,
      ]);

      expect(await sysfs.readMiniFanCurveMode(), isNull);
      expect(await sysfs.readLockFanControllerMode(), isNull);
      expect(await sysfs.readMaximumFanSpeedMode(), isFalse);
      expect(await sysfs.readFan1Rpm(), 0);
      expect(await sysfs.readFan2Rpm(), 0);
      expect(await sysfs.readFan3Rpm(), isNull);
      expect(await sysfs.readFan1MaxRpm(), 10000);
      expect(await sysfs.readFan2MaxRpm(), 4700);
      expect(await sysfs.readRapidChargingMode(), isFalse);
      expect(await sysfs.readLegionIntFile('gpu_ppab_powerlimit'), 20);

      final results = await sysfs.readHardwareProbes();
      expect(
        results.checks[HardwareCheck.kernelVersion]?.selectedRead?.value,
        '7.3.4',
      );
      expect(
        results.checks[HardwareCheck.fan1Provider]?.selectedRead?.value,
        'legion_hwmon',
      );
      expect(
        results.checks[HardwareCheck.miniFanCurve]?.outcome,
        SysfsReadOutcome.missing,
      );
      expect(
        results.checks[HardwareCheck.lockFanController]?.outcome,
        SysfsReadOutcome.missing,
      );
      expect(
        results.checks[HardwareCheck.fanFullspeed]?.selectedRead?.value,
        '0',
      );
      expect(
        results.checks[HardwareCheck.rapidCharge]?.selectedRead?.value,
        '0',
      );
      expect(results.checks[HardwareCheck.gpuPpab]?.selectedRead?.value, '20');
    },
  );
}
