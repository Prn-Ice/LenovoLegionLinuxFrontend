import 'package:equatable/equatable.dart';

import '../../power/models/power_mode.dart';

enum FanSpeedUnit { rpm, percent, level, unknown }

enum FanChannel {
  cpu('CPU fan'),
  gpu('GPU fan');

  const FanChannel(this.label);

  final String label;
}

enum FanCurveSchema { full, speedOnly }

enum FanCurveWriteStatus {
  supported,
  requiresAc,
  requiresCustom,
  readOnly,
  unvalidated,
  unsupported,
  unreadable,
}

class FanCurvePoint extends Equatable {
  const FanCurvePoint({
    this.fan1Rpm,
    this.fan2Rpm,
    this.fan1Level,
    this.fan2Level,
    this.fan1Pwm,
    this.cpuLowerTemp,
    this.cpuUpperTemp,
    this.gpuLowerTemp,
    this.gpuUpperTemp,
    this.icLowerTemp,
    this.icUpperTemp,
    this.accel,
    this.decel,
  });

  final int? fan1Rpm;
  final int? fan2Rpm;
  final int? fan1Level;
  final int? fan2Level;
  final int? fan1Pwm;
  final int? cpuLowerTemp;
  final int? cpuUpperTemp;
  final int? gpuLowerTemp;
  final int? gpuUpperTemp;
  final int? icLowerTemp;
  final int? icUpperTemp;
  final int? accel;
  final int? decel;

  FanCurvePoint copyWith({
    Object? fan1Rpm = _unset,
    Object? fan2Rpm = _unset,
    Object? fan1Level = _unset,
    Object? fan2Level = _unset,
    Object? fan1Pwm = _unset,
    Object? cpuLowerTemp = _unset,
    Object? cpuUpperTemp = _unset,
    Object? gpuLowerTemp = _unset,
    Object? gpuUpperTemp = _unset,
    Object? icLowerTemp = _unset,
    Object? icUpperTemp = _unset,
    Object? accel = _unset,
    Object? decel = _unset,
  }) {
    return FanCurvePoint(
      fan1Rpm: fan1Rpm == _unset ? this.fan1Rpm : fan1Rpm as int?,
      fan2Rpm: fan2Rpm == _unset ? this.fan2Rpm : fan2Rpm as int?,
      fan1Level: fan1Level == _unset ? this.fan1Level : fan1Level as int?,
      fan2Level: fan2Level == _unset ? this.fan2Level : fan2Level as int?,
      fan1Pwm: fan1Pwm == _unset ? this.fan1Pwm : fan1Pwm as int?,
      cpuLowerTemp: cpuLowerTemp == _unset
          ? this.cpuLowerTemp
          : cpuLowerTemp as int?,
      cpuUpperTemp: cpuUpperTemp == _unset
          ? this.cpuUpperTemp
          : cpuUpperTemp as int?,
      gpuLowerTemp: gpuLowerTemp == _unset
          ? this.gpuLowerTemp
          : gpuLowerTemp as int?,
      gpuUpperTemp: gpuUpperTemp == _unset
          ? this.gpuUpperTemp
          : gpuUpperTemp as int?,
      icLowerTemp: icLowerTemp == _unset
          ? this.icLowerTemp
          : icLowerTemp as int?,
      icUpperTemp: icUpperTemp == _unset
          ? this.icUpperTemp
          : icUpperTemp as int?,
      accel: accel == _unset ? this.accel : accel as int?,
      decel: decel == _unset ? this.decel : decel as int?,
    );
  }

  static const _unset = Object();

  @override
  List<Object?> get props => [
    fan1Rpm,
    fan2Rpm,
    fan1Level,
    fan2Level,
    fan1Pwm,
    cpuLowerTemp,
    cpuUpperTemp,
    gpuLowerTemp,
    gpuUpperTemp,
    icLowerTemp,
    icUpperTemp,
    accel,
    decel,
  ];
}

class FanCurve extends Equatable {
  /// Maximum temperature supported by the `legion_laptop` EC fan curve interface.
  static const int maxTemperatureC = 127;

