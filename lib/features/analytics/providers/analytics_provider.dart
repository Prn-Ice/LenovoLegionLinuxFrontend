import 'package:riverbloc/riverbloc.dart';

import '../../../core/providers/system_services_provider.dart';
import '../../../core/providers/window_polling.dart';
import '../../settings/providers/settings_provider.dart';
import '../bloc/analytics_bloc.dart';
import '../bloc/analytics_state.dart';
import '../repository/analytics_repository.dart';

final analyticsRepositoryProvider = Provider<AnalyticsRepository>((ref) {
  return AnalyticsRepository(
    sysfsService: ref.watch(legionSysfsServiceProvider),
    nvidiaSmiService: ref.watch(nvidiaSmiServiceProvider),
    igpuSysfsService: ref.watch(igpuSysfsServiceProvider),
    box: ref.watch(sensorRecordBoxProvider),
  );
});

final _recordingAllowedProvider = Provider<bool>((ref) {
  return ref.watch(windowVisibleProvider) ||
      ref.watch(settingsBlocProvider.select((s) => s.backgroundTelemetry));
});

final telemetryPollingProvider = Provider(
  (ref) => PollingSchedule.whileEnabled(ref, _recordingAllowedProvider),
);

final analyticsBlocProvider = BlocProvider<AnalyticsBloc, AnalyticsState>((
  ref,
) {
  return AnalyticsBloc(
    repository: ref.watch(analyticsRepositoryProvider),
    polling: ref.watch(telemetryPollingProvider),
  );
});
