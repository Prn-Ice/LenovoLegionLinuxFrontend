import 'package:riverbloc/riverbloc.dart';

import '../../../core/models/app_failure.dart';
import '../../../core/providers/window_polling.dart';
import '../repository/power_repository.dart';
import 'power_event.dart';
import 'power_state.dart';

enum _OverclockTarget {
  cpu('CPU'),
  gpu('GPU');

  const _OverclockTarget(this.label);

  final String label;
}

class PowerBloc extends Bloc<PowerEvent, PowerState> {
  PowerBloc({
    required this._repository,
    this._polling = const PollingSchedule(),
    this._pollInterval = const Duration(seconds: 5),
  }) : super(PowerState.initial()) {
    on<PowerEvent>(
      (event, emit) async {
        if (_closing) return;
        switch (event) {
          case PowerStarted():
            await _onStarted(event, emit);
          case PowerRefreshRequested():
            await _onRefreshRequested(event, emit);
          case PowerTicked():
            try {
              await _onTicked(event, emit);
            } finally {
              _tickPending = false;
            }
          case PowerModeSetRequested():
            await _onModeSetRequested(event, emit);
          case PowerLimitSetRequested():
            await _onLimitSetRequested(event, emit);
          case PowerLimitsApplyRequested():
            await _onLimitsApplyRequested(event, emit);
          case CpuOverclockSetRequested():
            await _setOverclock(_OverclockTarget.cpu, event.enabled, emit);
          case GpuOverclockSetRequested():
            await _setOverclock(_OverclockTarget.gpu, event.enabled, emit);
        }
      },
      // One queue orders polling, writes, and each write's readback.
      transformer: (events, mapper) => events.asyncExpand(mapper),
    );
  }

  final PowerRepository _repository;
  final Duration _pollInterval;

  final PollingSchedule _polling;
  void Function()? _stopPolling;
  bool _started = false;
  bool _closing = false;
  bool _tickPending = false;

  @override
  void add(PowerEvent event) {
    // Reject busy writes at arrival, before they can wait in the event queue.
    if (state.isApplying &&
        switch (event) {
          PowerStarted() || PowerRefreshRequested() || PowerTicked() => false,
          _ => true,
        }) {
      return;
    }
    super.add(event);
  }

  Future<void> _onStarted(PowerStarted event, Emitter<PowerState> emit) async {
    if (_started) return;
    _started = true;
    if (_polling.isEnabled) await _reloadState(emit, showLoading: true);
    if (_closing || emit.isDone) return;
    _stopPolling = _polling.every(_pollInterval, () {
      if (_closing || _tickPending || state.isApplying) return;
      _tickPending = true;
      add(const PowerTicked());
    });
  }

  Future<void> _onRefreshRequested(
    PowerRefreshRequested event,
    Emitter<PowerState> emit,
  ) async {
    await _reloadState(emit, showLoading: true);
  }

  Future<void> _onTicked(PowerTicked event, Emitter<PowerState> emit) async {
    if (!_polling.isEnabled) return;
    if (state.isApplying) return;
    await _reloadState(emit, showLoading: false);
  }

  Future<void> _onModeSetRequested(
    PowerModeSetRequested event,
    Emitter<PowerState> emit,
  ) async {
    if (state.isApplying) {
      return;
    }

    emit(
      state.copyWith(isApplying: true, errorMessage: null, noticeMessage: null),
    );

    try {
      await _repository.setPowerMode(event.mode);
      final loaded = await _reloadState(emit, showLoading: false);
      if (_closing || emit.isDone) return;
      if (!loaded) {
        emit(state.copyWith(isApplying: false));
        return;
      }
      final actual = state.currentMode;
      if (actual == null || !event.mode.matches(actual)) {
        emit(
          state.copyWith(
            isApplying: false,
            errorMessage: AppFailure(
              actual == null
                  ? 'Could not confirm switching power mode to '
                        '${event.mode.label}. The current power mode is '
                        'unavailable. Refresh readings before retrying.'
                  : 'Could not confirm switching power mode to '
                        '${event.mode.label}. Hardware still reports '
                        '${actual.label}. Check the current power mode before '
                        'retrying.',
            ),
          ),
        );
        return;
      }
      emit(
        state.copyWith(
          isApplying: false,
          noticeMessage: 'Power mode set to ${event.mode.label}.',
        ),
      );
    } catch (error) {
      if (_closing || emit.isDone) return;
      emit(state.copyWith(isApplying: false, errorMessage: error));
    }
  }