  const FanCurve({
    required this.name,
    required this.points,
    this.enableMiniFanCurve = true,
    this.fan1MaxRpm,
    this.fan2MaxRpm,
    this.speedUnit = FanSpeedUnit.rpm,
    this.schema = FanCurveSchema.full,
    this.writeStatus = FanCurveWriteStatus.supported,
    this.activePointCount,
    this.fan1LevelRpmTable,
    this.fan2LevelRpmTable,
  });

  final String name;
  final List<FanCurvePoint> points;
  final bool enableMiniFanCurve;
  final int? fan1MaxRpm;
  final int? fan2MaxRpm;
  final FanSpeedUnit speedUnit;
  final FanCurveSchema schema;
  final FanCurveWriteStatus writeStatus;
  final int? activePointCount;
  final List<int>? fan1LevelRpmTable;
  final List<int>? fan2LevelRpmTable;

  bool get canApplyPreset => schema == FanCurveSchema.full && canEdit;

  bool get canEdit =>
      writeStatus == FanCurveWriteStatus.supported &&
      (schema == FanCurveSchema.full || _hasWritableLevels);

  /// Returns whether this speed-only table is a saved Custom-mode table that
  /// is not currently driving the fans.
  ///
  /// The `legion_laptop` WMI driver exposes only the Custom-mode level table
  /// through `pwm1_auto_point*_pwm`, even after switching to another power mode.
  /// When the driver reports [FanCurveWriteStatus.requiresCustom], or reports
  /// [FanCurveWriteStatus.requiresAc] while a known non-Custom
  /// [platformProfile] is active, the saved table is inactive.
  bool isInactiveCustomTable({String? platformProfile}) {
    if (schema != FanCurveSchema.speedOnly) return false;
    if (writeStatus == FanCurveWriteStatus.requiresCustom) return true;
    if (writeStatus == FanCurveWriteStatus.requiresAc &&
        platformProfile != null) {
      final mode = PowerMode.fromRaw(platformProfile);
      return mode.value.isNotEmpty && !mode.isCustom;
    }
    return false;
  }

  // The driver's per-point minimums leave higher speeds available at high temperatures.
  static const _minimumLevels = [1, 1, 1, 1, 1, 1, 1, 1, 3, 5];

  bool get _hasWritableLevels {
    final ladder = fan1LevelRpmTable;
    if (speedUnit != FanSpeedUnit.level ||
        ladder == null ||
        ladder.length != _minimumLevels.length ||
        ladder.first < 0 ||
        points.isEmpty ||
        points.length > _minimumLevels.length) {
      return false;
    }
    for (var index = 1; index < ladder.length; index++) {
      if (ladder[index] <= ladder[index - 1]) return false;
    }
    for (var index = 0; index < points.length; index++) {
      final level = points[index].fan1Level;
      if (level == null || !levelChoices(index).contains(level)) return false;
    }
    return true;
  }

  List<int> levelChoices(int index) {
    final previous = index == 0 ? 1 : points[index - 1].fan1Level ?? 1;
    final next = index == points.length - 1
        ? _minimumLevels.length
        : points[index + 1].fan1Level ?? _minimumLevels.length;
    return [
      for (
        var level = _minimumLevels[index];
        level <= _minimumLevels.length;
        level++
      )
        if (level >= previous && level <= next) level,
    ];
  }

  int? rpmAtLevel(int level, FanChannel channel) {
    final ladder = channel == FanChannel.cpu
        ? fan1LevelRpmTable
        : fan2LevelRpmTable;
    return ladder != null && level > 0 && level <= ladder.length
        ? ladder[level - 1]
        : null;
  }

  FanCurvePoint pointAtLevel(int index, int level) => points[index].copyWith(
    fan1Level: level,
    fan1Pwm: level * 255 ~/ _minimumLevels.length,
    fan1Rpm: rpmAtLevel(level, FanChannel.cpu),
    fan2Rpm: rpmAtLevel(level, FanChannel.gpu),
  );

  bool hasSameWriteCapabilities(FanCurve other) =>
      schema == other.schema &&
      speedUnit == other.speedUnit &&
      writeStatus == other.writeStatus &&
      points.length == other.points.length &&
      fan1MaxRpm == other.fan1MaxRpm &&
      fan2MaxRpm == other.fan2MaxRpm &&
      _sameLadder(fan1LevelRpmTable, other.fan1LevelRpmTable) &&
      _sameLadder(fan2LevelRpmTable, other.fan2LevelRpmTable);

