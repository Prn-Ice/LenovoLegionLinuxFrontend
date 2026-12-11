import 'dart:io';

import '../../../core/data/privileged_repository.dart';
import '../../../core/models/app_failure.dart';
import '../../../core/models/gpu_process.dart';
import '../../../core/models/gpu_process_scan.dart';
import '../../../core/services/drm_process_service.dart';
import '../../../core/services/legion_frontend_bridge_service.dart';
import '../models/dgpu_snapshot.dart';
import '../models/graphics_mode.dart';

class DgpuRepositoryException extends AppFailure {
  const DgpuRepositoryException(
    super.message, {
    super.kind,
    super.facts,
    super.sections,
    super.details,
  });
}

class DgpuRepository extends PrivilegedRepository {
  DgpuRepository({
    required super.bridgeService,
    this.findPciAddress,
    this.readRuntimeStatus,
    this.queryComputeProcesses,
    this.queryPciName,
    Future<GpuProcessScan?> Function(String pciAddress)? readOpenDevices,
  }) : _readOpenDevices =
           readOpenDevices ?? DrmProcessService().readOpenDevices;

  /// Callbacks replace PCI and process reads in hardware-free tests.
  /// Omitted callbacks use the sysfs and process readers below.
  final Future<String?> Function()? findPciAddress;
  final Future<bool?> Function(String path)? readRuntimeStatus;
  final Future<List<GpuProcess>> Function()? queryComputeProcesses;
  final Future<String?> Function(String pciAddress)? queryPciName;
  final Future<GpuProcessScan?> Function(String pciAddress) _readOpenDevices;

  @override
  Exception wrapBridgeError(AppFailure failure) => DgpuRepositoryException(
    failure.message,
    kind: failure.kind,
    details: failure.details,
  );

  Future<GpuProcessScan?> loadProcessScan(String pciAddress) =>
      _readOpenDevices(pciAddress);

  Future<String?> loadDeviceName(String pciAddress) =>
      queryPciName?.call(pciAddress) ?? _queryPciName(pciAddress);

  Future<DgpuSnapshot> loadSnapshot() async {
    final pciAddress =
        await (findPciAddress?.call() ?? _findNvidiaGpuPciAddress());
    if (pciAddress == null) {
      return const DgpuSnapshot(isActive: null, pciAddress: null);
    }
    final runtimePath = '/sys/bus/pci/devices/$pciAddress/power/runtime_status';
    final isActive =
        await (readRuntimeStatus?.call(runtimePath) ??
            _readRuntimeStatus(runtimePath));
    return DgpuSnapshot(isActive: isActive, pciAddress: pciAddress);
  }

  Future<GraphicsModeStatus?> loadGraphicsModeStatus({
    bool required = false,
  }) async {
    try {
      final result = await bridgeService.runCommand(
        method: 'graphics_mode.status',
        args: const ['graphics-mode', 'status', '--json'],
        timeout: const Duration(seconds: 8),
        detectUnavailableResponse: false,
      );
      if (result.ok) {
        return GraphicsModeStatus.parse(result.stdout);
      }

      // Older legion_cli builds output JSON from `graphics-mode status` without
      // `--json` and list supported modes through `graphics-mode choices`.
      final legacyStatus = await bridgeService.runCommand(
        method: 'graphics_mode.status',
        args: const ['graphics-mode', 'status'],
        timeout: const Duration(seconds: 8),
        detectUnavailableResponse: false,
      );
      if (!legacyStatus.ok) {
        if (required) {
          throw DgpuRepositoryException(
            'Graphics mode and NVIDIA GPU status could not be reloaded after the '
            'mode request. Backend output: ${result.stderr}',
          );
        }
        return null;
      }
      final choicesResult = await bridgeService.runCommand(
        method: 'graphics_mode.choices',
        args: const ['graphics-mode', 'choices'],
        timeout: const Duration(seconds: 8),
        detectUnavailableResponse: false,
      );
      final availableModes = <GraphicsMode>[
        if (choicesResult.ok)
          for (final line in choicesResult.stdout.split('\n'))
            if (line.trim().isNotEmpty) GraphicsMode.parse(line.trim()),
      ];
      return GraphicsModeStatus.parseLegacyStatus(
        legacyStatus.stdout,
        availableModes,
      );
    } on DgpuRepositoryException {
      rethrow;
    } catch (error) {
      if (required) {
        final failure = AppFailure.from(error);
        throw DgpuRepositoryException(
          'Graphics mode and NVIDIA GPU status could not be reloaded after the mode '
          'request: $error',
          kind: failure.kind,
          details: failure.details,
        );
      }
      return null;
    }
  }

