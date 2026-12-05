import 'package:equatable/equatable.dart';

import '../models/live_sensor_scope.dart';

sealed class LiveSensorEvent extends Equatable {
  const LiveSensorEvent();
  @override
  List<Object?> get props => const [];
}

final class LiveSensorStarted extends LiveSensorEvent {
  const LiveSensorStarted({this.scope = LiveSensorScope.full});

  final LiveSensorScope scope;

  @override
  List<Object?> get props => [scope];
}

final class LiveSensorTicked extends LiveSensorEvent {
  const LiveSensorTicked();
}

/// Starts or refreshes background scanning of processes using the integrated GPU.
final class LiveSensorIgpuProcessesRequested extends LiveSensorEvent {
  const LiveSensorIgpuProcessesRequested();
}

/// Stops periodic integrated GPU process scans when no GPU view is open.
final class LiveSensorIgpuProcessesPaused extends LiveSensorEvent {
  const LiveSensorIgpuProcessesPaused();
}
