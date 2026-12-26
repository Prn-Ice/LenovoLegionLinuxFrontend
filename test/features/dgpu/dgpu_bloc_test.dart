import 'dart:async';

import 'package:bloc_test/bloc_test.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:legion_frontend/core/models/app_failure.dart';
import 'package:legion_frontend/core/models/gpu_process.dart';
import 'package:legion_frontend/core/models/gpu_process_scan.dart';
import 'package:legion_frontend/features/dgpu/bloc/dgpu_bloc.dart';
import 'package:legion_frontend/features/dgpu/bloc/dgpu_event.dart';
import 'package:legion_frontend/features/dgpu/bloc/dgpu_state.dart';
import 'package:legion_frontend/features/dgpu/models/dgpu_snapshot.dart';
import 'package:legion_frontend/features/dgpu/models/graphics_mode.dart';
import 'package:legion_frontend/features/dgpu/repository/dgpu_repository.dart';
import 'package:mocktail/mocktail.dart';

class MockDgpuRepository extends Mock implements DgpuRepository {}

void main() {
  late MockDgpuRepository repo;

  setUp(() {
    repo = MockDgpuRepository();
    when(() => repo.loadProcessScan(any()))
        .thenAnswer((_) async => GpuProcessScan.noClients);
    when(() => repo.loadDeviceName(any())).thenAnswer((_) async => null);
    when(repo.loadSnapshot).thenAnswer((_) async => _hybridSnapshot);
    when(() => repo.loadGraphicsModeStatus(required: any(named: 'required')))
        .thenAnswer((_) async => _hybridStatus);
  });

  group('DgpuBloc DgpuTicked', () {
    blocTest<DgpuBloc, DgpuState>(
      'DgpuTicked reloads silently when not applying',
      build: () => DgpuBloc(repository: repo),
      seed: () => DgpuState.initial(),
      act: (bloc) => bloc.add(const DgpuTicked()),
      expect: () => [
        isA<DgpuState>().having((s) => s.isLoading, 'isLoading', false),
        isA<DgpuState>().having((s) => s.isLoading, 'isLoading', false),
        isA<DgpuState>().having(
          (s) => s.processScan,
          'process scan',
          GpuProcessScan.noClients,
        ),
      ],
    );

    blocTest<DgpuBloc, DgpuState>(
      'DgpuTicked is skipped when isApplying',
      build: () => DgpuBloc(repository: repo),
      seed: () => DgpuState.initial().copyWith(isApplying: true),
      act: (bloc) => bloc.add(const DgpuTicked()),
      expect: () => isEmpty,
    );
  });

  test('discards a pending process scan after the GPU is reattached', () async {
    final firstScan = Completer<GpuProcessScan?>();
    final secondScan = Completer<GpuProcessScan?>();
    final firstScanStarted = Completer<void>();
    final secondScanStarted = Completer<void>();
    var snapshot = _hybridSnapshot;
    when(repo.loadSnapshot).thenAnswer((_) async => snapshot);
    when(() => repo.loadProcessScan(_hybridSnapshot.pciAddress!))
        .thenAnswer((_) {
          if (!firstScanStarted.isCompleted) {
            firstScanStarted.complete();
            return firstScan.future;
          }
          secondScanStarted.complete();
          return secondScan.future;
        });
    final bloc = DgpuBloc(repository: repo);
    addTearDown(bloc.close);

    final opened = bloc.stream.firstWhere(
      (state) => state.hasCheckedPci && !state.isLoading,
    );
    bloc.add(const DgpuStarted());
    await firstScanStarted.future;
    await opened;
    expect(bloc.state.graphicsModeStatus, _hybridStatus);
    expect(bloc.state.isLoadingProcesses, isTrue);

    snapshot = const DgpuSnapshot(isActive: null, pciAddress: null);
    final detached = bloc.stream.firstWhere(
      (state) => state.pciAddress == null && !state.isLoading,
    );
    bloc.add(const DgpuRefreshRequested());
    await detached;
    expect(bloc.state.isLoadingProcesses, isFalse);

    snapshot = _hybridSnapshot;
    final reattached = bloc.stream.firstWhere(
      (state) => state.isLoadingProcesses,
    );
    bloc.add(const DgpuRefreshRequested());
    await reattached;

    firstScan.complete(
      const GpuProcessScan(
        processes: [GpuProcess(pid: 42, name: 'Old result')],
        reporting: GpuProcessReporting.reported,
      ),
    );
    await secondScanStarted.future;
    expect(bloc.state.processScan, isNull);
    expect(bloc.state.isLoadingProcesses, isTrue);

    final loaded = bloc.stream.firstWhere((state) => !state.isLoadingProcesses);
    secondScan.complete(GpuProcessScan.noClients);
    expect((await loaded).processScan, GpuProcessScan.noClients);
  });

  blocTest<DgpuBloc, DgpuState>(
    'passes the confirmed PID baseline to the repository',
    build: () {
      when(() => repo.killGpuProcesses([4242])).thenAnswer((_) async {});
      return DgpuBloc(repository: repo);
    },
    seed: () => DgpuState.initial().copyWith(isActive: true),
    act: (bloc) => bloc.add(const DgpuKillProcessesRequested([4242])),
    verify: (_) => verify(() => repo.killGpuProcesses([4242])).called(1),
  );

  blocTest<DgpuBloc, DgpuState>(
    'sets a graphics mode and reloads authoritative state',
    build: () {
      when(() => repo.setGraphicsMode(GraphicsMode.hybridIgpuOnly))
          .thenAnswer((_) async {});
      return DgpuBloc(repository: repo);
    },
    seed: _loadedState,
    act: (bloc) => bloc.add(
      const DgpuGraphicsModeSetRequested(GraphicsMode.hybridIgpuOnly),
    ),
    expect: () => [
      isA<DgpuState>().having((state) => state.isApplying, 'applying', true),
      isA<DgpuState>()
          .having((state) => state.isApplying, 'applying', false)
          .having((state) => state.errorMessage, 'error', isNull),
    ],
    verify: (_) {
      verify(() => repo.setGraphicsMode(GraphicsMode.hybridIgpuOnly)).called(1);
      verify(() => repo.loadGraphicsModeStatus(required: true)).called(1);
    },
  );

  blocTest<DgpuBloc, DgpuState>(
    'reloads authoritative state after a classified graphics failure',
    build: () {
      when(() => repo.setGraphicsMode(GraphicsMode.hybridIgpuOnly)).thenThrow(
        const DgpuRepositoryException(
          'The selected policy may have changed; restore Hybrid.',
          kind: AppFailureKind.graphicsPending,
        ),
      );
      return DgpuBloc(repository: repo);
    },
    seed: _loadedState,
    act: (bloc) => bloc.add(
      const DgpuGraphicsModeSetRequested(GraphicsMode.hybridIgpuOnly),
    ),
    expect: () => [
      isA<DgpuState>().having((state) => state.isApplying, 'applying', true),
      isA<DgpuState>()
          .having(
            (state) => state.errorMessage?.message,
            'error',
            contains('may have changed'),
          )
          .having(
            (state) => state.errorMessage?.kind,
            'kind',
            AppFailureKind.graphicsPending,
          ),
    ],
    verify: (_) =>
        verify(() => repo.loadGraphicsModeStatus(required: true)).called(1),
  );

  blocTest<DgpuBloc, DgpuState>(
    'passes the confirmed PCI baseline to the repository',
    build: () {
      when(() => repo.restartPciDevice('0000:01:00.0'))
          .thenAnswer((_) async {});
      return DgpuBloc(repository: repo);
    },
    seed: () => DgpuState.initial().copyWith(
      isActive: true,
      pciAddress: '0000:01:00.0',
    ),
    act: (bloc) => bloc.add(const DgpuRestartPciRequested('0000:01:00.0')),
    verify: (_) =>
        verify(() => repo.restartPciDevice('0000:01:00.0')).called(1),
  );

  blocTest<DgpuBloc, DgpuState>(
    'keeps the graphics consequence and clears stale status when authoritative reload fails',
    build: () {
      when(() => repo.setGraphicsMode(GraphicsMode.hybridIgpuOnly)).thenThrow(
        const DgpuRepositoryException(
          'Policy accepted',
          kind: AppFailureKind.graphicsPending,
          details: 'write diagnostic',
        ),
      );
      when(() => repo.loadGraphicsModeStatus(required: true))
          .thenThrow(StateError('read failed'));
      return DgpuBloc(repository: repo);
    },
    seed: _loadedState,
    act: (bloc) => bloc.add(
      const DgpuGraphicsModeSetRequested(GraphicsMode.hybridIgpuOnly),
    ),
    verify: (bloc) {
      expect(bloc.state.graphicsModeStatus, isNull);
      expect(bloc.state.hasLoadedGraphicsMode, isTrue);
      expect(bloc.state.isApplying, isFalse);
      expect(bloc.state.applyingGraphicsMode, isNull);
      final failure = bloc.state.errorMessage!;
      expect(failure.kind, AppFailureKind.graphicsPending);
      expect(failure.details, 'write diagnostic');
      expect(failure.message, contains('Policy accepted'));
      expect(failure.message, contains('read failed'));
    },
  );

  test(
    'clears stale status after a successful write whose reload fails and recovers on refresh',
    () async {
      when(() => repo.setGraphicsMode(GraphicsMode.hybridIgpuOnly))
          .thenAnswer((_) async {});
      var shouldFailReload = true;
      when(() => repo.loadGraphicsModeStatus(required: any(named: 'required')))
          .thenAnswer((_) async {
            if (shouldFailReload) {
              throw const DgpuRepositoryException(
                'Status reload failed',
                kind: AppFailureKind.commandFailed,
                details: 'reload diagnostic',
              );
            }
            return _hybridStatus;
          });
      final bloc = DgpuBloc(repository: repo);
      addTearDown(bloc.close);
      bloc.emit(_loadedState());

      bloc.add(
        const DgpuGraphicsModeSetRequested(GraphicsMode.hybridIgpuOnly),
      );
      await bloc.stream.firstWhere((state) => !state.isApplying);

      expect(bloc.state.graphicsModeStatus, isNull);
      expect(bloc.state.hasLoadedGraphicsMode, isTrue);
      expect(bloc.state.isApplying, isFalse);
      expect(bloc.state.applyingGraphicsMode, isNull);
      expect(bloc.state.errorMessage?.kind, AppFailureKind.commandFailed);
      expect(bloc.state.errorMessage?.details, 'reload diagnostic');

      shouldFailReload = false;
      bloc.add(const DgpuRefreshRequested());
      await bloc.stream.firstWhere(
        (state) => !state.isLoading && state.graphicsModeStatus != null,
      );
      expect(bloc.state.graphicsModeStatus, _hybridStatus);
      expect(bloc.state.errorMessage, isNull);
    },
  );

  blocTest<DgpuBloc, DgpuState>(
    'preserves freshly reloaded graphics status when only the device reload fails',
    build: () {
      when(() => repo.setGraphicsMode(GraphicsMode.hybridIgpuOnly))
          .thenAnswer((_) async {});
      when(() => repo.loadGraphicsModeStatus(required: true))
          .thenAnswer((_) async => _hybridStatus);
      when(repo.loadSnapshot).thenThrow(StateError('sysfs read failed'));
      return DgpuBloc(repository: repo);
    },
    seed: _loadedState,
    act: (bloc) => bloc.add(
      const DgpuGraphicsModeSetRequested(GraphicsMode.hybridIgpuOnly),
    ),
    verify: (bloc) {
      expect(bloc.state.graphicsModeStatus, _hybridStatus);
      expect(bloc.state.hasLoadedGraphicsMode, isTrue);
      expect(bloc.state.isApplying, isFalse);
      expect(bloc.state.applyingGraphicsMode, isNull);
      expect(bloc.state.errorMessage?.message, contains('sysfs read failed'));
    },
  );

  test(
    'DgpuTicked preserves an existing error and dismissal state across polls',
    () async {
      const failure = AppFailure(
        'Live switch blocked',
        kind: AppFailureKind.graphicsBlocked,
        details: 'kwin_wayland',
      );
      final bloc = DgpuBloc(repository: repo);
      addTearDown(bloc.close);

      bloc.emit(
        _loadedState().copyWith(errorMessage: failure, errorDismissed: false),
      );

      bloc.add(const DgpuTicked());
      await Future<void>.delayed(Duration.zero);

      verify(() => repo.loadGraphicsModeStatus(required: false)).called(1);
      expect(bloc.state.errorMessage, failure);
      expect(bloc.state.visibleErrorMessage, failure);
      expect(bloc.state.errorDismissed, isFalse);

      bloc.add(const DgpuErrorDismissed(failure));
      await Future<void>.delayed(Duration.zero);
      expect(bloc.state.errorMessage, failure);
      expect(bloc.state.visibleErrorMessage, isNull);
      expect(bloc.state.errorDismissed, isTrue);

      bloc.add(const DgpuTicked());
      await Future<void>.delayed(Duration.zero);
      verify(() => repo.loadGraphicsModeStatus(required: false)).called(1);
      expect(bloc.state.errorMessage, failure);
      expect(bloc.state.visibleErrorMessage, isNull);
      expect(bloc.state.errorDismissed, isTrue);
    },
  );

  test('DgpuErrorDismissed ignores a stale error and re-shows a new identical failure', () async {
    const firstError = AppFailure(
      'Live switch blocked',
      kind: AppFailureKind.graphicsBlocked,
    );
    // Non-const instance so identical() distinguishes a stale error instance.
    final staleOtherInstance = AppFailure(
      'Live switch blocked',
      kind: AppFailureKind.graphicsBlocked,
    );
    final bloc = DgpuBloc(repository: repo);
    addTearDown(bloc.close);

    when(() => repo.setGraphicsMode(GraphicsMode.hybridIgpuOnly, tryLive: true))
        .thenThrow(
          const DgpuRepositoryException(
            'Live switch blocked',
            kind: AppFailureKind.graphicsBlocked,
          ),
        );

    bloc.emit(_loadedState().copyWith(errorMessage: firstError));

    bloc.add(DgpuErrorDismissed(staleOtherInstance));
    await Future<void>.delayed(Duration.zero);
    expect(bloc.state.errorDismissed, isFalse);
    expect(bloc.state.visibleErrorMessage, firstError);

    bloc.add(const DgpuErrorDismissed(firstError));
    await Future<void>.delayed(Duration.zero);
    expect(bloc.state.errorDismissed, isTrue);
    expect(bloc.state.visibleErrorMessage, isNull);
    expect(bloc.state.errorMessage, firstError);

    bloc.emit(
      _loadedState().copyWith(
        graphicsModeStatus: _liveHybridStatus,
        errorMessage: firstError,
        errorDismissed: true,
      ),
    );
    bloc.add(
      const DgpuGraphicsModeSetRequested(
        GraphicsMode.hybridIgpuOnly,
        tryLive: true,
      ),
    );
    await bloc.stream.firstWhere(
      (state) => !state.isApplying && state.visibleErrorMessage != null,
    );

    expect(bloc.state.errorDismissed, isFalse);
    expect(
      bloc.state.visibleErrorMessage?.kind,
      AppFailureKind.graphicsBlocked,
    );
  });

  blocTest<DgpuBloc, DgpuState>(
    'DgpuRefreshRequested clears a previous error',
    build: () => DgpuBloc(repository: repo),
    seed: () => _loadedState().copyWith(
      errorMessage: const AppFailure('Old failure'),
      errorDismissed: true,
    ),
    act: (bloc) => bloc.add(const DgpuRefreshRequested()),
    verify: (bloc) {
      expect(bloc.state.errorMessage, isNull);
      expect(bloc.state.visibleErrorMessage, isNull);
      expect(bloc.state.errorDismissed, isFalse);
    },
  );

  test('an in-flight DgpuTicked does not clear applying state during a mode switch', () async {
    final tickStatusGate = Completer<GraphicsModeStatus?>();
    final writeGate = Completer<void>();
    var statusCalls = 0;
    when(() => repo.loadGraphicsModeStatus(required: any(named: 'required')))
        .thenAnswer((_) {
          statusCalls++;
          if (statusCalls == 1) return tickStatusGate.future;
          return Future.value(_hybridStatus);
        });
    when(() => repo.setGraphicsMode(GraphicsMode.hybridIgpuOnly))
        .thenAnswer((_) => writeGate.future);

    final bloc = DgpuBloc(repository: repo);
    addTearDown(bloc.close);
    bloc.emit(_loadedState());

    bloc.add(const DgpuTicked());
    await Future<void>.delayed(Duration.zero);

    bloc.add(const DgpuGraphicsModeSetRequested(GraphicsMode.hybridIgpuOnly));
    await bloc.stream.firstWhere((state) => state.isApplying);

    tickStatusGate.complete(_hybridStatus);
    await Future<void>.delayed(Duration.zero);

    expect(bloc.state.isApplying, isTrue);
    expect(bloc.state.applyingGraphicsMode, GraphicsMode.hybridIgpuOnly);

    writeGate.complete();
    await bloc.stream.firstWhere((state) => !state.isApplying);
    expect(bloc.state.applyingGraphicsMode, isNull);
  });

  blocTest<DgpuBloc, DgpuState>(
    'promotes a blocked live switch to graphicsScheduledForRestart when status schedules next restart',
    build: () {
      when(
        () => repo.setGraphicsMode(GraphicsMode.hybridIgpuOnly, tryLive: true),
      ).thenThrow(
        const DgpuRepositoryException(
          'The NVIDIA GPU is still in use, so Legion could not disconnect it.',
          kind: AppFailureKind.graphicsBlocked,
          details: 'kwin_wayland open handle',
        ),
      );
      when(() => repo.loadGraphicsModeStatus(required: true)).thenAnswer(
        (_) async => const GraphicsModeStatus(
          selectedMode: GraphicsMode.hybrid,
          effectiveState: DgpuTopology.attached,
          expectedState: DgpuTopology.attached,
          reconciliation: GraphicsReconciliation.settled,
          clientInspectionComplete: false,
          activeClients: [],
          availableModes: GraphicsMode.values,
          reconciliationAttempts: null,
          pendingMode: GraphicsMode.hybridIgpuOnly,
          supportsLiveSwitch: true,
          bootSupport: GraphicsBootSupport(
            enabled: true,
            appImageEnabled: false,
            setupUnavailable: null,
          ),
        ),
      );
      return DgpuBloc(repository: repo);
    },
    seed: () => _loadedState().copyWith(graphicsModeStatus: _liveHybridStatus),
    act: (bloc) => bloc.add(
      const DgpuGraphicsModeSetRequested(
        GraphicsMode.hybridIgpuOnly,
        tryLive: true,
      ),
    ),
    verify: (bloc) {
      final failure = bloc.state.errorMessage!;
      expect(failure.kind, AppFailureKind.graphicsScheduledForRestart);
      expect(failure.facts, const [
        AppFailureFact(label: 'Current mode', value: 'Hybrid'),
        AppFailureFact(
          label: 'Next restart',
          value: 'Integrated graphics only',
        ),
      ]);
      expect(failure.details, 'kwin_wayland open handle');
    },
  );

  blocTest<DgpuBloc, DgpuState>(
    'keeps graphicsBlocked with boot-support facts when live switch does not schedule restart',
    build: () {
      when(
        () => repo.setGraphicsMode(GraphicsMode.hybridIgpuOnly, tryLive: true),
      ).thenThrow(
        const DgpuRepositoryException(
          'The NVIDIA GPU is still in use, so Legion could not disconnect it.',
          kind: AppFailureKind.graphicsBlocked,
          details: 'kwin_wayland open handle',
        ),
      );
      when(() => repo.loadGraphicsModeStatus(required: true)).thenAnswer(
        (_) async => const GraphicsModeStatus(
          selectedMode: GraphicsMode.hybrid,
          effectiveState: DgpuTopology.attached,
          expectedState: DgpuTopology.attached,
          reconciliation: GraphicsReconciliation.settled,
          clientInspectionComplete: false,
          activeClients: [],
          availableModes: GraphicsMode.values,
          reconciliationAttempts: null,
          pendingMode: null,
          supportsLiveSwitch: true,
          bootSupport: GraphicsBootSupport(
            enabled: false,
            appImageEnabled: false,
            setupUnavailable: null,
          ),
        ),
      );
      return DgpuBloc(repository: repo);
    },
    seed: () => _loadedState().copyWith(graphicsModeStatus: _liveHybridStatus),
    act: (bloc) => bloc.add(
      const DgpuGraphicsModeSetRequested(
        GraphicsMode.hybridIgpuOnly,
        tryLive: true,
      ),
    ),
    verify: (bloc) {
      final failure = bloc.state.errorMessage!;
      expect(failure.kind, AppFailureKind.graphicsBlocked);
      expect(failure.facts, const [
        AppFailureFact(label: 'Current mode', value: 'Hybrid'),
        AppFailureFact(
          label: 'Next restart',
          value: 'Startup support not set up',
        ),
      ]);
      expect(failure.sections.single.steps.map((step) => step.lead), [
        'Try again now',
        'Set up restart switching',
      ]);
    },
  );

  blocTest<DgpuBloc, DgpuState>(
    'sets always-start integrated mode and reloads authoritative state',
    build: () {
      when(() => repo.setAlwaysStartIntegrated(true)).thenAnswer((_) async {});
      return DgpuBloc(repository: repo);
    },
    seed: _loadedState,
    act: (bloc) => bloc.add(const DgpuAlwaysStartIntegratedSetRequested(true)),
    expect: () => [
      isA<DgpuState>().having((state) => state.isApplying, 'applying', true),
      isA<DgpuState>()
          .having((state) => state.isApplying, 'applying', false)
          .having((state) => state.errorMessage, 'error', isNull),
    ],
    verify: (_) {
      verify(() => repo.setAlwaysStartIntegrated(true)).called(1);
      verify(() => repo.loadGraphicsModeStatus(required: true)).called(1);
    },
  );

  blocTest<DgpuBloc, DgpuState>(
    'surfaces failure when setting always-start integrated mode fails',
    build: () {
      when(() => repo.setAlwaysStartIntegrated(true)).thenThrow(
        const DgpuRepositoryException(
          'Could not enable starting in integrated graphics only.',
          kind: AppFailureKind.commandFailed,
        ),
      );
      return DgpuBloc(repository: repo);
    },
    seed: _loadedState,
    act: (bloc) => bloc.add(const DgpuAlwaysStartIntegratedSetRequested(true)),
    expect: () => [
      isA<DgpuState>().having((state) => state.isApplying, 'applying', true),
      isA<DgpuState>()
          .having((state) => state.isApplying, 'applying', false)
          .having(
            (state) => state.errorMessage?.kind,
            'kind',
            AppFailureKind.commandFailed,
          ),
    ],
    verify: (_) =>
        verify(() => repo.loadGraphicsModeStatus(required: true)).called(1),
  );
}

