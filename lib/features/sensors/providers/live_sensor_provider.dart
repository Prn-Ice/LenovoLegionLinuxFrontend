import 'package:riverbloc/riverbloc.dart';

import '../../../core/providers/system_services_provider.dart';
import '../../../core/providers/window_polling.dart';
import '../../navigation/models/app_section.dart';
import '../../navigation/providers/navigation_provider.dart';
import '../bloc/live_sensor_bloc.dart';
import '../bloc/live_sensor_event.dart';
import '../bloc/live_sensor_state.dart';
import '../models/live_sensor_scope.dart';
import '../repository/live_sensor_repository.dart';

LiveSensorScope _scopeForSection(AppSection section) => switch (section) {
  AppSection.power => LiveSensorScope.cpuPower,
  AppSection.fans => LiveSensorScope.fans,
  AppSection.dgpu => LiveSensorScope.gpu,
  _ => LiveSensorScope.full,
};

final liveSensorRepositoryProvider = Provider<LiveSensorRepository>((ref) {
  return LiveSensorRepository(
    sysfsService: ref.watch(legionSysfsServiceProvider),
    nvidiaSmiService: ref.watch(nvidiaSmiServiceProvider),
    igpuSysfsService: ref.watch(igpuSysfsServiceProvider),
    packagePowerTelemetryClient: ref.watch(packagePowerTelemetryClientProvider),
  );
});

final liveSensorBlocProvider =
    BlocProvider.autoDispose<LiveSensorBloc, LiveSensorState>((ref) {
      final bloc = LiveSensorBloc(
        polling: ref.watch(windowPollingProvider),
        repository: ref.watch(liveSensorRepositoryProvider),
      );
      ref.listen(
        navigationBlocProvider.select((s) => _scopeForSection(s.section)),
        (_, scope) {
          if (!bloc.isClosed) bloc.add(LiveSensorStarted(scope: scope));
        },
        fireImmediately: true,
      );
      return bloc;
    });
