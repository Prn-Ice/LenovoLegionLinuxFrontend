import 'package:riverbloc/riverbloc.dart';

import '../../../core/models/app_failure.dart';
import '../../../core/providers/window_polling.dart';
import '../repository/analytics_repository.dart';
import 'analytics_event.dart';
import 'analytics_state.dart';

class AnalyticsBloc extends Bloc<AnalyticsEvent, AnalyticsState> {
  AnalyticsBloc({
    required this._repository,
    this._polling = const PollingSchedule(),
    this._pollInterval = const Duration(seconds: 30),
  }) : super(AnalyticsState.initial()) {
    on<AnalyticsStarted>(_onStarted);
    on<AnalyticsTicked>(_onTicked);
    on<AnalyticsCollectionSetRequested>(_onCollectionSetRequested);
    on<AnalyticsWindowChanged>(_onWindowChanged);
  }

  final AnalyticsRepository _repository;
  final Duration _pollInterval;
  final PollingSchedule _polling;
  void Function()? _stopPolling;
  bool _started = false;
  bool _tickInFlight = false;

  Future<void> _onStarted(
    AnalyticsStarted _,
    Emitter<AnalyticsState> emit,
  ) async {
    if (_started) return;
    _started = true;
    _repository.startCollection();
    await _repository.pruneOldRecords();
    final since = DateTime.now().subtract(state.window.duration);
    emit(
      state.copyWith(
        history: _repository.readHistory(since: since),
        isCollecting: true,
      ),
    );
    if (_polling.isEnabled) await _tick(emit);
    if (!isClosed && !emit.isDone && state.isCollecting) _startTimer();
  }

  Future<void> _onTicked(
    AnalyticsTicked _,
    Emitter<AnalyticsState> emit,
  ) async {
    if (!state.isCollecting || !_polling.isEnabled) return;
    await _tick(emit);
  }

  Future<void> _onCollectionSetRequested(
    AnalyticsCollectionSetRequested event,
    Emitter<AnalyticsState> emit,
  ) async {
    if (event.enabled == state.isCollecting) return;
    if (event.enabled) {
      _repository.startCollection();
      emit(state.copyWith(isCollecting: true, errorMessage: null));
      if (_polling.isEnabled) await _tick(emit);
      if (!isClosed && !emit.isDone && state.isCollecting) _startTimer();
    } else {
      _stopPolling?.call();
      _stopPolling = null;
      emit(state.copyWith(isCollecting: false));
    }
  }

  void _startTimer() {
    _stopPolling?.call();
    _stopPolling = _polling.every(
      _pollInterval,
      () => add(const AnalyticsTicked()),
    );
  }

  Future<void> _onWindowChanged(
    AnalyticsWindowChanged event,
    Emitter<AnalyticsState> emit,
  ) async {
    final since = DateTime.now().subtract(event.window.duration);
    emit(
      state.copyWith(
        window: event.window,
        history: _repository.readHistory(since: since),
      ),
    );
  }

  Future<void> _tick(Emitter<AnalyticsState> emit) async {
    if (_tickInFlight) return;
    _tickInFlight = true;
    try {
      final reading = await _repository.recordReading();
      final since = DateTime.now().subtract(state.window.duration);
      var firstRetained = 0;
      while (firstRetained < state.history.length &&
          state.history[firstRetained].timestamp.isBefore(since)) {
        firstRetained++;
      }
      emit(
        state.copyWith(
          history: [...state.history.skip(firstRetained), reading],
          errorMessage: null,
        ),
      );
    } catch (error) {
      emit(
        state.copyWith(
          errorMessage: AppFailure.from(
            error,
            message: 'Sensor read failed: $error',
          ),
        ),
      );
    } finally {
      _tickInFlight = false;
    }
  }

  @override
  Future<void> close() {
    _stopPolling?.call();
    return super.close();
  }
}
