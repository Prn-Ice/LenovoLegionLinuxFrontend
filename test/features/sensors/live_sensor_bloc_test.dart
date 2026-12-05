import 'dart:async';

import 'package:bloc_test/bloc_test.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:legion_frontend/core/models/gpu_process.dart';
import 'package:legion_frontend/core/models/gpu_process_scan.dart';
import 'package:legion_frontend/features/sensors/bloc/live_sensor_bloc.dart';
import 'package:legion_frontend/features/sensors/bloc/live_sensor_event.dart';
import 'package:legion_frontend/features/sensors/bloc/live_sensor_state.dart';
import 'package:legion_frontend/features/sensors/models/live_sensor_scope.dart';
import 'package:legion_frontend/features/sensors/models/live_sensor_snapshot.dart';
import 'package:legion_frontend/features/sensors/repository/live_sensor_repository.dart';
import 'package:mocktail/mocktail.dart';

class MockLiveSensorRepository extends Mock implements LiveSensorRepository {}

void main() {
  late MockLiveSensorRepository repository;

  setUpAll(() => registerFallbackValue(LiveSensorScope.full));

  setUp(() {
    repository = MockLiveSensorRepository();
  });

  group('LiveSensorBloc', () {
    const snapshot = LiveSensorSnapshot(
      cpuName: 'Ryzen 7',
      cpuTempC: 61.0,
      cpuUtilPercent: 12.0,
      cpuClockGhz: 3.1,
      cpuPackagePowerW: 24.5,
      fan1Rpm: 1800,
      fan2Rpm: 1500,
      motherboardTempC: null,
      batteryPercent: 78,
      batteryCharging: true,
      batteryPowerDrawW: -18.0,
      diskTempC: null,
    );

    test('initial state has initial snapshot', () {
      final bloc = LiveSensorBloc(
        repository: repository,
        pollInterval: const Duration(seconds: 60),
      );
      expect(bloc.state.snapshot, LiveSensorSnapshot.initial());
      bloc.close();
    });

    blocTest<LiveSensorBloc, LiveSensorState>(
      'emits loaded snapshot on LiveSensorStarted',
      build: () {
        when(
          () => repository.loadSnapshot(
            baseline: any(named: 'baseline'),
            onReading: any(named: 'onReading'),
            scope: any(named: 'scope'),
          ),
        ).thenAnswer((_) async => snapshot);
        return LiveSensorBloc(
          repository: repository,
          pollInterval: const Duration(seconds: 60),
        );
      },
      act: (bloc) => bloc.add(const LiveSensorStarted()),
      wait: const Duration(milliseconds: 100),
      expect: () => [LiveSensorState(snapshot: snapshot, isLoading: false)],
    );

    blocTest<LiveSensorBloc, LiveSensorState>(
      'emits error state when loadSnapshot throws',
      build: () {
        when(
          () => repository.loadSnapshot(
            baseline: any(named: 'baseline'),
            onReading: any(named: 'onReading'),
            scope: any(named: 'scope'),
          ),
        ).thenThrow(Exception('sysfs error'));
        return LiveSensorBloc(
          repository: repository,
          pollInterval: const Duration(seconds: 60),
        );
      },
      act: (bloc) => bloc.add(const LiveSensorStarted()),
      wait: const Duration(milliseconds: 100),
      expect: () => [
        isA<LiveSensorState>().having(
          (s) => s.errorMessage,
          'error',
          isNotNull,
        ),
      ],
    );

    test(
      'emits progressive fan updates against baseline during subsequent ticks',
      () async {
        final pendingRefresh = Completer<LiveSensorSnapshot>();
        late void Function(LiveSensorSnapshot) emitReading;
        var callCount = 0;

        when(
          () => repository.loadSnapshot(
            baseline: any(named: 'baseline'),
            onReading: any(named: 'onReading'),
            scope: any(named: 'scope'),
          ),
        ).thenAnswer((invocation) {
          callCount++;
          if (callCount == 1) {
            expect(invocation.namedArguments[#baseline], isNull);
            return Future.value(snapshot);
          }
          expect(invocation.namedArguments[#baseline], snapshot);
          emitReading =
              invocation.namedArguments[#onReading]
                  as void Function(LiveSensorSnapshot);
          return pendingRefresh.future;
        });

        final bloc = LiveSensorBloc(
          repository: repository,
          pollInterval: const Duration(days: 1),
        );
        addTearDown(bloc.close);

        final loadedFuture = bloc.stream.firstWhere((s) => !s.isLoading);
        bloc.add(const LiveSensorStarted());
        await loadedFuture;

        final refreshCalled = Completer<void>();
        when(
          () => repository.loadSnapshot(
            baseline: snapshot,
            onReading: any(named: 'onReading'),
            scope: any(named: 'scope'),
          ),
        ).thenAnswer((invocation) {
          emitReading =
              invocation.namedArguments[#onReading]
                  as void Function(LiveSensorSnapshot);
          if (!refreshCalled.isCompleted) refreshCalled.complete();
          return pendingRefresh.future;
        });

        bloc.add(const LiveSensorTicked());
        await refreshCalled.future;

        final progressive = LiveSensorSnapshot(
          cpuName: snapshot.cpuName,
          cpuTempC: 66.0,
          cpuUtilPercent: snapshot.cpuUtilPercent,
          cpuClockGhz: snapshot.cpuClockGhz,
          cpuPackagePowerW: snapshot.cpuPackagePowerW,
          fan1Rpm: 2500,
          fan2Rpm: 2400,
          motherboardTempC: null,
          batteryPercent: 78,
          batteryCharging: true,
          batteryPowerDrawW: -18.0,
          diskTempC: null,
        );
        final updatedFuture = bloc.stream.firstWhere(
          (s) => s.snapshot.fan1Rpm == 2500,
        );
        emitReading(progressive);

        final updated = await updatedFuture;
        expect(updated.snapshot.fan2Rpm, 2400);
        expect(updated.snapshot.cpuTempC, 66.0);

        final finished = LiveSensorSnapshot(
          cpuName: snapshot.cpuName,
          cpuTempC: 66.0,
          cpuUtilPercent: 34.0,
          cpuClockGhz: snapshot.cpuClockGhz,
          cpuPackagePowerW: 32.0,
          fan1Rpm: 2500,
          fan2Rpm: 2400,
          motherboardTempC: null,
          batteryPercent: 78,
          batteryCharging: true,
          batteryPowerDrawW: -18.0,
          diskTempC: null,
        );
        final finalStateFuture = bloc.stream.firstWhere(
          (s) => s.snapshot.cpuUtilPercent == 34.0,
        );
        pendingRefresh.complete(finished);
        final finalState = await finalStateFuture;
        expect(finalState.isLoading, isFalse);
      },
    );

    test('pending iGPU process scan does not block ticks or overwrite fan updates', () async {
      final updatedSnapshot = LiveSensorSnapshot(
        cpuName: snapshot.cpuName,
        cpuTempC: 70.0,
        cpuUtilPercent: snapshot.cpuUtilPercent,
        cpuClockGhz: snapshot.cpuClockGhz,
        cpuPackagePowerW: snapshot.cpuPackagePowerW,
        fan1Rpm: 3200,
        fan2Rpm: 3100,
        motherboardTempC: null,
        batteryPercent: 78,
        batteryCharging: true,
        batteryPowerDrawW: -18.0,
        diskTempC: null,
      );
      var loadCalls = 0;
      when(
        () => repository.loadSnapshot(
          baseline: any(named: 'baseline'),
          onReading: any(named: 'onReading'),
          scope: any(named: 'scope'),
        ),
      ).thenAnswer((_) async {
        loadCalls++;
        return loadCalls == 1 ? snapshot : updatedSnapshot;
      });

      final pendingScan = Completer<GpuProcessScan?>();
      when(repository.loadIgpuProcesses).thenAnswer((_) => pendingScan.future);

      final bloc = LiveSensorBloc(
        repository: repository,
        pollInterval: const Duration(days: 1),
      );
      addTearDown(bloc.close);

      final loadedFuture = bloc.stream.firstWhere((s) => !s.isLoading);
      bloc.add(const LiveSensorStarted());
      await loadedFuture;

      final loadingProcessesFuture = bloc.stream.firstWhere(
        (s) => s.isLoadingIgpuProcesses,
      );
      bloc.add(const LiveSensorIgpuProcessesRequested());
      await loadingProcessesFuture;

      // A live sensor tick completes while loadIgpuProcesses is still pending.
      final fanUpdatedFuture = bloc.stream.firstWhere(
        (s) => s.snapshot.fan1Rpm == 3200,
      );
      bloc.add(const LiveSensorTicked());
      final fanUpdated = await fanUpdatedFuture;
      expect(fanUpdated.isLoadingIgpuProcesses, isTrue);

      const scan = GpuProcessScan(
        processes: [GpuProcess(pid: 77, name: 'browser', usedMemoryMib: 96)],
        reporting: GpuProcessReporting.reported,
      );
      final mergedFuture = bloc.stream.firstWhere(
        (s) => !s.isLoadingIgpuProcesses && s.snapshot.igpuProcesses != null,
      );
      pendingScan.complete(scan);

      final merged = await mergedFuture;
      expect(merged.snapshot.fan1Rpm, 3200);
      expect(merged.snapshot.cpuTempC, 70.0);
      expect(merged.snapshot.igpuProcesses, scan);

      // Pausing stops subsequent ticks from scanning iGPU processes again.
      bloc.add(const LiveSensorIgpuProcessesPaused());
      bloc.add(const LiveSensorTicked());
      await Future<void>.delayed(Duration.zero);
      verify(repository.loadIgpuProcesses).called(1);
    });

    test('switches polling scope across pages and reloads when widening scope', () async {
      when(
        () => repository.loadSnapshot(
          baseline: any(named: 'baseline'),
          onReading: any(named: 'onReading'),
          scope: any(named: 'scope'),
        ),
      ).thenAnswer((_) async => snapshot);

      final bloc = LiveSensorBloc(
        repository: repository,
        pollInterval: const Duration(days: 1),
      );
      addTearDown(bloc.close);

      bloc.add(const LiveSensorStarted(scope: LiveSensorScope.cpuPower));
      await bloc.stream.firstWhere((s) => !s.isLoading);
      verify(
        () => repository.loadSnapshot(
          baseline: null,
          onReading: any(named: 'onReading'),
          scope: LiveSensorScope.cpuPower,
        ),
      ).called(1);

      // Switching from cpuPower to fans triggers an immediate reload for fan sensors.
      bloc.add(const LiveSensorStarted(scope: LiveSensorScope.fans));
      await Future<void>.delayed(Duration.zero);
      verify(
        () => repository.loadSnapshot(
          baseline: snapshot,
          onReading: any(named: 'onReading'),
          scope: LiveSensorScope.fans,
        ),
      ).called(1);

      // Switching from full to cpuPower skips redundant immediate reload, then
      // uses cpuPower on the next tick.
      bloc.add(const LiveSensorStarted(scope: LiveSensorScope.full));
      await Future<void>.delayed(Duration.zero);
      verify(
        () => repository.loadSnapshot(
          baseline: snapshot,
          onReading: any(named: 'onReading'),
          scope: LiveSensorScope.full,
        ),
      ).called(1);

      bloc.add(const LiveSensorStarted(scope: LiveSensorScope.cpuPower));
      await Future<void>.delayed(Duration.zero);
      verifyNever(
        () => repository.loadSnapshot(
          baseline: snapshot,
          onReading: any(named: 'onReading'),
          scope: LiveSensorScope.cpuPower,
        ),
      );

      bloc.add(const LiveSensorTicked());
      await Future<void>.delayed(Duration.zero);
      verify(
        () => repository.loadSnapshot(
          baseline: snapshot,
          onReading: any(named: 'onReading'),
          scope: LiveSensorScope.cpuPower,
        ),
      ).called(1);
    });
  });
}