  static bool _sameLadder(List<int>? first, List<int>? second) {
    if (identical(first, second)) return true;
    if (first == null || second == null || first.length != second.length) {
      return false;
    }
    for (var index = 0; index < first.length; index++) {
      if (first[index] != second[index]) return false;
    }
    return true;
  }

  /// Compares the fields the sysfs backend can preserve. Full-curve fan speeds
  /// are compared using the backend's quantization (100-RPM steps for
  /// [FanSpeedUnit.rpm], integer percent for [FanSpeedUnit.percent]).
  bool matchesReadback(FanCurve other) {
    if (schema != other.schema ||
        speedUnit != other.speedUnit ||
        points.isEmpty ||
        points.length != other.points.length ||
        fan1MaxRpm != other.fan1MaxRpm ||
        fan2MaxRpm != other.fan2MaxRpm) {
      return false;
    }
    for (var i = 0; i < points.length; i++) {
      final expected = points[i];
      final actual = other.points[i];
      if (schema == FanCurveSchema.speedOnly) {
        final requested = speedUnit == FanSpeedUnit.level
            ? expected.fan1Level
            : expected.fan1Pwm;
        final reported = speedUnit == FanSpeedUnit.level
            ? actual.fan1Level
            : actual.fan1Pwm;
        if (requested == null || requested != reported) return false;
        continue;
      }
      if (expected.fan1Rpm == null ||
          expected.fan2Rpm == null ||
          actual.fan1Rpm == null ||
          actual.fan2Rpm == null ||
          fan1MaxRpm == null ||
          fan1MaxRpm! <= 0 ||
          fan2MaxRpm == null ||
          fan2MaxRpm! <= 0) {
        return false;
      }
      if (expected.cpuLowerTemp != actual.cpuLowerTemp ||
          expected.cpuUpperTemp != actual.cpuUpperTemp ||
          expected.gpuLowerTemp != actual.gpuLowerTemp ||
          expected.gpuUpperTemp != actual.gpuUpperTemp ||
          expected.icLowerTemp != actual.icLowerTemp ||
          expected.icUpperTemp != actual.icUpperTemp ||
          expected.accel != actual.accel ||
          expected.decel != actual.decel ||
          _quantizedSpeed(expected.fan1Rpm, fan1MaxRpm, speedUnit) !=
              _quantizedSpeed(actual.fan1Rpm, other.fan1MaxRpm, other.speedUnit) ||
          _quantizedSpeed(expected.fan2Rpm, fan2MaxRpm, speedUnit) !=
              _quantizedSpeed(actual.fan2Rpm, other.fan2MaxRpm, other.speedUnit)) {
        return false;
      }
    }
    return true;
  }

  static int? _quantizedSpeed(int? rpm, int? maximum, FanSpeedUnit unit) {
    if (rpm == null || maximum == null || maximum <= 0) return null;
    final clamped = rpm.clamp(0, maximum);
    return switch (unit) {
      FanSpeedUnit.rpm => clamped ~/ 100,
      FanSpeedUnit.percent => (clamped * 100 / maximum).round(),
      _ => (clamped / maximum * 255).round().clamp(0, 255),
    };
  }

  FanCurve copyWithPoint(int index, FanCurvePoint point) {
    final updated = List<FanCurvePoint>.from(points);
    updated[index] = point;
    return FanCurve(
      name: name,
      points: List.unmodifiable(updated),
      enableMiniFanCurve: enableMiniFanCurve,
      fan1MaxRpm: fan1MaxRpm,
      fan2MaxRpm: fan2MaxRpm,
      speedUnit: speedUnit,
      schema: schema,
      writeStatus: writeStatus,
      activePointCount: activePointCount,
      fan1LevelRpmTable: fan1LevelRpmTable,
      fan2LevelRpmTable: fan2LevelRpmTable,
    );
  }

