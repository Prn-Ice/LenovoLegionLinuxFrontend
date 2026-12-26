import 'package:bloc_test/bloc_test.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:legion_frontend/core/models/app_failure.dart';
import 'package:legion_frontend/features/power/bloc/power_bloc.dart';
import 'package:legion_frontend/features/power/bloc/power_event.dart';
import 'package:legion_frontend/features/power/bloc/power_state.dart';
import 'package:legion_frontend/features/power/models/power_limit.dart';
import 'package:legion_frontend/features/power/models/power_mode.dart';
import 'package:legion_frontend/features/power/models/power_snapshot.dart';
import 'package:legion_frontend/features/power/repository/power_repository.dart';
import 'package:mocktail/mocktail.dart';

class MockPowerRepository extends Mock implements PowerRepository {}

void main() {
  late MockPowerRepository repo;

  setUp(() {
    repo = MockPowerRepository();
    when(() => repo.loadSnapshot()).thenAnswer(
      (_) async => const PowerSnapshot(
        currentMode: null,
        availableModes: [PowerMode('quiet')],
        powerLimits: [],
        cpuOverclockEnabled: null,
        gpuOverclockEnabled: null,
      ),
    );
  });

  group('PowerBloc PowerTicked', () {
    blocTest<PowerBloc, PowerState>(
      'PowerTicked reloads silently when not applying',
      build: () => PowerBloc(repository: repo),
      seed: () => PowerState.initial(),
      act: (bloc) => bloc.add(const PowerTicked()),
      expect: () => [
        isA<PowerState>().having((s) => s.isLoading, 'isLoading', false),
      ],
    );

    blocTest<PowerBloc, PowerState>(
      'PowerTicked is skipped when isApplying',
      build: () => PowerBloc(repository: repo),
      seed: () => PowerState.initial().copyWith(isApplying: true),
      act: (bloc) => bloc.add(const PowerTicked()),
      expect: () => isEmpty,
    );
  });

  test(
    'failed readback reloads the authoritative value without success',
    () async {
      final spec = PowerRepository.allPowerLimits.first;
      final actual = PowerLimitReading(spec: spec, value: 55);
      final requested = PowerLimitReading(spec: spec, value: 60);
      when(() => repo.setPowerLimits(any())).thenThrow(
        PowerLimitReadbackException(limit: spec, requested: 60, actual: 55),
      );
      when(() => repo.loadSnapshot()).thenAnswer(
        (_) async => PowerSnapshot(
          currentMode: const PowerMode('custom'),
          availableModes: const [PowerMode('custom')],
          powerLimits: [actual],
          cpuOverclockEnabled: null,
          gpuOverclockEnabled: null,
          onPowerSupply: true,
        ),
      );
      final bloc = PowerBloc(repository: repo);
      addTearDown(bloc.close);

      final states = <PowerState>[];
      final subscription = bloc.stream.listen(states.add);
      addTearDown(subscription.cancel);
      bloc.add(PowerLimitsApplyRequested([requested]));
      await bloc.stream.firstWhere(
        (state) => !state.isApplying && state.errorMessage != null,
      );

      expect(states, hasLength(3));
      expect(states[0].isApplying, isTrue);
      expect(states[1].powerLimits.single.value, 55);
      expect(states[1].errorMessage, isNull);
      expect(states[1].noticeMessage, isNull);
      expect(states[2].powerLimits.single.value, 55);
      expect(states[2].isApplying, isFalse);
      expect(states[2].errorMessage?.message, contains('did not accept'));
      expect(states[2].noticeMessage, isNull);
    },
  );

  group('overclock readback confirmation', () {
    for (final (label, isCpu, initial, requested, readback, expectedError)
        in [
      ('CPU confirms enable', true, false, true, true, null),
      ('GPU confirms disable', false, true, false, false, null),
      (
        'CPU reports unconfirmed enable when firmware stays off',
        true,
        false,
        true,
        false,
        'Could not confirm enabling CPU overclock. '
            'The firmware still reports it as off. '
            'Check the current setting before retrying.',
      ),
      (
        'GPU reports unconfirmed disable when firmware stays on',
        false,
        true,
        false,
        true,
        'Could not confirm disabling GPU overclock. '
            'The firmware still reports it as on. '
            'Check the current setting before retrying.',
      ),
      (
        'CPU reports unavailable setting after write',
        true,
        false,
        true,
        null,
        'Could not confirm enabling CPU overclock. '
            'The firmware setting is unavailable. '
            'Check the current setting before retrying.',
      ),
      (
        'GPU reports unavailable setting after write',
        false,
        true,
        false,
        null,
        'Could not confirm disabling GPU overclock. '
            'The firmware setting is unavailable. '
            'Check the current setting before retrying.',
      ),
    ]) {
      test(label, () async {
        PowerSnapshot makeSnapshot(bool? value) => PowerSnapshot(
          currentMode: const PowerMode('balanced'),
          availableModes: const [PowerMode('balanced')],
          powerLimits: const [],
          cpuOverclockEnabled: isCpu ? value : null,
          gpuOverclockEnabled: isCpu ? null : value,
        );

        var current = makeSnapshot(initial);
        when(() => repo.loadSnapshot()).thenAnswer((_) async => current);
        if (isCpu) {
          when(() => repo.setCpuOverclock(requested)).thenAnswer((_) async {
            current = makeSnapshot(readback);
          });
        } else {
          when(() => repo.setGpuOverclock(requested)).thenAnswer((_) async {
            current = makeSnapshot(readback);
          });
        }

        final bloc = PowerBloc(repository: repo);
        addTearDown(bloc.close);
        bloc.add(const PowerStarted());
        await bloc.stream.firstWhere((s) => !s.isLoading);

        bloc.add(
          isCpu
              ? CpuOverclockSetRequested(requested)
              : GpuOverclockSetRequested(requested),
        );
        final settled = await bloc.stream.firstWhere((s) => !s.isApplying);

        final actual = isCpu
            ? settled.cpuOverclockEnabled
            : settled.gpuOverclockEnabled;
        expect(actual, readback);
        if (expectedError == null) {
          expect(settled.errorMessage, isNull);
          expect(
            settled.noticeMessage,
            '${isCpu ? 'CPU' : 'GPU'} overclock '
            '${requested ? 'enabled' : 'disabled'}.',
          );
        } else {
          expect(settled.errorMessage?.message, expectedError);
          expect(settled.noticeMessage, isNull);
        }
      });
    }

    test('CPU write failure surfaces error without notice', () async {
      when(() => repo.loadSnapshot()).thenAnswer(
        (_) async => const PowerSnapshot(
          currentMode: PowerMode('balanced'),
          availableModes: [PowerMode('balanced')],
          powerLimits: [],
          cpuOverclockEnabled: false,
          gpuOverclockEnabled: null,
        ),
      );
      when(() => repo.setCpuOverclock(true)).thenThrow(
        const PowerRepositoryException(
          'Could not set CPU overclock.',
          kind: AppFailureKind.commandFailed,
        ),
      );

      final bloc = PowerBloc(repository: repo);
      addTearDown(bloc.close);
      bloc.add(const PowerStarted());
      await bloc.stream.firstWhere((s) => !s.isLoading);

      bloc.add(const CpuOverclockSetRequested(true));
      final settled = await bloc.stream.firstWhere((s) => !s.isApplying);

      expect(settled.cpuOverclockEnabled, isFalse);
      expect(settled.errorMessage?.message, 'Could not set CPU overclock.');
      expect(settled.errorMessage?.kind, AppFailureKind.commandFailed);
      expect(settled.noticeMessage, isNull);
    });
  });

  group('power mode readback confirmation', () {
    for (final (label, requested, readback, expectedError) in [
      (
        'confirms matching alias (low-power vs quiet)',
        const PowerMode('low-power'),
        const PowerMode('quiet'),
        null,
      ),
      (
        'confirms matching custom alias (balanced-performance vs custom)',
        const PowerMode('balanced-performance'),
        const PowerMode('custom'),
        null,
      ),
      (
        'reports unchanged mode when hardware stays balanced',
        const PowerMode('performance'),
        const PowerMode('balanced'),
        'Could not confirm switching power mode to Performance. '
            'Hardware still reports Balanced. Check the current power mode '
            'before retrying.',
      ),
      (
        'reports unavailable mode when readback is null',
        const PowerMode('performance'),
        null,
        'Could not confirm switching power mode to Performance. '
            'The current power mode is unavailable. Refresh readings before '
            'retrying.',
      ),
    ]) {
      test(label, () async {
        PowerSnapshot makeSnapshot(PowerMode? mode) => PowerSnapshot(
          currentMode: mode,
          availableModes: const [
            PowerMode('low-power'),
            PowerMode('balanced'),
            PowerMode('performance'),
            PowerMode('balanced-performance'),
          ],
          powerLimits: const [],
          cpuOverclockEnabled: null,
          gpuOverclockEnabled: null,
        );

        var current = makeSnapshot(const PowerMode('balanced'));
        when(() => repo.loadSnapshot()).thenAnswer((_) async => current);
        when(() => repo.setPowerMode(requested)).thenAnswer((_) async {
          current = makeSnapshot(readback);
        });

        final bloc = PowerBloc(repository: repo);
        addTearDown(bloc.close);
        bloc.add(const PowerStarted());
        await bloc.stream.firstWhere((s) => !s.isLoading);

        bloc.add(PowerModeSetRequested(requested));
        final settled = await bloc.stream.firstWhere((s) => !s.isApplying);

        expect(settled.currentMode, readback);
        if (expectedError == null) {
          expect(settled.errorMessage, isNull);
          expect(
            settled.noticeMessage,
            'Power mode set to ${requested.label}.',
          );
        } else {
          expect(settled.errorMessage?.message, expectedError);
          expect(settled.noticeMessage, isNull);
        }
      });
    }

    test('write failure surfaces error without notice', () async {
      when(() => repo.loadSnapshot()).thenAnswer(
        (_) async => const PowerSnapshot(
          currentMode: PowerMode('balanced'),
          availableModes: [PowerMode('balanced'), PowerMode('performance')],
          powerLimits: [],
          cpuOverclockEnabled: null,
          gpuOverclockEnabled: null,
        ),
      );
      when(() => repo.setPowerMode(const PowerMode('performance'))).thenThrow(
        const PowerRepositoryException(
          'Could not switch power mode.',
          kind: AppFailureKind.commandFailed,
        ),
      );

      final bloc = PowerBloc(repository: repo);
      addTearDown(bloc.close);
      bloc.add(const PowerStarted());
      await bloc.stream.firstWhere((s) => !s.isLoading);

      bloc.add(const PowerModeSetRequested(PowerMode('performance')));
      final settled = await bloc.stream.firstWhere((s) => !s.isApplying);

      expect(settled.currentMode, const PowerMode('balanced'));
      expect(settled.errorMessage?.message, 'Could not switch power mode.');
      expect(settled.noticeMessage, isNull);
    });
  });
}
