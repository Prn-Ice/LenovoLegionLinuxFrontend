import 'package:riverbloc/riverbloc.dart';

import '../bloc/nvidia_telemetry_bloc.dart';
import '../repository/nvidia_telemetry_store.dart';

// main supplies the opened Hive store; tests can use in-memory preferences.
final nvidiaTelemetryStoreProvider = Provider<NvidiaTelemetryStore?>(
  (ref) => null,
);

final nvidiaTelemetryProvider =
    BlocProvider<NvidiaTelemetryBloc, NvidiaTelemetryState>((ref) {
      return NvidiaTelemetryBloc(
        store: ref.watch(nvidiaTelemetryStoreProvider),
      );
    });