  Future<void> setGraphicsMode(
    GraphicsMode mode, {
    bool tryLive = false,
  }) async {
    if (tryLive && mode != GraphicsMode.hybridIgpuOnly) {
      throw const DgpuRepositoryException(
        'Only integrated graphics supports a live disconnect.',
      );
    }
    if (mode == GraphicsMode.hybridAuto) {
      throw const DgpuRepositoryException(
        'Automatic graphics switching is not supported. Choose Hybrid instead.',
      );
    }

    try {
      await bridgeService.runControlOperation(
        operation: (client) => tryLive
            ? client.switchIntegratedLive()
            : client.setGraphicsMode(mode),
        method: tryLive
            ? 'graphics_mode.switch_integrated_live'
            : 'graphics_mode.set',
        args: tryLive ? const [] : [mode.wireValue],
        timeout: Duration(seconds: tryLive ? 115 : 45),
      );
    } on LegionBridgeException catch (error) {
      final diagnostics = error.rawOutput.isNotEmpty
          ? error.rawOutput
          : error.details;
      switch (error.code) {
        case LegionBridgeErrorCode.graphicsBlocked:
          throw DgpuRepositoryException(
            tryLive
                ? 'The NVIDIA GPU is still in use, so Legion could not disconnect it.'
                : '${mode.label} was not applied because apps or displays are still using NVIDIA graphics.',
            kind: AppFailureKind.graphicsBlocked,
            sections: [
              AppFailureSection(
                heading: 'What you can do',
                steps: tryLive
                    ? const [
                        AppFailureStep(
                          lead: 'Try again now',
                          text: 'Close apps using NVIDIA graphics or HDMI audio, disconnect displays plugged into NVIDIA, then choose Try again now.',
                        ),
                        AppFailureStep(
                          lead: 'Switch at restart or sign out',
                          text: 'If your desktop session still holds NVIDIA open, switch at restart or sign out and switch from a text console.',
                        ),
                      ]
                    : const [
                        AppFailureStep(
                          lead: 'Close NVIDIA apps and displays',
                          text: 'Close applications using NVIDIA graphics and disconnect external displays, then try again.',
                        ),
                        AppFailureStep(
                          lead: 'Use a text console',
                          text: 'If your desktop session is using NVIDIA graphics, sign out and switch modes from a text console.',
                        ),
                      ],
              ),
            ],
            details: diagnostics,
          );
        case LegionBridgeErrorCode.graphicsPending:
          throw DgpuRepositoryException(
            tryLive
                ? 'The live switch did not finish.'
                : 'The setting for ${mode.label} was saved, but the switch did not finish.',
            kind: AppFailureKind.graphicsPending,
            sections: [
              AppFailureSection(
                heading: 'What you can do',
                steps: tryLive
                    ? const [
                        AppFailureStep(
                          lead: 'Check current status',
                          text: 'Use Refresh to check the graphics mode and NVIDIA GPU status.',
                        ),
                        AppFailureStep(
                          lead: 'Restart if needed',
                          text: 'If the GPU state still does not match, save your work and restart the laptop.',
                        ),
                      ]
                    : const [
                        AppFailureStep(
                          lead: 'Restart the laptop',
                          text: 'Save your work and restart the laptop before trying another mode.',
                        ),
                        AppFailureStep(
                          lead: 'BIOS recovery',
                          text: 'If the problem continues, restore Hybrid/Switchable graphics in BIOS.',
                        ),
                      ],
              ),
            ],
            details: diagnostics,
          );
        case LegionBridgeErrorCode.startupDenied:
          throw DgpuRepositoryException(
            'Administrator approval was cancelled or denied, so ${mode.label} was not applied.',
            kind: AppFailureKind.permissionDenied,
            sections: const [
              AppFailureSection(
                heading: 'What you can do',
                steps: [
                  AppFailureStep(
                    text: 'Try switching again and approve the administrator prompt.',
                  ),
                ],
              ),
            ],
            details: diagnostics,
          );
        case LegionBridgeErrorCode.permissionDenied:
          throw DgpuRepositoryException(
            'Permission was denied, so ${mode.label} was not applied.',
            kind: AppFailureKind.permissionDenied,
            sections: const [
              AppFailureSection(
                heading: 'What you can do',
                steps: [
                  AppFailureStep(
                    text: 'Check that a Polkit authentication agent is running, then reopen Legion before trying again.',
                  ),
                ],
              ),
            ],
            details: diagnostics,
          );
        case LegionBridgeErrorCode.sessionExpired:
          throw DgpuRepositoryException(
            'Administrator access expired after inactivity before the switch ran.',
            kind: AppFailureKind.unavailable,
            sections: [
              AppFailureSection(
                heading: 'What you can do',
                steps: [
                  AppFailureStep(
                    text:
                        'Try switching to ${mode.label} again to request approval.',
                  ),
                ],
              ),
            ],
            details: diagnostics,
          );
        case LegionBridgeErrorCode.timeout:
          throw DgpuRepositoryException(
            'Switching to ${mode.label} timed out.',
            kind: AppFailureKind.timeout,
            sections: const [
              AppFailureSection(
                heading: 'What you can do',
                steps: [
                  AppFailureStep(
                    lead: 'Check current mode',
                    text: 'Use Refresh to check the current graphics mode.',
                  ),
                  AppFailureStep(
                    lead: 'Reopen Legion',
                    text: 'Close and reopen the app before trying again.',
                  ),
                ],
              ),
            ],
            details: diagnostics,
          );
        case LegionBridgeErrorCode.busy:
          throw DgpuRepositoryException(
            'Another hardware change is running.',
            kind: AppFailureKind.busy,
            sections: [
              AppFailureSection(
                heading: 'What you can do',
                steps: [
                  AppFailureStep(
                    text:
                        'Wait for it to finish, then try switching to ${mode.label} again.',
                  ),
                ],
              ),
            ],
            details: diagnostics,
          );
        case LegionBridgeErrorCode.helperSetup:
        case LegionBridgeErrorCode.unavailable:
        case LegionBridgeErrorCode.commandFailed:
          final kind = AppFailure.from(error).kind;
          throw DgpuRepositoryException(
            'Could not switch to ${mode.label}.',
            kind: kind,
            sections: kind == AppFailureKind.helperSetup
                ? const []
                : const [
                    AppFailureSection(
                      heading: 'What you can do',
                      steps: [
                        AppFailureStep(
                          text: 'Use Refresh to check the current mode before trying again.',
                        ),
                      ],
                    ),
                  ],
            details: diagnostics,
          );
      }
    }
  }