const _liveHybridStatus = GraphicsModeStatus(
  selectedMode: GraphicsMode.hybrid,
  effectiveState: DgpuTopology.attached,
  expectedState: DgpuTopology.attached,
  reconciliation: GraphicsReconciliation.settled,
  clientInspectionComplete: false,
  activeClients: [],
  availableModes: GraphicsMode.values,
  reconciliationAttempts: null,
  supportsLiveSwitch: true,
);

const _hybridStatus = GraphicsModeStatus(
  selectedMode: GraphicsMode.hybrid,
  effectiveState: DgpuTopology.attached,
  expectedState: DgpuTopology.attached,
  reconciliation: GraphicsReconciliation.settled,
  clientInspectionComplete: false,
  activeClients: [],
  availableModes: GraphicsMode.values,
  reconciliationAttempts: null,
);

const _hybridSnapshot = DgpuSnapshot(
  isActive: true,
  pciAddress: '0000:01:00.0',
);

DgpuState _loadedState() => DgpuState.initial().copyWith(
  isActive: _hybridSnapshot.isActive,
  pciAddress: _hybridSnapshot.pciAddress,
  graphicsModeStatus: _hybridStatus,
  hasCheckedPci: true,
  hasLoadedGraphicsMode: true,
  processScan: GpuProcessScan.noClients,
);