  FanCurve copyWith({
    String? name,
    List<FanCurvePoint>? points,
    bool? enableMiniFanCurve,
    int? fan1MaxRpm,
    int? fan2MaxRpm,
    FanSpeedUnit? speedUnit,
    FanCurveSchema? schema,
    FanCurveWriteStatus? writeStatus,
    int? activePointCount,
    List<int>? fan1LevelRpmTable,
    List<int>? fan2LevelRpmTable,
  }) {
    return FanCurve(
      name: name ?? this.name,
      points: points ?? this.points,
      enableMiniFanCurve: enableMiniFanCurve ?? this.enableMiniFanCurve,
      fan1MaxRpm: fan1MaxRpm ?? this.fan1MaxRpm,
      fan2MaxRpm: fan2MaxRpm ?? this.fan2MaxRpm,
      speedUnit: speedUnit ?? this.speedUnit,
      schema: schema ?? this.schema,
      writeStatus: writeStatus ?? this.writeStatus,
      activePointCount: activePointCount ?? this.activePointCount,
      fan1LevelRpmTable: fan1LevelRpmTable ?? this.fan1LevelRpmTable,
      fan2LevelRpmTable: fan2LevelRpmTable ?? this.fan2LevelRpmTable,
    );
  }

  String toYaml() {
    final speedOnly = schema == FanCurveSchema.speedOnly;
    if (speedOnly
        ? !_hasWritableLevels
        : points.isEmpty ||
              points.any(
                (p) =>
                    p.fan1Rpm == null ||
                    p.fan2Rpm == null ||
                    p.cpuLowerTemp == null ||
                    p.cpuUpperTemp == null ||
                    p.gpuLowerTemp == null ||
                    p.gpuUpperTemp == null ||
                    p.icLowerTemp == null ||
                    p.icUpperTemp == null ||
                    p.accel == null ||
                    p.decel == null,
              )) {
      throw StateError(
        'Fan curve does not contain a complete writable schema.',
      );
    }
    final buf = StringBuffer();
    buf.writeln('name: $name');
    buf.writeln('entries:');
    for (final point in points) {
      final fan1 = speedOnly
          ? rpmAtLevel(point.fan1Level!, FanChannel.cpu)!
          : point.fan1Rpm!;
      final fan2 = speedOnly
          ? rpmAtLevel(point.fan1Level!, FanChannel.gpu) ?? 0
          : point.fan2Rpm!;
      buf.writeln('- fan1_speed: $fan1.0');
      buf.writeln('  fan2_speed: $fan2.0');
      // The CLI file format requires these fields. The CLI skips absent hwmon controls.
      buf.writeln('  cpu_lower_temp: ${point.cpuLowerTemp ?? 0}');
      buf.writeln('  cpu_upper_temp: ${point.cpuUpperTemp ?? 0}');
      buf.writeln('  gpu_lower_temp: ${point.gpuLowerTemp ?? 0}');
      buf.writeln('  gpu_upper_temp: ${point.gpuUpperTemp ?? 0}');
      buf.writeln('  ic_lower_temp: ${point.icLowerTemp ?? 0}');
      buf.writeln('  ic_upper_temp: ${point.icUpperTemp ?? 0}');
      buf.writeln('  acceleration: ${point.accel ?? 0}');
      buf.writeln('  deceleration: ${point.decel ?? 0}');
    }
    buf.writeln('enable_minifancurve: ${!speedOnly && enableMiniFanCurve}');
    return buf.toString();
  }

  @override
  List<Object?> get props => [
    name,
    points,
    enableMiniFanCurve,
    fan1MaxRpm,
    fan2MaxRpm,
    speedUnit,
    schema,
    writeStatus,
    activePointCount,
    fan1LevelRpmTable,
    fan2LevelRpmTable,
  ];
}

/// Returns the curve point whose [channel] fan speed is closest to [rpm].
///
/// The step number a user sees is this index plus one. Returns null when the
/// live speed is unknown or the curve stores no speed for [channel].
int? nearestStepIndex(FanCurve curve, FanChannel channel, int? rpm) {
  if (rpm == null) return null;
  int? nearestIndex;
  var nearestDistance = 0;
  for (var index = 0; index < curve.points.length; index++) {
    final pointRpm = channel == FanChannel.cpu
        ? curve.points[index].fan1Rpm
        : curve.points[index].fan2Rpm;
    if (pointRpm == null) continue;
    final distance = (pointRpm - rpm).abs();
    if (nearestIndex == null || distance < nearestDistance) {
      nearestIndex = index;
      nearestDistance = distance;
    }
  }
  return nearestIndex;
}
