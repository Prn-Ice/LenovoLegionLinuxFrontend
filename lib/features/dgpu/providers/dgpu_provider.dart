import 'package:riverbloc/riverbloc.dart';

import '../../../core/providers/system_services_provider.dart';
import '../../../core/providers/window_polling.dart';
import '../bloc/dgpu_bloc.dart';
import '../bloc/dgpu_event.dart';
import '../bloc/dgpu_state.dart';
import '../repository/dgpu_repository.dart';

final dgpuRepositoryProvider = Provider<DgpuRepository>((ref) {
  final bridgeService = ref.watch(legionBridgeServiceProvider);
  final sysfsService = ref.watch(legionSysfsServiceProvider);
  return DgpuRepository(
    bridgeService: bridgeService,
    sysfsService: sysfsService,
  );
});

final dgpuBlocProvider = BlocProvider.autoDispose<DgpuBloc, DgpuState>((ref) {
  final repository = ref.watch(dgpuRepositoryProvider);
  return DgpuBloc(
    polling: ref.watch(windowPollingProvider),
    repository: repository,
  )..add(const DgpuStarted());
});
