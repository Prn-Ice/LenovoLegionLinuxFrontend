import 'package:bloc_test/bloc_test.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:legion_frontend/features/display/bloc/display_bloc.dart';
import 'package:legion_frontend/features/display/bloc/display_event.dart';
import 'package:legion_frontend/features/display/bloc/display_state.dart';
import 'package:legion_frontend/features/display/models/display_snapshot.dart';
import 'package:legion_frontend/features/display/repository/display_repository.dart';

class MockDisplayRepository extends Mock implements DisplayRepository {}

void main() {
  late MockDisplayRepository repo;

  setUp(() => repo = MockDisplayRepository());

  final snapshot = DisplaySnapshot(
    overdriveEnabled: false,
    overdriveSupported: true,
    xrandrOutputName: 'eDP-1',
    availableRefreshRates: const [60.0, 165.0],
    currentRefreshRate: 165.0,
  );

  blocTest<DisplayBloc, DisplayState>(
    'emits loaded snapshot on DisplayStarted',
    build: () {
      when(() => repo.loadSnapshot()).thenAnswer((_) async => snapshot);
      return DisplayBloc(
        repository: repo,
        pollInterval: const Duration(seconds: 60),
      );
    },
    act: (bloc) => bloc.add(const DisplayStarted()),
    wait: const Duration(milliseconds: 100),
    expect: () => [
      isA<DisplayState>().having((s) => s.isLoading, 'isLoading', true),
      DisplayState(
        overdriveEnabled: false,
        overdriveSupported: true,
        xrandrOutputName: 'eDP-1',
        availableRefreshRates: const [60.0, 165.0],
        currentRefreshRate: 165.0,
        isLoading: false,
      ),
    ],
  );

  group('display write readback confirmation', () {
    for (final (label, readback, expectedError) in [
      ('overdrive confirms enable', true, null),
      (
        'overdrive reports unchanged value',
        false,
        'Could not confirm enabling Overdrive. Hardware still reports it as off. '
            'Check the current setting before retrying.',
      ),
      (
        'overdrive reports unavailable value',
        null,
        'Could not confirm enabling Overdrive. The hardware setting is unavailable. '
            'Check the current setting before retrying.',
      ),
    ]) {
      test(label, () async {
        DisplaySnapshot makeSnapshot(bool? enabled) => DisplaySnapshot(
          overdriveEnabled: enabled,
          overdriveSupported: true,
          xrandrOutputName: 'eDP-1',
          availableRefreshRates: const [60.0, 165.0],
          currentRefreshRate: 165.0,
        );
        var current = makeSnapshot(false);
        when(() => repo.loadSnapshot()).thenAnswer((_) async => current);
        when(() => repo.setOverdriveMode(true)).thenAnswer((_) async {
          current = makeSnapshot(readback);
        });

        final bloc = DisplayBloc(
          repository: repo,
          pollInterval: const Duration(seconds: 60),
        );
        addTearDown(bloc.close);
        bloc.add(const DisplayStarted());
        await bloc.stream.firstWhere((s) => !s.isLoading);

        bloc.add(const OverdriveModeSetRequested(true));
        final settled = await bloc.stream.firstWhere((s) => !s.isApplying);

        expect(settled.overdriveEnabled, readback);
        if (expectedError == null) {
          expect(settled.errorMessage, isNull);
          expect(settled.noticeMessage, 'Overdrive updated.');
        } else {
          expect(settled.errorMessage?.message, expectedError);
          expect(settled.noticeMessage, isNull);
        }
      });
    }

    for (final (label, readback, expectedError) in [
      ('refresh rate confirms within rounding tolerance', 60.02, null),
      (
        'refresh rate reports unchanged value',
        165.0,
        'Could not confirm setting refresh rate to 60 Hz. '
            'The display still reports 165 Hz. Check the display settings '
            'before retrying.',
      ),
      (
        'refresh rate reports unavailable value',
        null,
        'Could not confirm setting refresh rate to 60 Hz. '
            'The current refresh rate is unavailable. Refresh display settings '
            'before retrying.',
      ),
    ]) {
      test(label, () async {
        DisplaySnapshot makeSnapshot(double? rate) => DisplaySnapshot(
          overdriveEnabled: false,
          overdriveSupported: true,
          xrandrOutputName: 'eDP-1',
          availableRefreshRates: const [60.0, 165.0],
          currentRefreshRate: rate,
        );
        var current = makeSnapshot(165.0);
        when(() => repo.loadSnapshot()).thenAnswer((_) async => current);
        when(() => repo.setRefreshRate('eDP-1', 60.0)).thenAnswer((_) async {
          current = makeSnapshot(readback);
        });

        final bloc = DisplayBloc(
          repository: repo,
          pollInterval: const Duration(seconds: 60),
        );
        addTearDown(bloc.close);
        bloc.add(const DisplayStarted());
        await bloc.stream.firstWhere((s) => !s.isLoading);

        bloc.add(const RefreshRateSetRequested(60.0));
        final settled = await bloc.stream.firstWhere((s) => !s.isApplying);

        expect(settled.currentRefreshRate, readback);
        if (expectedError == null) {
          expect(settled.errorMessage, isNull);
          expect(settled.noticeMessage, 'Refresh rate set to 60 Hz.');
        } else {
          expect(settled.errorMessage?.message, expectedError);
          expect(settled.noticeMessage, isNull);
        }
      });
    }

    test('write failure surfaces error without notice', () async {
      when(() => repo.loadSnapshot()).thenAnswer((_) async => snapshot);
      when(() => repo.setRefreshRate('eDP-1', 60.0))
          .thenThrow(Exception('xrandr failed'));

      final bloc = DisplayBloc(
        repository: repo,
        pollInterval: const Duration(seconds: 60),
      );
      addTearDown(bloc.close);
      bloc.add(const DisplayStarted());
      await bloc.stream.firstWhere((s) => !s.isLoading);

      bloc.add(const RefreshRateSetRequested(60.0));
      final settled = await bloc.stream.firstWhere((s) => !s.isApplying);
      expect(settled.errorMessage?.message, contains('xrandr failed'));
      expect(settled.noticeMessage, isNull);
    });
  });
}
