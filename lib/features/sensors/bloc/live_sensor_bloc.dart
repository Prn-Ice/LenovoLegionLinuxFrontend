import 'package:riverbloc/riverbloc.dart';

import '../../../core/models/app_failure.dart';
import '../../../core/providers/window_polling.dart';
import '../repository/live_sensor_repository.dart';
import 'live_sensor_event.dart';
import 'live_sensor_state.dart';

class LiveSensorBloc extends Bloc<LiveSensorEvent, LiveSensorState> {
  LiveSensorBloc({
    required this._repository,
    this._polling = const PollingSchedule(),
    this._pollInterval = const Duration(seconds: 2),
  }) : super(LiveSensorState.initial()) {
    on<LiveSensorStarted>(_onStarted);
    on<LiveSensorTicked>(_onTicked);
  }

  final LiveSensorRepository _repository;
  final Duration _pollInterval;

  final PollingSchedule _polling;
  void Function()? _stopPolling;
  bool _started = false;
  bool _refreshInFlight = false;

  Future<void> _onStarted(
    LiveSensorStarted event,
    Emitter<LiveSensorState> emit,
  ) async {
    if (_started) return;
    _started = true;
    if (_polling.isEnabled) await _reload(emit);
    if (isClosed) return;
    _stopPolling = _polling.every(
      _pollInterval,
      () => add(const LiveSensorTicked()),
    );
  }

  Future<void> _onTicked(
    LiveSensorTicked event,
    Emitter<LiveSensorState> emit,
  ) async {
    if (!_polling.isEnabled) return;
    await _reload(emit);
  }

  Future<void> _reload(Emitter<LiveSensorState> emit) async {
    if (_refreshInFlight) return;
    _refreshInFlight = true;
    try {
      final snapshot = await _repository.loadSnapshot(
        onReading: state.isLoading
            ? (readings) {
                if (!isClosed && !emit.isDone) {
                  emit(state.copyWith(snapshot: readings));
                }
              }
            : null,
      );
      if (isClosed || emit.isDone) return;
      emit(
        state.copyWith(
          snapshot: snapshot,
          isLoading: false,
          errorMessage: null,
        ),
      );
    } catch (error) {
      if (isClosed || emit.isDone) return;
      emit(
        state.copyWith(
          isLoading: false,
          errorMessage: AppFailure.from(
            error,
            message: 'Failed to read sensors: $error',
          ),
        ),
      );
    } finally {
      _refreshInFlight = false;
    }
  }

  @override
  Future<void> close() {
    _stopPolling?.call();
    return super.close();
  }
}