  Future<void> setGraphicsBootSupport(bool enabled) async {
    try {
      await bridgeService.runControlOperation(
        operation: (client) => client.setGraphicsBootSupport(enabled),
        method: 'graphics_mode.boot_support',
        args: [enabled ? 'enable' : 'disable'],
      );
    } on LegionBridgeException catch (error) {
      throw DgpuRepositoryException(
        enabled
            ? 'Could not set up iGPU-only at startup. Refresh to check the current setup.'
            : 'Could not remove iGPU-only startup support. Refresh to check the current setup.',
        kind: AppFailure.from(error).kind,
        details: error.details,
      );
    }
  }

  Future<void> setAlwaysStartIntegrated(bool enabled) async {
    try {
      await bridgeService.runControlOperation(
        operation: (client) => client.setAlwaysStartIntegrated(enabled),
        method: 'graphics_mode.boot_default',
        args: [enabled ? 'hybrid-igpu-only' : 'keep'],
      );
    } on LegionBridgeException catch (error) {
      throw DgpuRepositoryException(
        enabled
            ? 'Could not enable starting in integrated graphics only. Refresh to check the current setup.'
            : 'Could not turn off starting in integrated graphics only. Refresh to check the current setup.',
        kind: AppFailure.from(error).kind,
        details: error.details,
      );
    }
  }

