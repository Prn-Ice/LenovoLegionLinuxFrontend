import 'package:bloc_test/bloc_test.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:legion_frontend/features/devices/bloc/devices_bloc.dart';
import 'package:legion_frontend/features/devices/bloc/devices_event.dart';
import 'package:legion_frontend/features/devices/bloc/devices_state.dart';
import 'package:legion_frontend/features/devices/models/devices_snapshot.dart';
import 'package:legion_frontend/features/devices/repository/devices_repository.dart';

class MockDevicesRepository extends Mock implements DevicesRepository {}

void main() {
  late MockDevicesRepository repo;
  setUp(() => repo = MockDevicesRepository());

  const snapshot = DevicesSnapshot(
    touchpadEnabled: null,
    touchpadSupported: false,
    winKeyEnabled: null,
    winKeySupported: false,
    fnLockEnabled: null,
    fnLockSupported: false,
    cameraEnabled: null,
    cameraSupported: false,
  );

  const snapshotWithData = DevicesSnapshot(
    touchpadEnabled: true,
    touchpadSupported: true,
    winKeyEnabled: false,
    winKeySupported: true,
    fnLockEnabled: null,
    fnLockSupported: false,
    cameraEnabled: null,
    cameraSupported: false,
  );

  blocTest<DevicesBloc, DevicesState>(
    'emits loading then loaded state on DevicesStarted',
    build: () {
      when(() => repo.loadSnapshot()).thenAnswer((_) async => snapshotWithData);
      return DevicesBloc(
        repository: repo,
        pollInterval: const Duration(seconds: 60),
      );
    },
    act: (bloc) => bloc.add(const DevicesStarted()),
    wait: const Duration(milliseconds: 100),
    expect: () => [
      isA<DevicesState>().having((s) => s.isLoading, 'isLoading', true),
      isA<DevicesState>().having(
        (s) => s.touchpadEnabled,
        'touchpadEnabled',
        true,
      ),
    ],
  );

  blocTest<DevicesBloc, DevicesState>(
    'emits loading then error on repository failure',
    build: () {
      when(() => repo.loadSnapshot()).thenThrow(Exception('sysfs error'));
      return DevicesBloc(
        repository: repo,
        pollInterval: const Duration(seconds: 60),
      );
    },
    act: (bloc) => bloc.add(const DevicesStarted()),
    wait: const Duration(milliseconds: 100),
    expect: () => [
      isA<DevicesState>().having((s) => s.isLoading, 'isLoading', true),
      isA<DevicesState>().having((s) => s.errorMessage, 'error', isNotNull),
    ],
  );

  group('DevicesBloc DevicesTicked', () {
    blocTest<DevicesBloc, DevicesState>(
      'DevicesTicked reloads silently when not applying',
      build: () {
        when(
          () => repo.loadSnapshot(),
        ).thenAnswer((_) async => snapshotWithData);
        return DevicesBloc(
          repository: repo,
          pollInterval: const Duration(seconds: 60),
        );
      },
      seed: () => DevicesState.initial(),
      act: (bloc) => bloc.add(const DevicesTicked()),
      expect: () => [
        isA<DevicesState>().having((s) => s.isLoading, 'isLoading', false),
      ],
    );

    blocTest<DevicesBloc, DevicesState>(
      'DevicesTicked is skipped when isApplying',
      build: () {
        when(() => repo.loadSnapshot()).thenAnswer((_) async => snapshot);
        return DevicesBloc(
          repository: repo,
          pollInterval: const Duration(seconds: 60),
        );
      },
      seed: () => DevicesState.initial().copyWith(isApplying: true),
      act: (bloc) => bloc.add(const DevicesTicked()),
      expect: () => isEmpty,
    );
  });

  blocTest<DevicesBloc, DevicesState>(
    'does not dispatch a camera write when the readable value is read-only',
    build: () => DevicesBloc(repository: repo),
    seed: () => DevicesState.initial().copyWith(
      cameraEnabled: true,
      cameraSupported: true,
      cameraWriteSupported: false,
    ),
    act: (bloc) => bloc.add(const CameraSetRequested(false)),
    expect: () => isEmpty,
    verify: (_) => verifyNever(() => repo.setCamera(any())),
  );

  group('device write readback confirmation', () {
    for (final (label, target, requested, readback, expectedError) in [
      ('touchpad confirms enable', 'touchpad', true, true, null),
      ('win key confirms disable', 'winKey', false, false, null),
      ('fn lock confirms enable', 'fnLock', true, true, null),
      ('camera confirms disable', 'camera', false, false, null),
      (
        'touchpad reports unchanged value',
        'touchpad',
        true,
        false,
        'Could not confirm enabling Touchpad. Hardware still reports it as off. '
            'Check the current setting before retrying.',
      ),
      (
        'win key reports unavailable value',
        'winKey',
        false,
        null,
        'Could not confirm disabling Win key. The hardware setting is unavailable. '
            'Check the current setting before retrying.',
      ),
      (
        'fn lock reports unchanged value',
        'fnLock',
        true,
        false,
        'Could not confirm enabling Fn lock. Hardware still reports it as off. '
            'Check the current setting before retrying.',
      ),
      (
        'camera reports unchanged value',
        'camera',
        false,
        true,
        'Could not confirm disabling Camera. Hardware still reports it as on. '
            'Check the current setting before retrying.',
      ),
    ]) {
      test(label, () async {
        DevicesSnapshot makeSnapshot(bool? value) => DevicesSnapshot(
          touchpadEnabled: target == 'touchpad' ? value : false,
          touchpadSupported: true,
          winKeyEnabled: target == 'winKey' ? value : true,
          winKeySupported: true,
          fnLockEnabled: target == 'fnLock' ? value : false,
          fnLockSupported: true,
          cameraEnabled: target == 'camera' ? value : true,
          cameraSupported: true,
          cameraWriteSupported: true,
        );

        var current = makeSnapshot(!requested);
        when(() => repo.loadSnapshot()).thenAnswer((_) async => current);
        switch (target) {
          case 'touchpad':
            when(() => repo.setTouchpad(requested)).thenAnswer((_) async {
              current = makeSnapshot(readback);
            });
          case 'winKey':
            when(() => repo.setWinKey(requested)).thenAnswer((_) async {
              current = makeSnapshot(readback);
            });
          case 'fnLock':
            when(() => repo.setFnLock(requested)).thenAnswer((_) async {
              current = makeSnapshot(readback);
            });
          case 'camera':
            when(() => repo.setCamera(requested)).thenAnswer((_) async {
              current = makeSnapshot(readback);
            });
        }

        final bloc = DevicesBloc(
          repository: repo,
          pollInterval: const Duration(seconds: 60),
        );
        addTearDown(bloc.close);
        bloc.add(const DevicesStarted());
        await bloc.stream.firstWhere((s) => !s.isLoading);

        bloc.add(switch (target) {
          'touchpad' => TouchpadSetRequested(requested),
          'winKey' => WinKeySetRequested(requested),
          'fnLock' => FnLockSetRequested(requested),
          _ => CameraSetRequested(requested),
        });
        final settled = await bloc.stream.firstWhere((s) => !s.isApplying);

        if (expectedError == null) {
          expect(settled.errorMessage, isNull);
          expect(settled.noticeMessage, isNotNull);
        } else {
          expect(settled.errorMessage?.message, expectedError);
          expect(settled.noticeMessage, isNull);
        }
      });
    }

    test('write failure surfaces error without notice', () async {
      when(() => repo.loadSnapshot()).thenAnswer((_) async => snapshotWithData);
      when(() => repo.setTouchpad(false)).thenThrow(Exception('write failed'));
      final bloc = DevicesBloc(
        repository: repo,
        pollInterval: const Duration(seconds: 60),
      );
      addTearDown(bloc.close);
      bloc.add(const DevicesStarted());
      await bloc.stream.firstWhere((s) => !s.isLoading);

      bloc.add(const TouchpadSetRequested(false));
      final settled = await bloc.stream.firstWhere((s) => !s.isApplying);
      expect(settled.errorMessage?.message, contains('write failed'));
      expect(settled.noticeMessage, isNull);
    });
  });
}
