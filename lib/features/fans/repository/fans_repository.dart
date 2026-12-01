import 'dart:convert';

import '../../../core/data/privileged_repository.dart';
import '../../../core/models/app_failure.dart';
import '../../../core/models/control_selectors.dart';
import '../../../core/services/legion_control_client.dart';
import '../../../core/services/legion_sysfs_service.dart';
import '../models/fan_curve.dart';
import '../models/fans_snapshot.dart';

class FansRepositoryException extends AppFailure {
  const FansRepositoryException(super.message, {super.kind, super.details});
}

class FansRepository extends PrivilegedRepository {
  const FansRepository({
    required this._sysfsService,
    required super.bridgeService,
  });

  @override
  Exception wrapBridgeError(AppFailure failure) => FansRepositoryException(
    failure.message,
    kind: failure.kind,
    details: failure.details,
  );

  final LegionSysfsService _sysfsService;

  static const List<String> defaultPresets = [
    'quiet-battery',
    'balanced-battery',
    'performance-battery',
    'balanced-performance-battery',
    'quiet-ac',
    'balanced-ac',
    'performance-ac',
    'balanced-performance-ac',
  ];

  Future<FansSnapshot> loadSnapshot() async {
    final profile = await _sysfsService.readPlatformProfile(forDisplay: true);
    final onPowerSupply = await _sysfsService.readOnPowerSupplyMode();

    final recommendedPreset = _computeRecommendedPreset(
      profile: profile,
      onPowerSupply: onPowerSupply,
    );

    final miniFanCurve = await _sysfsService.readMiniFanCurveMode();
    final lockFanController = await _sysfsService.readLockFanControllerMode();
    final maximumFanSpeed = await _sysfsService.readMaximumFanSpeedMode();
    final fanCurve = await _sysfsService.readFanCurve(forDisplay: true);
    final presets = fanCurve?.canEdit == true
        ? defaultPresets
        : const <String>[];

    final snapshot = FansSnapshot(
      platformProfile: profile,
      onPowerSupply: onPowerSupply,
      recommendedPreset: recommendedPreset,
      availablePresets: presets,
      miniFanCurveEnabled: miniFanCurve,
      lockFanControllerEnabled: lockFanController,
      maximumFanSpeedEnabled: maximumFanSpeed,
      fanCurve: fanCurve,
    );
    return snapshot;
  }

  Future<void> applyCurrentContextPreset() async {
    await _ensureCurveWriteAllowed();
    await runControlOperation(
      (client) => client.applyCurrentFanPreset(),
      method: 'fan_curve.apply_context_preset',
      failurePrefix: 'Failed to apply current context fan preset',
    );
  }

  Future<void> applyPreset(String presetName) async {
    await _ensureCurveWriteAllowed();
    await runControlOperation(
      (client) {
        final ControlFanPreset preset;
        try {
          preset = ControlFanPreset.parse(presetName);
        } on FormatException {
          throw const LegionControlNotSupportedException(
            'Unsupported fan preset.',
          );
        }
        return client.applyFanPreset(preset);
      },
      args: [presetName],
      method: 'fan_curve.apply_preset',
      failurePrefix: 'Failed to apply fan preset "$presetName"',
    );
  }

  Future<void> setMiniFanCurve(bool enabled) async {
    await runControlOperation(
      (client) => client.setToggle(ControlToggle.miniFanCurve, enabled),
      args: ['$enabled'],
      method: 'mini_fan_curve.set',
      failurePrefix:
          'Failed to set mini fan curve to ${enabled ? 'on' : 'off'}',
    );
  }

  Future<void> setLockFanController(bool enabled) async {
    await runControlOperation(
      (client) => client.setToggle(ControlToggle.lockFanController, enabled),
      args: ['$enabled'],
      method: 'lock_fan_controller.set',
      failurePrefix:
          'Failed to set lock fan controller to ${enabled ? 'on' : 'off'}',
    );
  }

  Future<void> setMaximumFanSpeed(bool enabled) async {
    await runControlOperation(
      (client) => client.setToggle(ControlToggle.maximumFanSpeed, enabled),
      args: ['$enabled'],
      method: 'maximum_fan_speed.set',
      failurePrefix:
          'Failed to set maximum fan speed to ${enabled ? 'on' : 'off'}',
    );
  }

  Future<void> writeFanCurveToHardware(FanCurve curve) async {
    await _ensureCurveWriteAllowed(curve);
    final bytes = utf8.encode(curve.toYaml());
    await runControlOperation(
      (client) => client.applyFanCurve(bytes),
      method: 'fan_curve.write_to_hw',
      failurePrefix: 'Failed to write fan curve to hardware',
    );
  }

  Future<void> _ensureCurveWriteAllowed([FanCurve? requested]) async {
    final current = await _sysfsService.readFanCurve();
    if (current == null ||
        !current.canEdit ||
        current.schema != FanCurveSchema.full) {
      throw const LegionControlNotSupportedException(
        'The current fan table is unavailable or read-only in this app. '
        'Refresh its readings before trying again.',
      );
    }
    if (requested != null &&
        (requested.schema != current.schema ||
            !requested.canEdit ||
            requested.speedUnit != current.speedUnit ||
            requested.points.length != current.points.length ||
            requested.fan1MaxRpm != current.fan1MaxRpm ||
            requested.fan2MaxRpm != current.fan2MaxRpm)) {
      throw const LegionControlNotSupportedException(
        'The requested fan curve is not writable for this laptop.',
      );
    }
  }

  String? _computeRecommendedPreset({
    required String? profile,
    required bool? onPowerSupply,
  }) {
    if (profile == null || onPowerSupply == null) {
      return null;
    }

    final suffix = onPowerSupply ? 'ac' : 'battery';
    final preset = '$profile-$suffix';

    if (!defaultPresets.contains(preset)) {
      return null;
    }

    return preset;
  }
}
