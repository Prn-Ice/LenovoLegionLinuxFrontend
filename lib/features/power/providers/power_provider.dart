import 'package:riverbloc/riverbloc.dart';

import '../../../core/providers/system_services_provider.dart';
import '../../../core/providers/window_polling.dart';
import '../bloc/power_bloc.dart';
import '../bloc/power_event.dart';
import '../bloc/power_state.dart';
import '../repository/power_repository.dart';

final powerRepositoryProvider = Provider<PowerRepository>((ref) {
  final sysfsService = ref.watch(legionSysfsServiceProvider);
  final bridgeService = ref.watch(legionBridgeServiceProvider);
  final powerProfileService = ref.watch(powerProfileServiceProvider);

  return PowerRepository(
    sysfsService: sysfsService,
    bridgeService: bridgeService,
    powerProfileService: powerProfileService,
  );
});

final powerBlocProvider = BlocProvider.autoDispose<PowerBloc, PowerState>((
  ref,
) {
  final repository = ref.watch(powerRepositoryProvider);
  return PowerBloc(
    polling: ref.watch(windowPollingProvider),
    repository: repository,
  )..add(const PowerStarted());
});
