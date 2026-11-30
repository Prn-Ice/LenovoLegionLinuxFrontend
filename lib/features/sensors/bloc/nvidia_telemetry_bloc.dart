import 'package:equatable/equatable.dart';
import 'package:riverbloc/riverbloc.dart';

import '../repository/nvidia_telemetry_store.dart';

/// Requests a change to live NVIDIA `nvidia-smi` telemetry polling.
class NvidiaTelemetryChanged extends Equatable {
  const NvidiaTelemetryChanged(this.enabled);

  final bool enabled;

  @override
  List<Object?> get props => [enabled];
}

/// Holds the opt-in preference for live NVIDIA telemetry and any storage error.
class NvidiaTelemetryState extends Equatable {
  const NvidiaTelemetryState({this.enabled = false, this.errorMessage});

  final bool enabled;
  final String? errorMessage;

  @override
  List<Object?> get props => [enabled, errorMessage];
}

/// Manages and persists the opt-in preference for live NVIDIA telemetry.
class NvidiaTelemetryBloc
    extends Bloc<NvidiaTelemetryChanged, NvidiaTelemetryState> {
  NvidiaTelemetryBloc({NvidiaTelemetryStore? store})
    : _store = store,
      super(_load(store)) {
    on<NvidiaTelemetryChanged>(
      _onChanged,
      transformer: (events, mapper) => events.asyncExpand(mapper),
    );
  }

  final NvidiaTelemetryStore? _store;

  static NvidiaTelemetryState _load(NvidiaTelemetryStore? store) {
    try {
      return NvidiaTelemetryState(enabled: store?.load() ?? false);
    } catch (error) {
      return NvidiaTelemetryState(
        errorMessage:
            'Could not load NVIDIA telemetry preferences. Live NVIDIA '
            'readings remain off so the GPU can sleep. Check that your '
            'application data is readable, then restart the app. '
            'Technical details: $error',
      );
    }
  }

  Future<void> _onChanged(
    NvidiaTelemetryChanged event,
    Emitter<NvidiaTelemetryState> emit,
  ) async {
    emit(NvidiaTelemetryState(enabled: state.enabled));
    try {
      await _store?.save(event.enabled);
      if (emit.isDone) return;
      emit(NvidiaTelemetryState(enabled: event.enabled));
    } catch (error) {
      if (emit.isDone) return;
      emit(
        NvidiaTelemetryState(
          enabled: state.enabled,
          errorMessage:
              'Could not save NVIDIA telemetry preferences. Your previous '
              'setting is unchanged. Check free disk space and that your '
              'application data is writable, then try again. '
              'Technical details: $error',
        ),
      );
    }
  }
}