  Future<void> _onLimitSetRequested(
    PowerLimitSetRequested event,
    Emitter<PowerState> emit,
  ) async {
    if (state.isApplying) {
      return;
    }

    emit(
      state.copyWith(isApplying: true, errorMessage: null, noticeMessage: null),
    );

    try {
      await _repository.setPowerLimit(event.limit, event.value);
      final loaded = await _reloadState(emit, showLoading: false);
      if (_closing || emit.isDone) return;
      if (!loaded) {
        emit(state.copyWith(isApplying: false));
        return;
      }
      emit(
        state.copyWith(
          isApplying: false,
          noticeMessage: '${event.limit.label} set to ${event.value}.',
        ),
      );
    } catch (error) {
      if (_closing || emit.isDone) return;
      await _reloadState(emit, showLoading: false);
      if (_closing || emit.isDone) return;
      emit(state.copyWith(isApplying: false, errorMessage: error));
    }
  }

  Future<void> _onLimitsApplyRequested(
    PowerLimitsApplyRequested event,
    Emitter<PowerState> emit,
  ) async {
    if (state.isApplying || event.readings.isEmpty) return;

    emit(
      state.copyWith(isApplying: true, errorMessage: null, noticeMessage: null),
    );
    try {
      await _repository.setPowerLimits(event.readings);
      final loaded = await _reloadState(emit, showLoading: false);
      if (_closing || emit.isDone) return;
      if (!loaded) {
        emit(state.copyWith(isApplying: false));
        return;
      }
      emit(
        state.copyWith(
          isApplying: false,
          noticeMessage:
              '${event.readings.length} power ${event.readings.length == 1 ? 'limit' : 'limits'} applied.',
        ),
      );
    } catch (error) {
      await _reloadState(emit, showLoading: false);
      if (_closing || emit.isDone) return;
      emit(state.copyWith(isApplying: false, errorMessage: error));
    }
  }

  Future<void> _setOverclock(
    _OverclockTarget target,
    bool enabled,
    Emitter<PowerState> emit,
  ) async {
    final current = switch (target) {
      _OverclockTarget.cpu => state.cpuOverclockEnabled,
      _OverclockTarget.gpu => state.gpuOverclockEnabled,
    };
    if (state.isApplying || current == null) {
      return;
    }

    emit(
      state.copyWith(isApplying: true, errorMessage: null, noticeMessage: null),
    );

    try {
      await switch (target) {
        _OverclockTarget.cpu => _repository.setCpuOverclock(enabled),
        _OverclockTarget.gpu => _repository.setGpuOverclock(enabled),
      };
      final loaded = await _reloadState(emit, showLoading: false);
      if (_closing || emit.isDone) return;
      if (!loaded) {
        emit(state.copyWith(isApplying: false));
        return;
      }
      final actual = switch (target) {
        _OverclockTarget.cpu => state.cpuOverclockEnabled,
        _OverclockTarget.gpu => state.gpuOverclockEnabled,
      };
      if (actual != enabled) {
        final action = enabled ? 'enabling' : 'disabling';
        final result = switch (actual) {
          true => 'The firmware still reports it as on.',
          false => 'The firmware still reports it as off.',
          null => 'The firmware setting is unavailable.',
        };
        emit(
          state.copyWith(
            isApplying: false,
            errorMessage: AppFailure(
              'Could not confirm $action ${target.label} overclock. '
              '$result Check the current setting before retrying.',
            ),
          ),
        );
        return;
      }
      emit(
        state.copyWith(
          isApplying: false,
          noticeMessage:
              '${target.label} overclock ${enabled ? 'enabled' : 'disabled'}.',
        ),
      );
    } catch (error) {
      if (_closing || emit.isDone) return;
      emit(state.copyWith(isApplying: false, errorMessage: error));
    }
  }

  Future<bool> _reloadState(
    Emitter<PowerState> emit, {
    required bool showLoading,
  }) async {
    if (_closing || emit.isDone) return false;

    if (showLoading) {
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
      if (_closing || emit.isDone) return false;
      emit(
        state.copyWith(
          currentMode: snapshot.currentMode,
          availableModes: snapshot.availableModes,
          powerLimits: snapshot.powerLimits,
          cpuOverclockEnabled: snapshot.cpuOverclockEnabled,
          gpuOverclockEnabled: snapshot.gpuOverclockEnabled,
          onPowerSupply: snapshot.onPowerSupply,
          daemonSnapshot: snapshot.daemonSnapshot,
          cpuPolicy: snapshot.cpuPolicy,
          isLoading: false,
          errorMessage: null,
        ),
      );
      return true;
    } catch (error) {
      if (_closing || emit.isDone) return false;
      emit(
        state.copyWith(
          isLoading: false,
          errorMessage: AppFailure.from(
            error,
            message: 'Failed to load power settings: $error',
          ),
        ),
      );
      return false;
    }
  }

  @override
  Future<void> close() {
    _closing = true;
    _stopPolling?.call();
    return super.close();
  }
}