  Future<void> killGpuProcesses(List<int> expectedPids) async {
    final currentPids =
        (await (queryComputeProcesses?.call() ?? _queryComputeProcesses()))
            .map((process) => process.pid)
            .toList()
          ..sort();
    final baseline = [...expectedPids]..sort();
    if (baseline.isEmpty || !_sameValues(currentPids, baseline)) {
      throw const DgpuRepositoryException(
        'The GPU process list changed. Refresh and confirm the current targets before trying again.',
      );
    }
    throw const DgpuRepositoryException(
      'Killing GPU processes is not supported by the control service.',
      kind: AppFailureKind.unavailable,
    );
  }

  Future<void> restartPciDevice(String expectedPciAddress) async {
    final currentAddress =
        await (findPciAddress?.call() ?? _findNvidiaGpuPciAddress());
    if (currentAddress != expectedPciAddress) {
      throw const DgpuRepositoryException(
        'The GPU PCI target changed. Refresh before trying again.',
      );
    }
    if ((await (queryComputeProcesses?.call() ?? _queryComputeProcesses()))
        .isNotEmpty) {
      throw const DgpuRepositoryException(
        'GPU compute processes are still active. Stop them before restarting the PCI device.',
      );
    }
    throw const DgpuRepositoryException(
      'Restarting PCI devices is not supported by the control service.',
      kind: AppFailureKind.unavailable,
    );
  }

  Future<String?> _findNvidiaGpuPciAddress() async {
    final devicesDir = Directory('/sys/bus/pci/devices');
    if (!await devicesDir.exists()) return null;

    try {
      await for (final entity in devicesDir.list()) {
        if (entity is! Directory) continue;
        final vendorFile = File('${entity.path}/vendor');
        if (!await vendorFile.exists()) continue;
        final vendor = (await vendorFile.readAsString()).trim();
        if (vendor != '0x10de') continue;
        final classFile = File('${entity.path}/class');
        if (!await classFile.exists()) continue;
        final classHex = (await classFile.readAsString()).trim().replaceFirst(
          '0x',
          '',
        );
        final deviceClass = int.tryParse(classHex, radix: 16);
        if (deviceClass == null || (deviceClass >> 16) != 0x03) continue;
        final runtimeFile = File('${entity.path}/power/runtime_status');
        if (await runtimeFile.exists()) {
          return entity.path.split('/').last;
        }
      }
    } catch (_) {}

    return null;
  }

  Future<bool?> _readRuntimeStatus(String path) async {
    try {
      final value = (await File(path).readAsString()).trim();
      return value != 'suspended';
    } catch (_) {
      return null;
    }
  }

  /// Queries NVIDIA compute processes via nvidia-smi.
  /// Returns empty list if nvidia-smi is not installed or fails.
  Future<List<GpuProcess>> _queryComputeProcesses() async {
    try {
      final result = await Process.run('nvidia-smi', [
        '--query-compute-apps=pid,process_name,used_gpu_memory',
        '--format=csv,noheader,nounits',
      ]).timeout(const Duration(seconds: 8));
      if (result.exitCode != 0) return [];
      return GpuProcess.parseNvidiaSmiOutput('${result.stdout}');
    } on Exception catch (_) {
      return [];
    }
  }

  Future<String?> _queryPciName(String pciAddress) async {
    try {
      // udev caches the model name from its hardware database.
      final result = await Process.run('udevadm', [
        'info',
        '--query=property',
        '--path=/sys/bus/pci/devices/$pciAddress',
      ]).timeout(const Duration(seconds: 4));
      if (result.exitCode != 0) return null;
      const property = 'ID_MODEL_FROM_DATABASE=';
      for (final line in '${result.stdout}'.split('\n')) {
        if (!line.startsWith(property)) continue;
        final name = line.substring(property.length).trim();
        if (name.isNotEmpty) return name;
      }
    } on Exception catch (_) {}
    return null;
  }

  bool _sameValues(List<int> left, List<int> right) {
    if (left.length != right.length) return false;
    for (var index = 0; index < left.length; index++) {
      if (left[index] != right[index]) return false;
    }
    return true;
  }
}
