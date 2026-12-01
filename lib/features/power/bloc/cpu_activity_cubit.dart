import 'dart:async';

import 'package:riverbloc/riverbloc.dart';

import '../../../core/services/cpu_activity_service.dart';

final cpuActivityProvider =
    BlocProvider.autoDispose<CpuActivityCubit, AsyncValue<CpuActivity>>(
      (ref) => CpuActivityCubit(CpuActivityService())..refresh(),
    );

class CpuActivityCubit extends Cubit<AsyncValue<CpuActivity>> {
  CpuActivityCubit(this._service) : super(const AsyncLoading());

  final CpuActivityService _service;
  Timer? _timer;
  bool _reading = false;

  Future<void> refresh() async {
    if (_reading || isClosed) return;
    _reading = true;
    _timer?.cancel();
    try {
      final activity = await _service.sample();
      if (!isClosed) {
        emit(activity == null ? const AsyncLoading() : AsyncData(activity));
      }
    } catch (error, stack) {
      if (!isClosed) emit(AsyncError(error, stack));
    } finally {
      _reading = false;
      if (!isClosed) _timer = Timer(const Duration(seconds: 3), refresh);
    }
  }

  @override
  Future<void> close() {
    _timer?.cancel();
    return super.close();
  }
}
