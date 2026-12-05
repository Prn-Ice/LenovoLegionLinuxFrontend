import 'package:riverbloc/riverbloc.dart';

import '../../../core/models/app_failure.dart';
import '../../../core/providers/window_polling.dart';
import '../repository/lighting_repository.dart';
import 'lighting_event.dart';
import 'lighting_state.dart';

enum _HardwareLightTarget {
  yLogo('Y-logo light'),
  ioPort('IO-port light');

  const _HardwareLightTarget(this.label);

  final String label;
}

class LightingBloc extends Bloc<LightingEvent, LightingState> {
  LightingBloc({
    required this._repository,
    this._polling = const PollingSchedule(),
    this._pollInterval = const Duration(seconds: 5),
  }) : super(LightingState.initial()) {
    on<LightingEvent>(
      (event, emit) async {
        if (_closing) return;
        switch (event) {
          case LightingStarted():
            await _onStarted(event, emit);
          case LightingRefreshRequested():
            await _onRefreshRequested(event, emit);
          case LightingTicked():
            try {
              await _onTicked(event, emit);
            } finally {
              _tickPending = false;
            }
          case WhiteKeyboardBacklightSetRequested():
            await _onWhiteKeyboardBacklightSetRequested(event, emit);
          case YLogoLightSetRequested():
            await _setHardwareLight(
              _HardwareLightTarget.yLogo,
              event.enabled,
              emit,
            );
          case IoPortLightSetRequested():
            await _setHardwareLight(
              _HardwareLightTarget.ioPort,
              event.enabled,
              emit,
            );
        }
      },
      // One queue orders polling, writes, and each write's readback.
      transformer: (events, mapper) => events.asyncExpand(mapper),
    );
  }

  final LightingRepository _repository;
  final Duration _pollInterval;

  final PollingSchedule _polling;
  void Function()? _stopPolling;
  bool _started = false;
  bool _closing = false;
  bool _tickPending = false;

  @override
  void add(LightingEvent event) {
    // Reject busy writes at arrival, before they can wait in the event queue.
    if (state.isApplying &&
        switch (event) {
          LightingStarted() ||
          LightingRefreshRequested() ||
          LightingTicked() => false,
          _ => true,
        }) {
      return;
    }
    super.add(event);
  }

  Future<void> _onStarted(
    LightingStarted event,
    Emitter<LightingState> emit,
  ) async {
    if (_started) return;
    _started = true;
    if (_polling.isEnabled) await _reloadState(emit, showLoading: true);
    if (_closing || emit.isDone) return;
    _stopPolling = _polling.every(_pollInterval, () {
      if (_closing || _tickPending || state.isApplying) return;
      _tickPending = true;
      add(const LightingTicked());
    });
  }

  Future<void> _onTicked(
    LightingTicked event,
    Emitter<LightingState> emit,
  ) async {
    if (!_polling.isEnabled) return;
    if (state.isApplying) return;
    await _reloadState(emit, showLoading: false);
  }

  Future<void> _onWhiteKeyboardBacklightSetRequested(
    WhiteKeyboardBacklightSetRequested event,
    Emitter<LightingState> emit,
  ) async {
    if (state.isApplying ||
        !state.whiteKeyboardBacklightSupported ||
        !state.whiteKeyboardBacklightWriteSupported) {
      return;
    }

    emit(
      state.copyWith(isApplying: true, errorMessage: null, noticeMessage: null),
    );

    try {
      await _repository.setWhiteKeyboardBacklight(event.enabled);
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
              'White keyboard backlight ${event.enabled ? 'enabled' : 'disabled'}.',
        ),
      );
    } catch (error) {
      if (_closing || emit.isDone) return;
      emit(state.copyWith(isApplying: false, errorMessage: error));
    }
  }

  Future<void> _setHardwareLight(
    _HardwareLightTarget target,
    bool enabled,
    Emitter<LightingState> emit,
  ) async {
    final supported = switch (target) {
      _HardwareLightTarget.yLogo => state.yLogoLightSupported,
      _HardwareLightTarget.ioPort => state.ioPortLightSupported,
    };
    if (state.isApplying || !supported) {
      return;
    }

    emit(
      state.copyWith(isApplying: true, errorMessage: null, noticeMessage: null),
    );

    try {
      await switch (target) {
        _HardwareLightTarget.yLogo => _repository.setYLogoLight(enabled),
        _HardwareLightTarget.ioPort => _repository.setIoPortLight(enabled),
      };
      final loaded = await _reloadState(emit, showLoading: false);
      if (_closing || emit.isDone) return;
      if (!loaded) {
        emit(state.copyWith(isApplying: false));
        return;
      }
      final actual = switch (target) {
        _HardwareLightTarget.yLogo => state.yLogoLightEnabled,
        _HardwareLightTarget.ioPort => state.ioPortLightEnabled,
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
              'Could not confirm $action ${target.label}. '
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
              '${target.label} ${enabled ? 'enabled' : 'disabled'}.',
        ),
      );
    } catch (error) {
      if (_closing || emit.isDone) return;
      emit(state.copyWith(isApplying: false, errorMessage: error));
    }
  }

  Future<void> _onRefreshRequested(
    LightingRefreshRequested event,
    Emitter<LightingState> emit,
  ) async {
    await _reloadState(emit, showLoading: true);
  }

  Future<bool> _reloadState(
    Emitter<LightingState> emit, {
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
          whiteKeyboardBacklightEnabled: snapshot.whiteKeyboardBacklightEnabled,
          whiteKeyboardBacklightSupported:
              snapshot.whiteKeyboardBacklightSupported,
          whiteKeyboardBacklightWriteSupported:
              snapshot.whiteKeyboardBacklightWriteSupported,
          yLogoLightEnabled: snapshot.yLogoLightEnabled,
          yLogoLightSupported: snapshot.yLogoLightSupported,
          ioPortLightEnabled: snapshot.ioPortLightEnabled,
          ioPortLightSupported: snapshot.ioPortLightSupported,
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
            message: 'Failed to load lighting settings: $error',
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
