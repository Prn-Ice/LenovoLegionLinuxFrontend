import 'package:bloc_test/bloc_test.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:legion_frontend/core/models/app_failure.dart';
import 'package:mocktail/mocktail.dart';
import 'package:legion_frontend/features/lighting/bloc/lighting_bloc.dart';
import 'package:legion_frontend/features/lighting/bloc/lighting_event.dart';
import 'package:legion_frontend/features/lighting/bloc/lighting_state.dart';
import 'package:legion_frontend/features/lighting/models/lighting_snapshot.dart';
import 'package:legion_frontend/features/lighting/repository/lighting_repository.dart';

class MockLightingRepository extends Mock implements LightingRepository {}

void main() {
  late MockLightingRepository repo;

  setUp(() => repo = MockLightingRepository());

  final snapshot = LightingSnapshot(
    whiteKeyboardBacklightEnabled: false,
    whiteKeyboardBacklightSupported: true,
    yLogoLightEnabled: false,
    yLogoLightSupported: true,
    ioPortLightEnabled: false,
    ioPortLightSupported: true,
  );

  blocTest<LightingBloc, LightingState>(
    'emits loaded snapshot on LightingStarted',
    build: () {
      when(() => repo.loadSnapshot()).thenAnswer((_) async => snapshot);
      return LightingBloc(
        repository: repo,
        pollInterval: const Duration(seconds: 60),
      );
    },
    act: (bloc) => bloc.add(const LightingStarted()),
    wait: const Duration(milliseconds: 100),
    expect: () => [
      isA<LightingState>().having((s) => s.isLoading, 'isLoading', true),
      LightingState(
        whiteKeyboardBacklightEnabled: false,
        whiteKeyboardBacklightSupported: true,
        yLogoLightEnabled: false,
        yLogoLightSupported: true,
        ioPortLightEnabled: false,
        ioPortLightSupported: true,
        isLoading: false,
      ),
    ],
  );

  blocTest<LightingBloc, LightingState>(
    'does not dispatch a backlight write when the readable value is read-only',
    build: () => LightingBloc(repository: repo),
    seed: () => LightingState.initial().copyWith(
      whiteKeyboardBacklightEnabled: true,
      whiteKeyboardBacklightSupported: true,
      whiteKeyboardBacklightWriteSupported: false,
    ),
    act: (bloc) => bloc.add(const WhiteKeyboardBacklightSetRequested(false)),
    expect: () => isEmpty,
    verify: (_) => verifyNever(() => repo.setWhiteKeyboardBacklight(any())),
  );

  group('hardware light readback confirmation', () {
    for (final (label, isYLogo, initial, requested, readback, expectedError)
        in [
      ('Y-logo confirms enable', true, false, true, true, null),
      ('IO-port confirms disable', false, true, false, false, null),
      (
        'IO-port reports unconfirmed enable when firmware stays off',
        false,
        false,
        true,
        false,
        'Could not confirm enabling IO-port light. '
            'The firmware still reports it as off. '
            'Check the current setting before retrying.',
      ),
      (
        'Y-logo reports unconfirmed disable when firmware stays on',
        true,
        true,
        false,
        true,
        'Could not confirm disabling Y-logo light. '
            'The firmware still reports it as on. '
            'Check the current setting before retrying.',
      ),
      (
        'IO-port reports unavailable setting after write',
        false,
        false,
        true,
        null,
        'Could not confirm enabling IO-port light. '
            'The firmware setting is unavailable. '
            'Check the current setting before retrying.',
      ),
      (
        'Y-logo reports unavailable setting after write',
        true,
        true,
        false,
        null,
        'Could not confirm disabling Y-logo light. '
            'The firmware setting is unavailable. '
            'Check the current setting before retrying.',
      ),
    ]) {
      test(label, () async {
        LightingSnapshot makeSnapshot(bool? value) => LightingSnapshot(
          whiteKeyboardBacklightEnabled: null,
          whiteKeyboardBacklightSupported: false,
          yLogoLightEnabled: isYLogo ? value : null,
          yLogoLightSupported: isYLogo,
          ioPortLightEnabled: isYLogo ? null : value,
          ioPortLightSupported: !isYLogo,
        );

        var current = makeSnapshot(initial);
        when(() => repo.loadSnapshot()).thenAnswer((_) async => current);
        if (isYLogo) {
          when(() => repo.setYLogoLight(requested)).thenAnswer((_) async {
            current = makeSnapshot(readback);
          });
        } else {
          when(() => repo.setIoPortLight(requested)).thenAnswer((_) async {
            current = makeSnapshot(readback);
          });
        }

        final bloc = LightingBloc(
          repository: repo,
          pollInterval: const Duration(days: 1),
        );
        addTearDown(bloc.close);
        bloc.add(const LightingStarted());
        await bloc.stream.firstWhere((s) => !s.isLoading);

        bloc.add(
          isYLogo
              ? YLogoLightSetRequested(requested)
              : IoPortLightSetRequested(requested),
        );
        final settled = await bloc.stream.firstWhere((s) => !s.isApplying);

        final actual = isYLogo
            ? settled.yLogoLightEnabled
            : settled.ioPortLightEnabled;
        expect(actual, readback);
        if (expectedError == null) {
          expect(settled.errorMessage, isNull);
          expect(
            settled.noticeMessage,
            '${isYLogo ? 'Y-logo light' : 'IO-port light'} '
            '${requested ? 'enabled' : 'disabled'}.',
          );
        } else {
          expect(settled.errorMessage?.message, expectedError);
          expect(settled.noticeMessage, isNull);
        }
      });
    }

    test('IO-port write failure surfaces error without notice', () async {
      when(() => repo.loadSnapshot()).thenAnswer(
        (_) async => const LightingSnapshot(
          whiteKeyboardBacklightEnabled: null,
          whiteKeyboardBacklightSupported: false,
          yLogoLightEnabled: null,
          yLogoLightSupported: false,
          ioPortLightEnabled: false,
          ioPortLightSupported: true,
        ),
      );
      when(() => repo.setIoPortLight(true)).thenThrow(
        const LightingRepositoryException(
          'Failed to set IO-port light to on.',
          kind: AppFailureKind.commandFailed,
        ),
      );

      final bloc = LightingBloc(
        repository: repo,
        pollInterval: const Duration(days: 1),
      );
      addTearDown(bloc.close);
      bloc.add(const LightingStarted());
      await bloc.stream.firstWhere((s) => !s.isLoading);

      bloc.add(const IoPortLightSetRequested(true));
      final settled = await bloc.stream.firstWhere((s) => !s.isApplying);

      expect(settled.ioPortLightEnabled, isFalse);
      expect(
        settled.errorMessage?.message,
        'Failed to set IO-port light to on.',
      );
      expect(settled.errorMessage?.kind, AppFailureKind.commandFailed);
      expect(settled.noticeMessage, isNull);
    });
  });
}
