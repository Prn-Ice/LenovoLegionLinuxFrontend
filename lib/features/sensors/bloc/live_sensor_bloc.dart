import 'package:riverbloc/riverbloc.dart';

import '../../../core/models/app_failure.dart';
import '../../../core/providers/window_polling.dart';
import '../models/live_sensor_scope.dart';
import '../models/live_sensor_snapshot.dart';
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
    on<LiveSensorIgpuProcessesRequested>(_onIgpuProcessesRequested);
    on<LiveSensorIgpuProcessesPaused>(_onIgpuProcessesPaused);
  }

  final LiveSensorRepository _repository;
  final Duration _pollInterval;

  final PollingSchedule _polling;
  void Function()? _stopPolling;
  LiveSensorScope _scope = LiveSensorScope.full;
  bool _started = false;
  bool _refreshInFlight = false;
  bool _collectIgpuProcesses = false;
  bool _igpuProcessesInFlight = false;
  bool _hasLoadedIgpuProcesses = false;

  Future<void> _onStarted(
    LiveSensorStarted event,
    Emitter<LiveSensorState> emit,
  ) async {
    if (_started) {
      if (event.scope == _scope) return;
      final previous = _scope;
      _scope = event.scope;
      if (_polling.isEnabled && previous != LiveSensorScope.full) {
        await _reload(emit);
      }
      return;
    }
    _started = true;
    _scope = event.scope;
    _stopPolling = _polling.every(_pollInterval, () {
      if (!isClosed) add(const LiveSensorTicked());
    });
    if (_polling.isEnabled) await _reload(emit);
  }

  Future<void> _onTicked(
    LiveSensorTicked event,
    Emitter<LiveSensorState> emit,
  ) async {
    if (!_polling.isEnabled) return;
    if (_collectIgpuProcesses && !_igpuProcessesInFlight) {
      add(const LiveSensorIgpuProcessesRequested());
    }
    await _reload(emit);
  }

  Future<void> _reload(Emitter<LiveSensorState> emit) async {
    if (_refreshInFlight) return;
    _refreshInFlight = true;
    try {
      LiveSensorSnapshot mergeIgpuProcesses(LiveSensorSnapshot readings) =>
          readings.withIgpuProcesses(
            _hasLoadedIgpuProcesses
                ? state.snapshot.igpuProcesses
                : (state.snapshot.igpuProcesses ?? readings.igpuProcesses),
          );

      final snapshot = await _repository.loadSnapshot(
        baseline: state.isLoading ? null : state.snapshot,
        scope: _scope,
        onReading: (readings) {
          if (!isClosed && !emit.isDone) {
            emit(state.copyWith(snapshot: mergeIgpuProcesses(readings)));
          }
        },
      );
      if (isClosed || emit.isDone) return;
      emit(
        state.copyWith(
          snapshot: mergeIgpuProcesses(snapshot),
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

  Future<void> _onIgpuProcessesRequested(
    LiveSensorIgpuProcessesRequested event,
    Emitter<LiveSensorState> emit,
  ) async {
    _collectIgpuProcesses = true;
    if (!_polling.isEnabled || _igpuProcessesInFlight) return;
    _igpuProcessesInFlight = true;
    if (state.snapshot.igpuProcesses == null && !_hasLoadedIgpuProcesses) {
      emit(
        state.copyWith(
          isLoadingIgpuProcesses: true,
          errorMessage: state.errorMessage,
        ),
      );
    }
    try {
      final scan = await _repository.loadIgpuProcesses();
      if (isClosed || emit.isDone) return;
      _hasLoadedIgpuProcesses = true;
      emit(
        state.copyWith(
          snapshot: state.snapshot.withIgpuProcesses(scan),
          isLoadingIgpuProcesses: false,
          errorMessage: state.errorMessage,
        ),
      );
    } catch (_) {
      if (isClosed || emit.isDone) return;
      emit(
        state.copyWith(
          isLoadingIgpuProcesses: false,
          errorMessage: state.errorMessage,
        ),
      );
    } finally {
      _igpuProcessesInFlight = false;
    }
  }

  void _onIgpuProcessesPaused(
    LiveSensorIgpuProcessesPaused event,
    Emitter<LiveSensorState> emit,
  ) {
    _collectIgpuProcesses = false;
  }

  @override
  Future<void> close() {
    _stopPolling?.call();
    return super.close();
  }
}
