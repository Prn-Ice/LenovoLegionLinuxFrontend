import 'package:riverbloc/riverbloc.dart';

import '../../../core/providers/system_services_provider.dart';
import '../../../core/providers/window_polling.dart';
import '../bloc/live_sensor_bloc.dart';
import '../bloc/live_sensor_state.dart';
import '../repository/live_sensor_repository.dart';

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
      return LiveSensorBloc(
        polling: ref.watch(windowPollingProvider),
        repository: ref.watch(liveSensorRepositoryProvider),
      );
    });
