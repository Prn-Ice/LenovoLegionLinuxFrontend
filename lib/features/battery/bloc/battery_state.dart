import 'dart:math' as math;

import 'package:equatable/equatable.dart';

import '../../../core/models/app_failure.dart';

String formatBatteryDuration(int minutes) {
  final hours = minutes ~/ 60;
  final remainingMinutes = minutes % 60;
  if (hours == 0) return '${remainingMinutes}m';
  if (remainingMinutes == 0) return '${hours}h';
  return '${hours}h ${remainingMinutes}m';
}

class BatteryState extends Equatable {
  const BatteryState({
    required this.batteryConservationEnabled,
    required this.batteryConservationSupported,
    required this.rapidChargingEnabled,
    required this.rapidChargingSupported,
    required this.batteryPercent,
    required this.batteryCharging,
    required this.batteryPowerDrawW,
    required this.cycleCounts,
    required this.fullCapacityWh,
    required this.designCapacityWh,
    required this.currentCapacityWh,
    required this.batteryTempC,
    required this.batteryStatus,
    required this.alwaysOnUsbEnabled,
    required this.alwaysOnUsbSupported,
    required this.voltageV,
    required this.manufacturer,
    required this.modelName,
    required this.serialNumber,
    this.onPowerSupply,
    required this.isLoading,
    required this.hasLoaded,
    required this.isApplying,
    required this.errorMessage,
    required this.noticeMessage,
  });

  factory BatteryState.initial() => const BatteryState(
    batteryConservationEnabled: null,
    batteryConservationSupported: false,
    rapidChargingEnabled: null,
    rapidChargingSupported: false,
    batteryPercent: null,
    batteryCharging: null,
    batteryPowerDrawW: null,
    cycleCounts: null,
    fullCapacityWh: null,
    designCapacityWh: null,
    currentCapacityWh: null,
    batteryTempC: null,
    batteryStatus: null,
    alwaysOnUsbEnabled: null,
    alwaysOnUsbSupported: false,
    voltageV: null,
    manufacturer: null,
    modelName: null,
    serialNumber: null,
    onPowerSupply: null,
    isLoading: false,
    hasLoaded: false,
    isApplying: false,
    errorMessage: null,
    noticeMessage: null,
  );

  static const _unset = Object();

  final bool? batteryConservationEnabled;
  final bool batteryConservationSupported;
  final bool? rapidChargingEnabled;
  final bool rapidChargingSupported;
  final int? batteryPercent;
  final bool? batteryCharging;
  final double? batteryPowerDrawW;
  final int? cycleCounts;
  final double? fullCapacityWh;
  final double? designCapacityWh;
  final double? currentCapacityWh;
  final double? batteryTempC;
  final String? batteryStatus;
  final bool? alwaysOnUsbEnabled;
  final bool alwaysOnUsbSupported;
  final double? voltageV;
  final String? manufacturer;
  final String? modelName;
  final String? serialNumber;
  final bool? onPowerSupply;
  final bool isLoading;
  final bool hasLoaded;
  final bool isApplying;
  final AppFailure? errorMessage;
  final String? noticeMessage;

  String get chargeStateLabel => switch (batteryStatus?.toLowerCase()) {
    'charging' => 'Charging',
    'discharging' => 'Discharging',
    'full' => 'Full',
    'not charging' => 'Not charging',
    _ => 'Unknown',
  };

  /// Estimates the number of minutes until empty/full from the current power
  /// draw. AC-connected, idle batteries are deliberately not estimated.
  int? estimatedTimeMinutes({required bool? onPowerSupply}) {
    final power = batteryPowerDrawW;
    if (batteryCharging == null || power == null || !power.isFinite) {
      return null;
    }
    final draw = power.abs();
    if (draw < 0.5) return null;

    final energy = batteryCharging == true
        ? (fullCapacityWh ?? double.nan) - (currentCapacityWh ?? double.nan)
        : onPowerSupply == false
        ? currentCapacityWh ?? double.nan
        : double.nan;
    if (!energy.isFinite || energy <= 0) return null;

    final minutes = energy / draw * 60;
    if (!minutes.isFinite || minutes <= 0 || minutes > 48 * 60) return null;
    return math.max(1, minutes.round());
  }

