import 'package:flutter_test/flutter_test.dart';
import 'package:legion_frontend/features/fans/models/fan_curve.dart';

FanCurvePoint _makePoint({
  int fan1Rpm = 1000,
  int fan2Rpm = 1000,
  int cpuLower = 40,
  int cpuUpper = 50,
  int gpuLower = 40,
  int gpuUpper = 50,
  int icLower = 40,
  int icUpper = 50,
  int accel = 2,
  int decel = 2,
}) => FanCurvePoint(
  fan1Rpm: fan1Rpm,
  fan2Rpm: fan2Rpm,
  cpuLowerTemp: cpuLower,
  cpuUpperTemp: cpuUpper,
  gpuLowerTemp: gpuLower,
  gpuUpperTemp: gpuUpper,
  icLowerTemp: icLower,
  icUpperTemp: icUpper,
  accel: accel,
  decel: decel,
);

void main() {
  group('FanCurvePoint', () {
    test('copyWith changes only the specified field', () {
      final p = _makePoint(fan1Rpm: 1000, cpuUpper: 50);
      final p2 = p.copyWith(fan1Rpm: 2000);
      expect(p2.fan1Rpm, equals(2000));
      expect(p2.cpuUpperTemp, equals(50));
    });

    test('equality holds for identical instances', () {
      final p1 = _makePoint();
      final p2 = _makePoint();
      expect(p1, equals(p2));
    });
  });

  group('FanCurve', () {
    late List<FanCurvePoint> tenPoints;

    setUp(() {
      tenPoints = List.generate(10, (_) => _makePoint());
    });

    test('has exactly 10 points', () {
      final curve = FanCurve(name: 'test', points: tenPoints);
      expect(curve.points.length, equals(10));
    });

    test('copyWith replaces a point at index', () {
      final curve = FanCurve(name: 'test', points: tenPoints);
      final updated = _makePoint(fan1Rpm: 3000);
      final curve2 = curve.copyWithPoint(2, updated);
      expect(curve2.points[2].fan1Rpm, equals(3000));
      expect(curve2.points[0].fan1Rpm, equals(1000));
    });

    test('toYaml produces parseable output with correct fields', () {
      final curve = FanCurve(
        name: 'custom',
        points: tenPoints,
        enableMiniFanCurve: true,
      );
      final yaml = curve.toYaml();
      expect(yaml, contains('name: custom'));
      expect(yaml, contains('enable_minifancurve: true'));
      expect(yaml, contains('fan1_speed: 1000.0'));
      expect(yaml, contains('cpu_lower_temp: 40'));
      expect(yaml, contains('acceleration: 2'));
    });

    test('toYaml contains exactly 10 entries', () {
      final curve = FanCurve(name: 'custom', points: tenPoints);
      final yaml = curve.toYaml();
      final entryCount = RegExp(r'- fan1_speed').allMatches(yaml).length;
      expect(entryCount, equals(10));
    });

    test('rejects incomplete or speed-only serialization', () {
      expect(
        () => const FanCurve(
          name: 'speed-only',
          schema: FanCurveSchema.speedOnly,
          points: [FanCurvePoint(fan1Level: 1)],
        ).toYaml(),
        throwsStateError,
      );
      expect(
        () => const FanCurve(
          name: 'incomplete',
          points: [FanCurvePoint(fan1Rpm: 1000)],
        ).toYaml(),
        throwsStateError,
      );
    });

    test('normalizes full-curve RPM readback through backend units', () {
      final rpmCurve = FanCurve(
        name: 'test',
        fan1MaxRpm: 4500,
        fan2MaxRpm: 4500,
        speedUnit: FanSpeedUnit.rpm,
        points: List.generate(
          1,
          (_) => _makePoint(fan1Rpm: 2345, fan2Rpm: 2345),
        ),
      );
      expect(
        rpmCurve.matchesReadback(
          rpmCurve.copyWithPoint(
            0,
            rpmCurve.points.first.copyWith(fan1Rpm: 2300, fan2Rpm: 2300),
          ),
        ),
        isTrue,
      );
      expect(
        rpmCurve.matchesReadback(
          rpmCurve.copyWithPoint(
            0,
            rpmCurve.points.first.copyWith(fan1Rpm: 2200, fan2Rpm: 2300),
          ),
        ),
        isFalse,
      );
      expect(
        rpmCurve.matchesReadback(
          rpmCurve.copyWithPoint(
            0,
            rpmCurve.points.first.copyWith(fan1Rpm: 2400, fan2Rpm: 2300),
          ),
        ),
        isFalse,
      );

      final percentCurve = rpmCurve.copyWith(speedUnit: FanSpeedUnit.percent);
      expect(
        percentCurve.matchesReadback(
          percentCurve.copyWithPoint(
            0,
            percentCurve.points.first.copyWith(fan1Rpm: 2340, fan2Rpm: 2340),
          ),
        ),
        isTrue,
      );
      expect(
        percentCurve.matchesReadback(
          percentCurve.copyWithPoint(
            0,
            percentCurve.points.first.copyWith(fan1Rpm: 2295, fan2Rpm: 2340),
          ),
        ),
        isFalse,
      );
    });
  });

  group('nearestStepIndex', () {
    FanCurve curveWith(List<int?> fan1, List<int?> fan2) => FanCurve(
      name: 'steps',
      points: [
        for (var index = 0; index < fan1.length; index++)
          FanCurvePoint(fan1Rpm: fan1[index], fan2Rpm: fan2[index]),
      ],
    );

    test('returns the exact matching step', () {
      final curve = curveWith([1000, 2000, 3000], [1200, 2200, 3200]);

      expect(nearestStepIndex(curve, FanChannel.cpu, 2000), 1);
      expect(nearestStepIndex(curve, FanChannel.gpu, 3200), 2);
    });

    test('returns the closest step when the live speed sits between steps', () {
      final curve = curveWith([1000, 2000, 3000], [1200, 2200, 3200]);

      expect(nearestStepIndex(curve, FanChannel.cpu, 2600), 2);
      expect(nearestStepIndex(curve, FanChannel.cpu, 2400), 1);
    });

    test('returns null without a live speed', () {
      final curve = curveWith([1000, 2000], [1200, 2200]);

      expect(nearestStepIndex(curve, FanChannel.cpu, null), isNull);
    });

    test('returns null when the curve stores no speed for the channel', () {
      final curve = curveWith([null, null], [1200, 2200]);

      expect(nearestStepIndex(curve, FanChannel.cpu, 1800), isNull);
      expect(nearestStepIndex(curve, FanChannel.gpu, 1800), 1);
    });
  });

  group('isInactiveCustomTable', () {
    const speedOnlyCurve = FanCurve(
      name: 'shared-levels',
      schema: FanCurveSchema.speedOnly,
      speedUnit: FanSpeedUnit.level,
      writeStatus: FanCurveWriteStatus.requiresCustom,
      points: [FanCurvePoint(fan1Level: 2, fan1Rpm: 1800, fan2Rpm: 1500)],
    );

    test('returns true for speed-only requiresCustom regardless of profile', () {
      expect(speedOnlyCurve.isInactiveCustomTable(), isTrue);
      expect(
        speedOnlyCurve.isInactiveCustomTable(platformProfile: 'low-power'),
        isTrue,
      );
      expect(
        speedOnlyCurve.isInactiveCustomTable(platformProfile: 'balanced'),
        isTrue,
      );
      expect(
        speedOnlyCurve.isInactiveCustomTable(platformProfile: 'custom'),
        isTrue,
      );
    });

    test('returns true for speed-only requiresAc in non-Custom modes', () {
      final acCurve = speedOnlyCurve.copyWith(
        writeStatus: FanCurveWriteStatus.requiresAc,
      );

      expect(acCurve.isInactiveCustomTable(platformProfile: 'low-power'), isTrue);
      expect(acCurve.isInactiveCustomTable(platformProfile: 'custom'), isFalse);
      expect(
        acCurve.isInactiveCustomTable(platformProfile: 'balanced-performance'),
        isFalse,
      );
      expect(acCurve.isInactiveCustomTable(), isFalse);
    });

    test('returns false for other speed-only write statuses and full curves', () {
      for (final status in const [
        FanCurveWriteStatus.supported,
        FanCurveWriteStatus.unsupported,
        FanCurveWriteStatus.unvalidated,
        FanCurveWriteStatus.readOnly,
      ]) {
        expect(
          speedOnlyCurve
              .copyWith(writeStatus: status)
              .isInactiveCustomTable(platformProfile: 'low-power'),
          isFalse,
        );
      }

      const fullCurve = FanCurve(
        name: 'full',
        schema: FanCurveSchema.full,
        writeStatus: FanCurveWriteStatus.requiresCustom,
        points: [FanCurvePoint(fan1Rpm: 1800, fan2Rpm: 1700)],
      );
      expect(
        fullCurve.isInactiveCustomTable(platformProfile: 'low-power'),
        isFalse,
      );
    });
  });
}
