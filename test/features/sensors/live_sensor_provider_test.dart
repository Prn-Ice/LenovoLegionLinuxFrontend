import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:legion_frontend/features/navigation/bloc/navigation_event.dart';
import 'package:legion_frontend/features/navigation/models/app_section.dart';
import 'package:legion_frontend/features/navigation/providers/navigation_provider.dart';
import 'package:legion_frontend/features/sensors/models/live_sensor_scope.dart';
import 'package:legion_frontend/features/sensors/models/live_sensor_snapshot.dart';
import 'package:legion_frontend/features/sensors/providers/live_sensor_provider.dart';
import 'package:legion_frontend/features/sensors/repository/live_sensor_repository.dart';
import 'package:mocktail/mocktail.dart';
import 'package:riverbloc/riverbloc.dart';

class _MockLiveSensorRepository extends Mock implements LiveSensorRepository {}

void main() {
  setUpAll(() => registerFallbackValue(LiveSensorScope.full));

  for (final fails in [false, true]) {
    testWidgets(
      'disposal during initial load prevents polling after ${fails ? 'failure' : 'success'}',
      (tester) async {
        final repository = _MockLiveSensorRepository();
        final load = Completer<LiveSensorSnapshot>();
        when(
          () => repository.loadSnapshot(
            baseline: any(named: 'baseline'),
            onReading: any(named: 'onReading'),
            scope: any(named: 'scope'),
          ),
        ).thenAnswer((_) => load.future);
        final container = ProviderContainer(
          overrides: [
            liveSensorRepositoryProvider.overrideWithValue(repository),
          ],
        );
        container.listen(liveSensorBlocProvider, (_, _) {});
        final bloc = container.read(liveSensorBlocProvider.bloc);

        await tester.pump();
        verify(
          () => repository.loadSnapshot(
            baseline: any(named: 'baseline'),
            onReading: any(named: 'onReading'),
            scope: LiveSensorScope.full,
          ),
        ).called(1);
        expect(bloc.state.isLoading, isTrue);

        container.dispose();
        await tester.pump();
        expect(bloc.isClosed, isTrue);

        if (fails) {
          load.completeError(StateError('sensor read failed'));
        } else {
          load.complete(LiveSensorSnapshot.initial());
        }
        await tester.pump();
        // Advance beyond several production polling intervals without sleeping.
        await tester.pump(const Duration(seconds: 6));

        verifyNever(
          () => repository.loadSnapshot(
            baseline: any(named: 'baseline'),
            onReading: any(named: 'onReading'),
            scope: any(named: 'scope'),
          ),
        );
        expect(tester.takeException(), isNull);
      },
    );
  }

  testWidgets('starts with the active section scope and switches on navigation', (
    tester,
  ) async {
    final repository = _MockLiveSensorRepository();
    when(
      () => repository.loadSnapshot(
        baseline: any(named: 'baseline'),
        onReading: any(named: 'onReading'),
        scope: any(named: 'scope'),
      ),
    ).thenAnswer((_) async => LiveSensorSnapshot.initial());

    final container = ProviderContainer(
      overrides: [liveSensorRepositoryProvider.overrideWithValue(repository)],
    );
    addTearDown(container.dispose);

    container
        .read(navigationBlocProvider.bloc)
        .add(const NavigationSectionSelected(AppSection.power));
    await tester.pump();

    container.listen(liveSensorBlocProvider, (_, _) {});
    await tester.pump();
    verify(
      () => repository.loadSnapshot(
        baseline: any(named: 'baseline'),
        onReading: any(named: 'onReading'),
        scope: LiveSensorScope.cpuPower,
      ),
    ).called(1);

    container
        .read(navigationBlocProvider.bloc)
        .add(const NavigationSectionSelected(AppSection.fans));
    await tester.pump();
    verify(
      () => repository.loadSnapshot(
        baseline: any(named: 'baseline'),
        onReading: any(named: 'onReading'),
        scope: LiveSensorScope.fans,
      ),
    ).called(1);
  });
}
