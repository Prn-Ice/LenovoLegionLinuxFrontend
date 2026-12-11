import 'package:flutter_test/flutter_test.dart';
import 'package:legion_frontend/core/models/app_failure.dart';
import 'package:legion_frontend/core/models/gpu_process.dart';
import 'package:legion_frontend/core/models/gpu_process_scan.dart';
import 'package:legion_frontend/core/services/legion_cli_service.dart';
import 'package:legion_frontend/core/services/legion_control_client.dart';
import 'package:legion_frontend/core/services/legion_frontend_bridge_service.dart';
import 'package:legion_frontend/features/dgpu/models/graphics_mode.dart';
import 'package:legion_frontend/features/dgpu/repository/dgpu_repository.dart';
import 'package:mocktail/mocktail.dart';

class _MockBridgeService extends Mock implements LegionFrontendBridgeService {}

void main() {
  setUpAll(() {
    registerFallbackValue((LegionControlClient client) async {});
  });
  test(
    'required status reload preserves a classified bridge failure',
    () async {
      final bridge = _MockBridgeService();
      const error = LegionBridgeException(
        code: LegionBridgeErrorCode.timeout,
        method: 'graphics_mode.status',
        message: 'Status request expired',
        stderr: 'raw status diagnostic',
      );
      when(
        () => bridge.runCommand(
          method: 'graphics_mode.status',
          args: const ['graphics-mode', 'status', '--json'],
          timeout: const Duration(seconds: 8),
          detectUnavailableResponse: false,
        ),
      ).thenThrow(error);
      final repository = DgpuRepository(bridgeService: bridge);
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
    },
  );
  late _MockBridgeService bridge;
  late DgpuRepository repository;

  setUpAll(() {
    registerFallbackValue(Duration.zero);
  });

  setUp(() {
    bridge = _MockBridgeService();
    repository = DgpuRepository(bridgeService: bridge);
  });

  test('loads authoritative combined graphics status', () async {
    when(
      () => bridge.runCommand(
        method: any(named: 'method'),
        args: any(named: 'args'),
        timeout: any(named: 'timeout'),
        detectUnavailableResponse: any(named: 'detectUnavailableResponse'),
      ),
    ).thenAnswer(
      (_) async =>
          const LegionCliResult(exitCode: 0, stdout: _statusJson, stderr: ''),
    );

    final status = await repository.loadGraphicsModeStatus();

    expect(status?.selectedMode, GraphicsMode.hybridIgpuOnly);
    expect(status?.effectiveState, DgpuTopology.detached);
    verify(
      () => bridge.runCommand(
        method: 'graphics_mode.status',
        args: ['graphics-mode', 'status', '--json'],
        timeout: const Duration(seconds: 8),
        detectUnavailableResponse: false,
      ),
    ).called(1);
  });

  test(
    'falls back to unversioned status and choices when --json fails',
    () async {
      when(
        () => bridge.runCommand(
          method: 'graphics_mode.status',
          args: const ['graphics-mode', 'status', '--json'],
          timeout: const Duration(seconds: 8),
          detectUnavailableResponse: false,
        ),
      ).thenAnswer(
        (_) async => const LegionCliResult(
          exitCode: 2,
          stdout: '',
          stderr: 'legion_cli: error: unrecognized arguments: --json',
        ),
      );
      when(
        () => bridge.runCommand(
          method: 'graphics_mode.status',
          args: const ['graphics-mode', 'status'],
          timeout: const Duration(seconds: 8),
          detectUnavailableResponse: false,
        ),
      ).thenAnswer(
        (_) async => const LegionCliResult(
          exitCode: 0,
          stdout: '{"selected_mode": "hybrid-igpu-only", "pending_mode": null, "dgpu_state": "detached"}',
          stderr: '',
        ),
      );
      when(
        () => bridge.runCommand(
          method: 'graphics_mode.choices',
          args: const ['graphics-mode', 'choices'],
          timeout: const Duration(seconds: 8),
          detectUnavailableResponse: false,
        ),
      ).thenAnswer(
        (_) async => const LegionCliResult(
          exitCode: 0,
          stdout: 'hybrid\nhybrid-igpu-only\nhybrid-auto\ndiscrete\n',
          stderr: '',
        ),
      );

      final status = await repository.loadGraphicsModeStatus();

      expect(status?.selectedMode, GraphicsMode.hybridIgpuOnly);
      expect(status?.effectiveState, DgpuTopology.detached);
      expect(status?.reconciliation, GraphicsReconciliation.settled);
      expect(status?.availableModes, [
        GraphicsMode.hybrid,
        GraphicsMode.hybridIgpuOnly,
        GraphicsMode.hybridAuto,
        GraphicsMode.discrete,
      ]);
      expect(status?.bootSupport, isNull);
    },
  );

  test('uses injected graphics reads instead of host hardware', () async {
    when(
      () => bridge.runCommand(
        method: any(named: 'method'),
        args: any(named: 'args'),
        timeout: any(named: 'timeout'),
        detectUnavailableResponse: any(named: 'detectUnavailableResponse'),
      ),
    ).thenAnswer(
      (_) async =>
          const LegionCliResult(exitCode: 0, stdout: _statusJson, stderr: ''),
    );
    final fixtureRepository = DgpuRepository(
      bridgeService: bridge,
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

  test('keeps graphics status unavailable after command failure', () async {
    when(
      () => bridge.runCommand(
        method: any(named: 'method'),
        args: any(named: 'args'),
        timeout: any(named: 'timeout'),
        detectUnavailableResponse: any(named: 'detectUnavailableResponse'),
      ),
    ).thenAnswer(
      (_) async =>
          const LegionCliResult(exitCode: 1, stdout: '', stderr: 'unsupported'),
    );

    expect(await repository.loadGraphicsModeStatus(), isNull);
  });

  test('fails a required graphics status readback closed', () async {
    when(
      () => bridge.runCommand(
        method: any(named: 'method'),
        args: any(named: 'args'),
        timeout: any(named: 'timeout'),
        detectUnavailableResponse: any(named: 'detectUnavailableResponse'),
      ),
    ).thenAnswer(
      (_) async =>
          const LegionCliResult(exitCode: 1, stdout: '', stderr: 'unsupported'),
    );

    await expectLater(
      repository.loadGraphicsModeStatus(required: true),
      throwsA(
        isA<DgpuRepositoryException>().having(
          (error) => error.message,
          'message',
          contains('Graphics mode and NVIDIA GPU status could not be reloaded'),
        ),
      ),
    );
  });

  test('keeps graphics status unavailable after invalid JSON', () async {
    when(
      () => bridge.runCommand(
        method: any(named: 'method'),
        args: any(named: 'args'),
        timeout: any(named: 'timeout'),
        detectUnavailableResponse: any(named: 'detectUnavailableResponse'),
      ),
    ).thenAnswer(
      (_) async => const LegionCliResult(
        exitCode: 0,
        stdout: '{"selected_mode":"future-mode"}',
        stderr: '',
      ),
    );

    expect(await repository.loadGraphicsModeStatus(), isNull);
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

const _statusJson = '''
{
  "schema_version": 1,
  "selected_mode": "hybrid-igpu-only",
  "effective_dgpu_state": "detached",
  "expected_dgpu_state": "detached",
  "reconciliation": "settled",
  "client_inspection_complete": false,
  "active_clients": [],
  "available_modes": ["hybrid", "hybrid-igpu-only", "hybrid-auto", "discrete"]
}
''';
