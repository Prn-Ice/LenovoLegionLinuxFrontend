import 'package:equatable/equatable.dart';

import '../../../core/models/control_selectors.dart';

class PowerLimitSpec extends Equatable {
  const PowerLimitSpec({
    required this.id,
    required this.label,
    this.feature,
    required this.sysfsAttribute,
    this.firmwareAttribute,
    this.unit = 'W',
    required this.min,
    required this.max,
    this.step = 1,
    this.hasFirmwareBounds = false,
  });

  final String id;
  final String label;
  final ControlFeature? feature;
  final String sysfsAttribute;
  final String? firmwareAttribute;
  final String unit;
  final int min;
  final int max;
  final int step;
  final bool hasFirmwareBounds;

  /// The lower bound accepted for requests by the app.
  ///
  /// This is separate from the values the hardware reports. A device can
  /// truthfully report zero or a value above this app input bound.
  int get effectiveMin {
    if (min > 0) return min;
    if (step > 1 && step <= max) return step;
    return 1;
  }

  bool get isWritable => feature != null;

  bool isValidValue(int value) {
    if (value < effectiveMin || value > max) return false;
    if (step <= 1) return true;
    return (value - effectiveMin) % step == 0;
  }

  /// Applies dynamic firmware bounds from `lenovo-wmi-other` attributes.
  ///
  /// Writable limits stay intersected with this spec's safe request bounds so
  /// requests never exceed the control helper's allow-list. Non-positive
  /// `scalar_increment` values (seen on real kernels such as `gpu_nv_ctgp`)
  /// normalize to a step of 1.
  PowerLimitSpec withFirmwareBounds({
    int? minValue,
    int? maxValue,
    int? scalarIncrement,
  }) {
    if (minValue == null ||
        maxValue == null ||
        minValue < 0 ||
        maxValue < minValue) {
      return this;
    }
    final normalizedStep = (scalarIncrement != null && scalarIncrement > 0)
        ? scalarIncrement
        : 1;
    final lowerFloor = isWritable ? effectiveMin : 0;
    final upperCeiling = isWritable ? max : maxValue;
    final baseMin = minValue < lowerFloor
        ? _alignUp(lowerFloor, origin: minValue, step: normalizedStep)
        : minValue;
    final cappedMax = maxValue > upperCeiling ? upperCeiling : maxValue;
    if (cappedMax < baseMin) return this;
    final alignedMax = _alignDown(
      cappedMax,
      origin: baseMin,
      step: normalizedStep,
    );
    if (alignedMax < baseMin) return this;
    return PowerLimitSpec(
      id: id,
      label: label,
      feature: feature,
      sysfsAttribute: sysfsAttribute,
      firmwareAttribute: firmwareAttribute,
      unit: unit,
      min: baseMin,
      max: alignedMax,
      step: normalizedStep,
      hasFirmwareBounds: true,
    );
  }

  static int _alignUp(int value, {required int origin, required int step}) {
    if (step <= 1) return value;
    final remainder = (value - origin) % step;
    return remainder == 0 ? value : value + (step - remainder);
  }

  static int _alignDown(int value, {required int origin, required int step}) {
    if (step <= 1) return value;
    final remainder = (value - origin) % step;
    return remainder == 0 ? value : value - remainder;
  }

  @override
  List<Object?> get props => [
    id,
    label,
    feature,
    sysfsAttribute,
    firmwareAttribute,
    unit,
    min,
    max,
    step,
    hasFirmwareBounds,
  ];
}

class PowerLimitReading extends Equatable {
  const PowerLimitReading({
    required this.spec,
    required this.value,
    this.reference,
  });

  final PowerLimitSpec spec;
  final int value;
  final int? reference;

  @override
  List<Object?> get props => [spec, value, reference];
}
