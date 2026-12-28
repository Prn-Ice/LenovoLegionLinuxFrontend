import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:legion_frontend/core/models/app_failure.dart';
import 'package:legion_frontend/core/models/gpu_process.dart';
import 'package:legion_frontend/core/models/gpu_process_scan.dart';
import 'package:legion_frontend/core/services/legion_control_client.dart';
import 'package:legion_frontend/core/services/legion_frontend_bridge_service.dart';
import 'package:legion_frontend/core/services/legion_sysfs_service.dart';
import 'package:legion_frontend/features/dgpu/models/graphics_mode.dart';
import 'package:legion_frontend/features/dgpu/repository/dgpu_repository.dart';
import 'package:mocktail/mocktail.dart';

class _MockBridgeService extends Mock implements LegionFrontendBridgeService {}

void main() {
  setUpAll(() {
    registerFallbackValue((LegionControlClient client) async {});
  });
  test(
    'required status reload preserves a classified failure',
    () async {
      final bridge = _MockBridgeService();
      const error = AppFailure('Status read failed', kind: AppFailureKind.timeout, details: 'raw status diagnostic');
      final repository = DgpuRepository(
        bridgeService: bridge,
        readGraphicsModeStatus: () async => throw error,
      );
      await expectLater(
        repository.loadGraphicsModeStatus(required: true),
        throwsA(
          isA<DgpuRepositoryException>()
              .having((failure) => failure.kind, 'kind', AppFailureKind.timeout)
              .having((failure) => failure.details, 'details', error.details)
              .having(
                (failure) => failure.message,
                'context',
                contains('Graphics mode and NVIDIA GPU status'),
              ),
        ),
      );
      verifyNever(
        () => bridge.runCommand(
          method: any(named: 'method'),
          args: any(named: 'args'),
          timeout: any(named: 'timeout'),
          detectUnavailableResponse: any(named: 'detectUnavailableResponse'),
        ),
      );
    },
  );
  late _MockBridgeService bridge;
  late DgpuRepository repository;

  setUpAll(() {
    registerFallbackValue(Duration.zero);
  });

  setUp(() {
    bridge = _MockBridgeService();
    repository = DgpuRepository(
      bridgeService: bridge,
      readGraphicsModeStatus: () async => _statusFixture,
    );
  });

  test('loads graphics status directly without invoking legion_cli', () async {
    final status = await repository.loadGraphicsModeStatus();

    expect(status?.selectedMode, GraphicsMode.hybridIgpuOnly);
    expect(status?.effectiveState, DgpuTopology.detached);
    verifyNever(
      () => bridge.runCommand(
        method: any(named: 'method'),
        args: any(named: 'args'),
        timeout: any(named: 'timeout'),
        detectUnavailableResponse: any(named: 'detectUnavailableResponse'),
      ),
    );
  });

  test('reads sysfs, DMI, PCI, state, and boot-support links directly', () async {
    final temp = await Directory.systemTemp.createTemp('legion-dgpu-sysfs-');
    addTearDown(() => temp.delete(recursive: true));

    void write(String rel, String content) {
      final file = File('${temp.path}/$rel');
      file.parent.createSync(recursive: true);
      file.writeAsStringSync(content);
    }

    final sysRoot = '${temp.path}/sys';
    final stateDir = '${temp.path}/state';
    final localUnits = '${temp.path}/local-units';
    final systemUnits = '${temp.path}/system-units';
    final systemdDir = '${temp.path}/run-systemd';
    final binDir = '${temp.path}/bin';
    final legionRoot =
        'sys/module/legion_laptop/drivers/platform:legion/legion';

    Directory(systemdDir).createSync(recursive: true);
    Directory(binDir).createSync(recursive: true);
    write('sys/class/dmi/id/product_name', '82Y4\n');
    write('sys/class/dmi/id/bios_version', 'M1CN48WW\n');
    write('$legionRoot/issupportgsync', '1\n');
    write('$legionRoot/gsync', '1\n');
    write('$legionRoot/issupportigpumode', '1\n');
    write('$legionRoot/igpumode', '0\n');

    final gpuDir = Directory('${temp.path}/devices/0000:01:00.0')
      ..createSync(recursive: true);
    write('devices/0000:01:00.0/vendor', '0x10de\n');
    write('devices/0000:01:00.0/class', '0x030000\n');
    Link('${gpuDir.path}/driver').createSync('${temp.path}/fake-driver');
    final pciDir = Directory('$sysRoot/bus/pci/devices')
      ..createSync(recursive: true);
    Link('${pciDir.path}/0000:01:00.0').createSync(gpuDir.path);

    // Local AppImage unit with owner marker and custom PATH containing lsof.
    write('bin/lsof', '#!/bin/sh\n');
    Process.runSync('chmod', ['755', '$binDir/lsof']);
    write(
      'local-units/legion-graphics.service',
      '# Managed by legion-control-helper graphics boot-support.\n'
          '[Service]\nEnvironment=PATH=$binDir\n',
    );
    final wantsDir = Directory('$localUnits/display-manager.service.wants')
      ..createSync(recursive: true);
    Link('${wantsDir.path}/legion-graphics.service')
        .createSync('../legion-graphics.service');
    write('state/igpu-only-request', 'boot-1\n');
    write('state/boot-default', 'hybrid-igpu-only\n');

    final service = LegionSysfsService(sysRoot: sysRoot);
    final status = await service.readGraphicsModeStatus(
      stateDir: stateDir,
      localUnitsDir: localUnits,
      systemUnitsDirs: [systemUnits],
      systemdRuntimeDir: systemdDir,
      bootPath: '/nonexistent',
    );

    expect(status?.selectedMode, GraphicsMode.hybrid);
    expect(status?.effectiveState, DgpuTopology.attached);
    expect(status?.pendingMode, GraphicsMode.hybridIgpuOnly);
    expect(status?.supportsLiveSwitch, isTrue);
    expect(status?.bootSupport?.enabled, isTrue);
    expect(status?.bootSupport?.appImageEnabled, isTrue);
    expect(status?.bootSupport?.alwaysStartIgpuOnly, isTrue);
    expect(status?.bootSupport?.setupUnavailable, isNull);
    expect(status?.availableModes, [
      GraphicsMode.hybrid,
      GraphicsMode.hybridIgpuOnly,
      GraphicsMode.hybridAuto,
      GraphicsMode.discrete,
    ]);

    // Partial topology when driver symlink is missing.
    Link('${gpuDir.path}/driver').deleteSync();
    final partial = await service.readGraphicsModeStatus(
      stateDir: stateDir,
      localUnitsDir: localUnits,
      systemUnitsDirs: [systemUnits],
      systemdRuntimeDir: systemdDir,
      bootPath: '/nonexistent',
    );
    expect(partial?.effectiveState, DgpuTopology.partial);

    // Invalid igpumode fails closed when required.
    write('$legionRoot/igpumode', '9\n');
    final sysfsRepo = DgpuRepository(
      bridgeService: bridge,
      readGraphicsModeStatus: () => service.readGraphicsModeStatus(
        stateDir: stateDir,
        localUnitsDir: localUnits,
        systemUnitsDirs: [systemUnits],
        systemdRuntimeDir: systemdDir,
        bootPath: '/nonexistent',
      ),
    );
    expect(await sysfsRepo.loadGraphicsModeStatus(), isNull);
    await expectLater(
      sysfsRepo.loadGraphicsModeStatus(required: true),
      throwsA(isA<DgpuRepositoryException>()),
    );
  });

  test('reports unsupported model, missing systemd, and missing lsof', () async {
    final temp = await Directory.systemTemp.createTemp('legion-dgpu-unavail-');
    addTearDown(() => temp.delete(recursive: true));

    void write(String rel, String content) {
      final file = File('${temp.path}/$rel');
      file.parent.createSync(recursive: true);
      file.writeAsStringSync(content);
    }

    final sysRoot = '${temp.path}/sys';
    final legionRoot =
        'sys/module/legion_laptop/drivers/platform:legion/PNP0C09:00';
    final service = LegionSysfsService(sysRoot: sysRoot);

    // Unsupported when neither gsync nor igpumode exists.
    expect(
      await service.readGraphicsModeStatus(
        stateDir: '${temp.path}/state',
        localUnitsDir: '${temp.path}/local',
        systemUnitsDirs: const [],
        systemdRuntimeDir: '${temp.path}/missing-systemd',
        bootPath: '/nonexistent',
      ),
      isNull,
    );

    // MUX-only model.
    write('$legionRoot/issupportgsync', '1\n');
    write('$legionRoot/gsync', '0\n');
    write('sys/class/dmi/id/product_name', '82XX\n');
    write('sys/class/dmi/id/bios_version', 'OTHER\n');
    final muxOnly = await service.readGraphicsModeStatus(
      stateDir: '${temp.path}/state',
      localUnitsDir: '${temp.path}/local',
      systemUnitsDirs: const [],
      systemdRuntimeDir: '${temp.path}/missing-systemd',
      bootPath: '/nonexistent',
    );
    expect(muxOnly?.selectedMode, GraphicsMode.discrete);
    expect(muxOnly?.availableModes, [
      GraphicsMode.hybrid,
      GraphicsMode.discrete,
    ]);
    expect(muxOnly?.supportsLiveSwitch, isFalse);
    expect(
      muxOnly?.bootSupport?.setupUnavailable,
      GraphicsBootSetupUnavailable.unsupportedModel,
    );

    // 82Y4 with missing systemd, then missing lsof.
    write('sys/class/dmi/id/product_name', '82Y4\n');
    write('sys/class/dmi/id/bios_version', 'M1CN48WW\n');
    write('$legionRoot/issupportigpumode', '1\n');
    write('$legionRoot/igpumode', '0\n');
    final noSystemd = await service.readGraphicsModeStatus(
      stateDir: '${temp.path}/state',
      localUnitsDir: '${temp.path}/local',
      systemUnitsDirs: const [],
      systemdRuntimeDir: '${temp.path}/missing-systemd',
      bootPath: '/nonexistent',
    );
    expect(
      noSystemd?.bootSupport?.setupUnavailable,
      GraphicsBootSetupUnavailable.missingSystemd,
    );

    Directory('${temp.path}/run-systemd').createSync();
    final noLsof = await service.readGraphicsModeStatus(
      stateDir: '${temp.path}/state',
      localUnitsDir: '${temp.path}/local',
      systemUnitsDirs: const [],
      systemdRuntimeDir: '${temp.path}/run-systemd',
      bootPath: '/nonexistent',
    );
    expect(
      noLsof?.bootSupport?.setupUnavailable,
      GraphicsBootSetupUnavailable.missingLsof,
    );
  });

  test('uses injected graphics reads instead of host hardware', () async {
    final fixtureRepository = DgpuRepository(
      bridgeService: bridge,
      readGraphicsModeStatus: () async => _statusFixture,
      findPciAddress: () async => '0000:01:00.0',
      readRuntimeStatus: (_) async => false,
      queryComputeProcesses: () async =>
          throw StateError('Refreshing the GPU page must not query CUDA.'),
      readOpenDevices: (pciAddress) async {
        expect(pciAddress, '0000:01:00.0');
        return const GpuProcessScan(
          processes: [
            GpuProcess(
              pid: 42,
              name: 'fixture-app',
              devices: ['/dev/dri/card0'],
            ),
          ],
          reporting: GpuProcessReporting.reported,
        );
      },
      queryPciName: (_) async => 'Fixture GPU',
    );

    final snapshot = await fixtureRepository.loadSnapshot();

    expect(snapshot.pciAddress, '0000:01:00.0');
    expect(snapshot.isActive, isFalse);
    expect(
      await fixtureRepository.loadDeviceName(snapshot.pciAddress!),
      'Fixture GPU',
    );
    final processScan = await fixtureRepository.loadProcessScan(
      snapshot.pciAddress!,
    );
    expect(processScan?.processes.single.pid, 42);
  });

  test('keeps graphics status unavailable when reader returns null', () async {
    final nullRepo = DgpuRepository(
      bridgeService: bridge,
      readGraphicsModeStatus: () async => null,
    );

    expect(await nullRepo.loadGraphicsModeStatus(), isNull);
  });

  test('fails a required graphics status readback closed', () async {
    final nullRepo = DgpuRepository(
      bridgeService: bridge,
      readGraphicsModeStatus: () async => null,
    );

    await expectLater(
      nullRepo.loadGraphicsModeStatus(required: true),
      throwsA(
        isA<DgpuRepositoryException>().having(
          (error) => error.message,
          'message',
          contains('Graphics mode and NVIDIA GPU status could not be reloaded'),
        ),
      ),
    );
  });

  test('keeps graphics status unavailable after format error', () async {
    final badRepo = DgpuRepository(
      bridgeService: bridge,
      readGraphicsModeStatus: () async =>
          throw const FormatException('Unknown firmware iGPU mode: 9'),
    );

    expect(await badRepo.loadGraphicsModeStatus(), isNull);
  });

  test(
    'sets only guarded graphics modes through the privileged bridge',
    () async {
      when(
        () => bridge.runControlOperation(
          operation: any(named: 'operation'),
          method: any(named: 'method'),
          args: any(named: 'args'),
          timeout: any(named: 'timeout'),
        ),
      ).thenAnswer((_) async {});

      await repository.setGraphicsMode(GraphicsMode.hybridIgpuOnly);

      verify(
        () => bridge.runControlOperation(
          operation: any(named: 'operation'),
          method: 'graphics_mode.set',
          args: ['hybrid-igpu-only'],
          timeout: const Duration(seconds: 45),
        ),
      ).called(1);
      await expectLater(
        repository.setGraphicsMode(GraphicsMode.hybridAuto),
        throwsA(
          isA<DgpuRepositoryException>().having(
            (error) => error.message,
            'message',
            contains(
              'Automatic graphics switching is not supported. Choose Hybrid instead.',
            ),
          ),
        ),
      );
    },
  );

  test(
    'distinguishes a refused change from a saved but incomplete switch',
    () async {
      for (final failure in const {
        LegionBridgeErrorCode.graphicsBlocked: (
          'was not applied',
          'Close applications using NVIDIA graphics',
        ),
        LegionBridgeErrorCode.graphicsPending: (
          'was saved',
          'restart the laptop before trying another mode',
        ),
      }.entries) {
        when(
          () => bridge.runControlOperation(
            operation: any(named: 'operation'),
            method: any(named: 'method'),
            args: any(named: 'args'),
            timeout: any(named: 'timeout'),
          ),
        ).thenThrow(
          LegionBridgeException(
            code: failure.key,
            method: 'graphics_mode.set',
            message: 'classified failure',
            stderr: 'backend detail',
          ),
        );

        await expectLater(
          repository.setGraphicsMode(GraphicsMode.hybridIgpuOnly),
          throwsA(
            isA<DgpuRepositoryException>()
                .having(
                  (error) => error.kind,
                  'kind',
                  failure.key == LegionBridgeErrorCode.graphicsBlocked
                      ? AppFailureKind.graphicsBlocked
                      : AppFailureKind.graphicsPending,
                )
                .having(
                  (error) => error.details,
                  'details keep raw backend output only',
                  'backend detail',
                )
                .having(
                  (error) => error.message,
                  'consequence',
                  contains(failure.value.$1),
                )
                .having(
                  (error) => error.displayText,
                  'recovery',
                  contains(failure.value.$2),
                )
                .having(
                  (error) => error.sections,
                  'structured recovery sections',
                  isNotEmpty,
                )
                .having(
                  (error) => error.message,
                  'raw diagnostics stay separate',
                  isNot(contains('backend detail')),
                ),
          ),
        );
        reset(bridge);
      }
    },
  );

  test('live switch blocked failure keeps clean diagnostics and explains session fallback', () async {
    when(
      () => bridge.runControlOperation(
        operation: any(named: 'operation'),
        method: any(named: 'method'),
        args: any(named: 'args'),
        timeout: any(named: 'timeout'),
      ),
    ).thenThrow(
      const LegionBridgeException(
        code: LegionBridgeErrorCode.graphicsBlocked,
        method: 'graphics_mode.switch_integrated_live',
        message: 'blocked',
        stderr: 'kwin_wayland open handle',
      ),
    );

    await expectLater(
      repository.setGraphicsMode(GraphicsMode.hybridIgpuOnly, tryLive: true),
      throwsA(
        isA<DgpuRepositoryException>()
            .having(
              (error) => error.kind,
              'kind',
              AppFailureKind.graphicsBlocked,
            )
            .having(
              (error) => error.details,
              'details keep raw output without bridge prose',
              'kwin_wayland open handle',
            )
            .having(
              (error) => error.message,
              'clear primary statement',
              contains('could not disconnect it'),
            )
            .having(
              (error) => error.displayText,
              'retry guidance',
              contains('Try again now'),
            )
            .having(
              (error) => error.displayText,
              'session fallback guidance',
              allOf(contains('restart'), contains('text console')),
            ),
      ),
    );
  });

  for (final failure in const {
    LegionBridgeErrorCode.startupDenied: (
      AppFailureKind.permissionDenied,
      'Administrator approval was cancelled or denied',
      'approve the administrator prompt',
    ),
    LegionBridgeErrorCode.permissionDenied: (
      AppFailureKind.permissionDenied,
      'Permission was denied',
      'Polkit authentication agent',
    ),
    LegionBridgeErrorCode.sessionExpired: (
      AppFailureKind.unavailable,
      'Administrator access expired',
      'request approval',
    ),
    LegionBridgeErrorCode.timeout: (AppFailureKind.timeout, 'timed out', 'try'),
    LegionBridgeErrorCode.busy: (
      AppFailureKind.busy,
      'Another hardware change is running',
      'try',
    ),
    LegionBridgeErrorCode.commandFailed: (
      AppFailureKind.commandFailed,
      'Could not switch to Integrated graphics only',
      'try',
    ),
  }.entries) {
    test(
      'failed graphics request gives a next step (${failure.key.name})',
      () async {
        when(
          () => bridge.runControlOperation(
            operation: any(named: 'operation'),
            method: any(named: 'method'),
            args: any(named: 'args'),
            timeout: any(named: 'timeout'),
          ),
        ).thenThrow(
          LegionBridgeException(
            code: failure.key,
            method: 'graphics_mode.set',
            message: 'request failed',
            stderr: 'raw diagnostic',
          ),
        );
        await expectLater(
          repository.setGraphicsMode(GraphicsMode.hybridIgpuOnly),
          throwsA(
            isA<DgpuRepositoryException>()
                .having((error) => error.kind, 'kind', failure.value.$1)
                .having(
                  (error) => error.message,
                  'problem',
                  contains(failure.value.$2),
                )
                .having(
                  (error) => error.displayText,
                  'next step',
                  contains(failure.value.$3),
                )
                .having(
                  (error) => error.sections,
                  'structured steps',
                  isNotEmpty,
                )
                .having(
                  (error) => error.message,
                  'no unsupported no-change claim',
                  isNot(contains('was not changed')),
                )
                .having(
                  (error) => error.message,
                  'no self-narration',
                  isNot(contains('could not confirm')),
                )
                .having(
                  (error) => error.details,
                  'diagnostics preserved',
                  'raw diagnostic',
                ),
          ),
        );
      },
    );
  }

  test(
    'dispatches always-start integrated boot default and wraps failures',
    () async {
      when(
        () => bridge.runControlOperation(
          operation: any(named: 'operation'),
          method: any(named: 'method'),
          args: any(named: 'args'),
          timeout: any(named: 'timeout'),
        ),
      ).thenAnswer((_) async {});

      await repository.setAlwaysStartIntegrated(true);
      await repository.setAlwaysStartIntegrated(false);

      verify(
        () => bridge.runControlOperation(
          operation: any(named: 'operation'),
          method: 'graphics_mode.boot_default',
          args: const ['hybrid-igpu-only'],
        ),
      ).called(1);
      verify(
        () => bridge.runControlOperation(
          operation: any(named: 'operation'),
          method: 'graphics_mode.boot_default',
          args: const ['keep'],
        ),
      ).called(1);

      when(
        () => bridge.runControlOperation(
          operation: any(named: 'operation'),
          method: any(named: 'method'),
          args: any(named: 'args'),
          timeout: any(named: 'timeout'),
        ),
      ).thenThrow(
        const LegionBridgeException(
          code: LegionBridgeErrorCode.commandFailed,
          method: 'graphics_mode.boot_default',
          message: 'failed',
          stderr: 'cli error',
        ),
      );
      await expectLater(
        repository.setAlwaysStartIntegrated(true),
        throwsA(
          isA<DgpuRepositoryException>()
              .having((e) => e.kind, 'kind', AppFailureKind.commandFailed)
              .having((e) => e.details, 'details', 'cli error'),
        ),
      );
    },
  );
}

const _statusFixture = GraphicsModeStatus(
  selectedMode: GraphicsMode.hybridIgpuOnly,
  effectiveState: DgpuTopology.detached,
  expectedState: DgpuTopology.detached,
  reconciliation: GraphicsReconciliation.settled,
  clientInspectionComplete: false,
  activeClients: [],
  availableModes: [
    GraphicsMode.hybrid,
    GraphicsMode.hybridIgpuOnly,
    GraphicsMode.hybridAuto,
    GraphicsMode.discrete,
  ],
  reconciliationAttempts: null,
);
