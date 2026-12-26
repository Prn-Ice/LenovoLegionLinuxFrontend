import 'package:flutter_test/flutter_test.dart';
import 'package:legion_frontend/features/dashboard/bloc/dashboard_bloc.dart';
import 'package:legion_frontend/features/dashboard/bloc/dashboard_event.dart';
import 'package:legion_frontend/features/dashboard/models/dashboard_snapshot.dart';
import 'package:legion_frontend/features/dashboard/models/device_identity_snapshot.dart';
import 'package:legion_frontend/features/dashboard/models/system_status.dart';
import 'package:legion_frontend/features/dashboard/repository/dashboard_repository.dart';
import 'package:mocktail/mocktail.dart';

class _MockDashboardRepository extends Mock implements DashboardRepository {}

DashboardSnapshot _snapshot({
  String? powerProfile = 'balanced',
  bool? hybridModeEnabled = false,
  bool? overdriveEnabled = false,
}) => DashboardSnapshot(
  status: SystemStatus(updatedAt: DateTime(2026), powerProfile: powerProfile),
  availablePowerModes: const ['low-power', 'balanced', 'performance'],
  hybridModeEnabled: hybridModeEnabled,
  overdriveEnabled: overdriveEnabled,
  onPowerSupply: true,
  recommendedFanPreset: null,
  deviceIdentity: DeviceIdentitySnapshot.initial(),
);

void main() {
  late _MockDashboardRepository repo;

  setUp(() => repo = _MockDashboardRepository());

  group('DashboardBloc power mode readback confirmation', () {
    for (final (label, requested, readback, expectedError) in [
      ('confirms alias match (low-power vs quiet)', 'low-power', 'quiet', null),
      (
        'reports unchanged mode when hardware stays balanced',
        'performance',
        'balanced',
        'Could not confirm switching power mode to Performance. '
            'Hardware still reports Balanced. Check the current power mode '
            'before retrying.',
      ),
      (
        'reports unavailable mode when readback is null',
        'performance',
        null,
        'Could not confirm switching power mode to Performance. '
            'The current power mode is unavailable. Refresh readings before '
            'retrying.',
      ),
    ]) {
      test(label, () async {
        var current = _snapshot(powerProfile: 'balanced');
        when(repo.loadSnapshot).thenAnswer((_) async => current);
        when(() => repo.setPowerMode(requested)).thenAnswer((_) async {
          current = _snapshot(powerProfile: readback);
        });

        final bloc = DashboardBloc(
          repository: repo,
          pollInterval: const Duration(days: 1),
        );
        addTearDown(bloc.close);
        bloc.add(const DashboardStarted());
        await bloc.stream.firstWhere((s) => s.hasInitialized && !s.isLoading);

        bloc.add(DashboardPowerModeSetRequested(requested));
        final settled = await bloc.stream.firstWhere((s) => !s.isApplying);

        expect(settled.snapshot.status.powerProfile, readback);
        if (expectedError == null) {
          expect(settled.errorMessage, isNull);
          expect(settled.noticeMessage, 'Power mode set to "$requested".');
        } else {
          expect(settled.errorMessage?.message, expectedError);
          expect(settled.noticeMessage, isNull);
        }
      });
    }
  });

  group('DashboardBloc toggle readback confirmation', () {
    test('hybrid mode confirms match and rejects unchanged/null', () async {
      var current = _snapshot(hybridModeEnabled: false);
      when(repo.loadSnapshot).thenAnswer((_) async => current);
      when(() => repo.setHybridMode(true)).thenAnswer((_) async {
        current = _snapshot(hybridModeEnabled: true);
      });

      final bloc = DashboardBloc(
        repository: repo,
        pollInterval: const Duration(days: 1),
      );
      addTearDown(bloc.close);
      bloc.add(const DashboardStarted());
      await bloc.stream.firstWhere((s) => s.hasInitialized && !s.isLoading);

      bloc.add(const DashboardHybridModeSetRequested(true));
      var settled = await bloc.stream.firstWhere((s) => !s.isApplying);
      expect(settled.errorMessage, isNull);
      expect(settled.noticeMessage, 'Hybrid mode enabled.');

      when(() => repo.setHybridMode(false)).thenAnswer((_) async {
        current = _snapshot(hybridModeEnabled: true);
      });
      bloc.add(const DashboardHybridModeSetRequested(false));
      settled = await bloc.stream.firstWhere((s) => !s.isApplying);
      expect(
        settled.errorMessage?.message,
        'Could not confirm disabling Hybrid mode. Hardware still reports it as on. '
        'Check the current setting before retrying.',
      );
      expect(settled.noticeMessage, isNull);
    });

    test('overdrive rejects unavailable readback without notice', () async {
      var current = _snapshot(overdriveEnabled: false);
      when(repo.loadSnapshot).thenAnswer((_) async => current);
      when(() => repo.setOverdriveMode(true)).thenAnswer((_) async {
        current = _snapshot(overdriveEnabled: null);
      });

      final bloc = DashboardBloc(
        repository: repo,
        pollInterval: const Duration(days: 1),
      );
      addTearDown(bloc.close);
      bloc.add(const DashboardStarted());
      await bloc.stream.firstWhere((s) => s.hasInitialized && !s.isLoading);

      bloc.add(const DashboardOverdriveModeSetRequested(true));
      final settled = await bloc.stream.firstWhere((s) => !s.isApplying);
      expect(
        settled.errorMessage?.message,
        'Could not confirm enabling Overdrive. The hardware setting is unavailable. '
        'Check the current setting before retrying.',
      );
      expect(settled.noticeMessage, isNull);
    });

    test('failed post-write reload surfaces reload error without notice', () async {
      var shouldFail = false;
      when(repo.loadSnapshot).thenAnswer((_) async {
        if (shouldFail) throw StateError('reload boom');
        return _snapshot(overdriveEnabled: false);
      });
      when(() => repo.setOverdriveMode(true)).thenAnswer((_) async {
        shouldFail = true;
      });

      final bloc = DashboardBloc(
        repository: repo,
        pollInterval: const Duration(days: 1),
      );
      addTearDown(bloc.close);
      bloc.add(const DashboardStarted());
      await bloc.stream.firstWhere((s) => s.hasInitialized && !s.isLoading);

      bloc.add(const DashboardOverdriveModeSetRequested(true));
      final settled = await bloc.stream.firstWhere((s) => !s.isApplying);
      expect(settled.errorMessage?.message, contains('reload boom'));
      expect(settled.noticeMessage, isNull);
    });
  });
}
