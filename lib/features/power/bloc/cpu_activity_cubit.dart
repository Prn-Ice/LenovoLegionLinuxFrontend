import 'dart:async';

import 'package:riverbloc/riverbloc.dart';

import '../../../core/providers/window_polling.dart';
import '../../../core/services/cpu_activity_service.dart';

final cpuActivityProvider =
    BlocProvider.autoDispose<CpuActivityCubit, AsyncValue<CpuActivity>>((ref) {
      final service = CpuActivityService();
      ref.onDispose(service.close);
      return CpuActivityCubit(
        service,
        polling: ref.watch(windowPollingProvider),
        initiallyExpanded: false,
      )..refresh();
    });

class CpuActivityCubit extends Cubit<AsyncValue<CpuActivity>> {
  CpuActivityCubit(
    this._service, {
    this._polling = const PollingSchedule(),
    this.expandedInterval = const Duration(seconds: 3),
    this.collapsedInterval = const Duration(seconds: 6),
    bool initiallyExpanded = true,
  }) : _expanded = initiallyExpanded,
       super(const AsyncLoading());

  final CpuActivityService _service;
  final PollingSchedule _polling;
  final Duration expandedInterval;
  final Duration collapsedInterval;
  void Function()? _stopPolling;
  bool _reading = false;
  bool _expanded;

  Duration get _currentInterval =>
      _expanded ? expandedInterval : collapsedInterval;

  /// Adjusts polling cadence when the CPU activity card expands or collapses.
  void setExpanded(bool expanded) {
    if (isClosed || _expanded == expanded) return;
    _expanded = expanded;
    if (_stopPolling != null) {
      _stopPolling!();
      _stopPolling = _polling.every(_currentInterval, refresh);
    }
    if (expanded && !_reading && _polling.isEnabled) {
      unawaited(refresh());
    }
  }

  Future<void> refresh() async {
    if (isClosed) return;
    _stopPolling ??= _polling.every(_currentInterval, refresh);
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