  BatteryState copyWith({
    Object? batteryConservationEnabled = _unset,
    bool? batteryConservationSupported,
    Object? rapidChargingEnabled = _unset,
    bool? rapidChargingSupported,
    Object? batteryPercent = _unset,
    Object? batteryCharging = _unset,
    Object? batteryPowerDrawW = _unset,
    Object? cycleCounts = _unset,
    Object? fullCapacityWh = _unset,
    Object? designCapacityWh = _unset,
    Object? currentCapacityWh = _unset,
    Object? batteryTempC = _unset,
    Object? batteryStatus = _unset,
    Object? alwaysOnUsbEnabled = _unset,
    bool? alwaysOnUsbSupported,
    Object? voltageV = _unset,
    Object? manufacturer = _unset,
    Object? modelName = _unset,
    Object? serialNumber = _unset,
    Object? onPowerSupply = _unset,
    bool? isLoading,
    bool? hasLoaded,
    bool? isApplying,
    Object? errorMessage = _unset,
    Object? noticeMessage = _unset,
  }) {
    return BatteryState(
      batteryConservationEnabled: batteryConservationEnabled == _unset
          ? this.batteryConservationEnabled
          : batteryConservationEnabled as bool?,
      batteryConservationSupported:
          batteryConservationSupported ?? this.batteryConservationSupported,
      rapidChargingEnabled: rapidChargingEnabled == _unset
          ? this.rapidChargingEnabled
          : rapidChargingEnabled as bool?,
      rapidChargingSupported:
          rapidChargingSupported ?? this.rapidChargingSupported,
      batteryPercent: batteryPercent == _unset
          ? this.batteryPercent
          : batteryPercent as int?,
      batteryCharging: batteryCharging == _unset
          ? this.batteryCharging
          : batteryCharging as bool?,
      batteryPowerDrawW: batteryPowerDrawW == _unset
          ? this.batteryPowerDrawW
          : batteryPowerDrawW as double?,
      cycleCounts: cycleCounts == _unset
          ? this.cycleCounts
          : cycleCounts as int?,
      fullCapacityWh: fullCapacityWh == _unset
          ? this.fullCapacityWh
          : fullCapacityWh as double?,
      designCapacityWh: designCapacityWh == _unset
          ? this.designCapacityWh
          : designCapacityWh as double?,
      currentCapacityWh: currentCapacityWh == _unset
          ? this.currentCapacityWh
          : currentCapacityWh as double?,
      batteryTempC: batteryTempC == _unset
          ? this.batteryTempC
          : batteryTempC as double?,
      batteryStatus: batteryStatus == _unset
          ? this.batteryStatus
          : batteryStatus as String?,
      alwaysOnUsbEnabled: alwaysOnUsbEnabled == _unset
          ? this.alwaysOnUsbEnabled
          : alwaysOnUsbEnabled as bool?,
      alwaysOnUsbSupported: alwaysOnUsbSupported ?? this.alwaysOnUsbSupported,
      voltageV: voltageV == _unset ? this.voltageV : voltageV as double?,
      manufacturer: manufacturer == _unset
          ? this.manufacturer
          : manufacturer as String?,
      modelName: modelName == _unset ? this.modelName : modelName as String?,
      serialNumber: serialNumber == _unset
          ? this.serialNumber
          : serialNumber as String?,
      onPowerSupply: onPowerSupply == _unset
          ? this.onPowerSupply
          : onPowerSupply as bool?,
      isLoading: isLoading ?? this.isLoading,
      hasLoaded: hasLoaded ?? this.hasLoaded,
      isApplying: isApplying ?? this.isApplying,
      errorMessage: errorMessage == _unset
          ? this.errorMessage
          : AppFailure.optional(errorMessage),
      noticeMessage: noticeMessage == _unset
          ? this.noticeMessage
          : noticeMessage as String?,
    );
  }

  @override
  List<Object?> get props => [
    batteryConservationEnabled,
    batteryConservationSupported,
    rapidChargingEnabled,
    rapidChargingSupported,
    batteryPercent,
    batteryCharging,
    batteryPowerDrawW,
    cycleCounts,
    fullCapacityWh,
    designCapacityWh,
    currentCapacityWh,
    batteryTempC,
    batteryStatus,
    alwaysOnUsbEnabled,
    alwaysOnUsbSupported,
    voltageV,
    manufacturer,
    modelName,
    serialNumber,
    onPowerSupply,
    isLoading,
    hasLoaded,
    isApplying,
    errorMessage,
    noticeMessage,
  ];
}
