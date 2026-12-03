import 'package:riverbloc/riverbloc.dart';

import '../../../core/providers/window_polling.dart';
import '../../../core/services/cpu_activity_service.dart';

final cpuActivityProvider =
    BlocProvider.autoDispose<CpuActivityCubit, AsyncValue<CpuActivity>>(
      (ref) => CpuActivityCubit(
        CpuActivityService(),
        polling: ref.watch(windowPollingProvider),
      )..refresh(),
    );

class CpuActivityCubit extends Cubit<AsyncValue<CpuActivity>> {
  CpuActivityCubit(this._service, {this._polling = const PollingSchedule()})
    : super(const AsyncLoading());

  final CpuActivityService _service;
  final PollingSchedule _polling;
  void Function()? _stopPolling;
  bool _reading = false;

  Future<void> refresh() async {
    if (isClosed) return;
    _stopPolling ??= _polling.every(const Duration(seconds: 3), refresh);
    if (_reading || !_polling.isEnabled) return;
    _reading = true;
    try {
      final activity = await _service.sample();
      if (!isClosed) {
        emit(activity == null ? const AsyncLoading() : AsyncData(activity));
      }
    } catch (error, stack) {
      if (!isClosed) emit(AsyncError(error, stack));
    } finally {
      _reading = false;
    }
  }

  @override
  Future<void> close() {
    _stopPolling?.call();
    return super.close();
  }
}
