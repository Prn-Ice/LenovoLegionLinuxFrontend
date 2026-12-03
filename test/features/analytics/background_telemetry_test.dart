import 'package:flutter_test/flutter_test.dart';
import 'package:legion_frontend/core/providers/window_polling.dart';
import 'package:legion_frontend/features/analytics/bloc/analytics_event.dart';
import 'package:legion_frontend/features/analytics/models/sensor_record.dart';
import 'package:legion_frontend/features/analytics/providers/analytics_provider.dart';
import 'package:legion_frontend/features/analytics/repository/analytics_repository.dart';
import 'package:legion_frontend/features/settings/bloc/settings_event.dart';
import 'package:legion_frontend/features/settings/providers/settings_provider.dart';
import 'package:mocktail/mocktail.dart';
import 'package:riverbloc/riverbloc.dart';

class _History extends Mock implements AnalyticsRepository {}

void main() {
  testWidgets('only opted-in history samples with the window hidden', (
    tester,
  ) async {
    final history = _History();
    var samples = 0;
    when(history.pruneOldRecords).thenAnswer((_) async {});
    when(() => history.readHistory(since: any(named: 'since'))).thenReturn([]);
    when(history.recordReading).thenAnswer((_) async {
      samples++;
      return SensorRecord(
        timestamp: DateTime.now(),
        fan1Rpm: 2300,
        cpuTempC: 45,
      );
    });
    final container = ProviderContainer(
      overrides: [analyticsRepositoryProvider.overrideWithValue(history)],
    );
    addTearDown(container.dispose);
    final window = container.read(windowVisibleProvider.notifier);
    window.setVisible(false);
    container.listen(telemetryPollingProvider, (_, _) {});
    final screen = container.listen(windowPollingProvider, (_, _) {});
    var screenReads = 0;
    final stop = screen.read().every(
      const Duration(seconds: 2),
      () => screenReads++,
    );
    addTearDown(stop);
    final recorder = container.read(analyticsBlocProvider.bloc);
    recorder.add(const AnalyticsStarted());
    await tester.pump(Duration.zero);
    await tester.pump(const Duration(minutes: 1));
    expect((samples, screenReads), (0, 0));

    final settings = container.read(settingsBlocProvider.bloc);
    settings.add(const BackgroundTelemetryChanged(true));
    await tester.pump(Duration.zero);
    expect(samples, 1);
    await tester.pump(const Duration(seconds: 30));
    expect((samples, screenReads), (2, 0));

    settings.add(const BackgroundTelemetryChanged(false));
    await tester.pump(Duration.zero);
    await tester.pump(const Duration(minutes: 1));
    expect((samples, screenReads), (2, 0));

    window.setVisible(true);
    await tester.pump(Duration.zero);
    expect((samples, screenReads), (3, 1));
    window.setVisible(false);
    await tester.pump(Duration.zero);
    await tester.pump(const Duration(minutes: 1));
    expect((samples, screenReads), (3, 1));
  });
}
