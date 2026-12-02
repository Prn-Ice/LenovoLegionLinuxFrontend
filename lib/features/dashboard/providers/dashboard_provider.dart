import 'package:riverbloc/riverbloc.dart';

import '../../../core/providers/system_services_provider.dart';
import '../../../core/providers/window_polling.dart';
import '../bloc/dashboard_bloc.dart';
import '../bloc/dashboard_event.dart';
import '../bloc/dashboard_state.dart';
import '../repository/dashboard_repository.dart';

final dashboardRepositoryProvider = Provider<DashboardRepository>((ref) {
  final sysfsService = ref.watch(legionSysfsServiceProvider);
  final bridgeService = ref.watch(legionBridgeServiceProvider);
  final powerProfileService = ref.watch(powerProfileServiceProvider);
  return DashboardRepository(
    sysfsService: sysfsService,
    bridgeService: bridgeService,
    powerProfileService: powerProfileService,
  );
});

final dashboardBlocProvider =
    BlocProvider.autoDispose<DashboardBloc, DashboardState>((ref) {
      final repository = ref.watch(dashboardRepositoryProvider);
      return DashboardBloc(
        polling: ref.watch(windowPollingProvider),
        repository: repository,
      )..add(const DashboardStarted());
    });
