import 'package:riverbloc/riverbloc.dart';

import '../../../core/models/app_failure.dart';
import '../../../core/providers/window_polling.dart';
import '../repository/dashboard_repository.dart';
import 'dashboard_event.dart';
import 'dashboard_state.dart';

class DashboardBloc extends Bloc<DashboardEvent, DashboardState> {
  DashboardBloc({
    required this._repository,
    this._polling = const PollingSchedule(),
    this._pollInterval = const Duration(seconds: 3),
  }) : super(DashboardState.initial()) {
    on<DashboardStarted>(_onStarted);
    on<DashboardRefreshRequested>(_onRefreshRequested);
    on<DashboardTicked>(_onTicked);
    on<DashboardPowerModeSetRequested>(_onPowerModeSetRequested);
    on<DashboardHybridModeSetRequested>(_onHybridModeSetRequested);
    on<DashboardOverdriveModeSetRequested>(_onOverdriveModeSetRequested);
    on<DashboardApplyContextFanPresetRequested>(
      _onApplyContextFanPresetRequested,
    );
  }

  final DashboardRepository _repository;
  final Duration _pollInterval;

  final PollingSchedule _polling;
  // Set by _onStarted. Calling it stops our timer and removes its window
  // visibility listener. It stays null if the Bloc closes before subscribing.
  void Function()? _stopPolling;
  bool _started = false;
  bool _refreshInFlight = false;

  Future<void> _onStarted(
    DashboardStarted event,
    Emitter<DashboardState> emit,
  ) async {
    if (_started) {
      return;
    }

    _started = true;
    if (_polling.isEnabled) await _loadStatus(emit, showLoading: true);

    if (isClosed || emit.isDone) {
      return;
    }

    _stopPolling = _polling.every(_pollInterval, () {
      if (!isClosed) {
        add(const DashboardTicked());
      }
    });
  }

  Future<void> _onRefreshRequested(
    DashboardRefreshRequested event,
    Emitter<DashboardState> emit,
  ) async {
    await _loadStatus(emit, showLoading: true);
  }

  Future<void> _onTicked(
    DashboardTicked event,
    Emitter<DashboardState> emit,
  ) async {
    if (!_polling.isEnabled) return;
    if (state.isApplying) {
      return;
    }
    await _loadStatus(emit, showLoading: false);
  }

  Future<void> _onPowerModeSetRequested(
    DashboardPowerModeSetRequested event,
    Emitter<DashboardState> emit,
  ) async {
    await _apply(
      emit,
      action: () => _repository.setPowerMode(event.mode),
      successMessage: 'Power mode set to "${event.mode}".',
    );
  }

  Future<void> _onHybridModeSetRequested(
    DashboardHybridModeSetRequested event,
    Emitter<DashboardState> emit,
  ) async {
    await _apply(
      emit,
      action: () => _repository.setHybridMode(event.enabled),
      successMessage: 'Hybrid mode ${event.enabled ? 'enabled' : 'disabled'}.',
    );
  }

  Future<void> _onApplyContextFanPresetRequested(
    DashboardApplyContextFanPresetRequested event,
    Emitter<DashboardState> emit,
  ) async {
    await _apply(
      emit,
      action: _repository.applyContextFanPreset,
      successMessage: 'Applied current context fan preset.',
    );
  }

  Future<void> _onOverdriveModeSetRequested(
    DashboardOverdriveModeSetRequested event,
    Emitter<DashboardState> emit,
  ) async {
    await _apply(
      emit,
      action: () => _repository.setOverdriveMode(event.enabled),
      successMessage: 'Overdrive ${event.enabled ? 'enabled' : 'disabled'}.',
    );
  }

  Future<void> _loadStatus(
    Emitter<DashboardState> emit, {
    required bool showLoading,
  }) async {
    if (_refreshInFlight) {
      return;
    }

    _refreshInFlight = true;

    if (showLoading) {
      if (isClosed || emit.isDone) {
        _refreshInFlight = false;
        return;
      }

      emit(
        state.copyWith(
          isLoading: true,
          errorMessage: null,
          noticeMessage: null,
        ),
      );
    }

    try {
      final snapshot = await _repository.loadSnapshot();
      if (isClosed || emit.isDone) {
        return;
      }

      emit(
        state.copyWith(
          snapshot: snapshot,
          isLoading: false,
          hasInitialized: true,
          errorMessage: null,
        ),
      );
    } catch (error) {
      if (isClosed || emit.isDone) {
        return;
      }

      emit(
        state.copyWith(
          isLoading: false,
          hasInitialized: true,
          errorMessage: AppFailure.from(
            error,
            message: 'Failed to load dashboard state: $error',
          ),
        ),
      );
    } finally {
      _refreshInFlight = false;
    }
  }

  Future<void> _apply(
    Emitter<DashboardState> emit, {
    required Future<void> Function() action,
    required String successMessage,
  }) async {
    if (state.isApplying) {
      return;
    }

    if (isClosed || emit.isDone) {
      return;
    }

    emit(
      state.copyWith(isApplying: true, errorMessage: null, noticeMessage: null),
    );

    try {
      await action();
      if (isClosed || emit.isDone) {
        return;
      }

      await _loadStatus(emit, showLoading: false);
      if (isClosed || emit.isDone) {
        return;
      }

      emit(state.copyWith(isApplying: false, noticeMessage: successMessage));
    } catch (error) {
      if (isClosed || emit.isDone) {
        return;
      }

      emit(state.copyWith(isApplying: false, errorMessage: error));
    }
  }

  @override
  Future<void> close() {
    _stopPolling?.call();
    return super.close();
  }
}
