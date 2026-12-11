import 'package:riverbloc/riverbloc.dart';

import '../../../core/providers/system_services_provider.dart';
import '../../../core/providers/window_polling.dart';
import '../bloc/lighting_bloc.dart';
import '../bloc/lighting_event.dart';
import '../bloc/lighting_state.dart';
import '../bloc/rgb_lighting_bloc.dart';
import '../bloc/rgb_lighting_event.dart';
import '../bloc/rgb_lighting_state.dart';
import '../repository/lighting_repository.dart';
import '../repository/rgb_lighting_repository.dart';

import 'package:hive_ce/hive.dart';

import '../repository/rgb_lighting_store.dart';
import '../repository/spectrum_rgb_repository.dart';
import '../services/openrgb_cli_service.dart';
import '../services/desktop_idle_monitor.dart';
import '../repository/keyboard_brightness_schedule_store.dart';
import '../repository/keyboard_idle_store.dart';
import '../services/spectrum_effect_engine.dart';
import '../services/spectrum_hid_service.dart';

final lightingRepositoryProvider = Provider<LightingRepository>((ref) {
  final sysfsService = ref.watch(legionSysfsServiceProvider);
  final bridgeService = ref.watch(legionBridgeServiceProvider);

  return LightingRepository(
    sysfsService: sysfsService,
    bridgeService: bridgeService,
  );
});

final lightingBlocProvider =
    BlocProvider.autoDispose<LightingBloc, LightingState>((ref) {
      final repository = ref.watch(lightingRepositoryProvider);
      return LightingBloc(
        polling: ref.watch(windowPollingProvider),
        repository: repository,
      )..add(const LightingStarted());
    });

/// The OpenRGB CLI wrapper used for per-key RGB.
final openRgbServiceProvider = Provider<OpenRgbCliService>(
  (ref) => const OpenRgbCliService(),
);

/// Native real-time per-key RGB (direct hidraw, no OpenRGB).
final spectrumRgbRepositoryProvider = Provider<SpectrumRgbRepository>(
  (ref) =>
      SpectrumRgbRepository(service: ref.watch(spectrumHidServiceProvider)),
);

/// Shared read-only discovery and native HID lifetime for lighting and reports.
final spectrumHidServiceProvider = Provider<SpectrumHidService>((ref) {
  final service = SpectrumHidService();
  ref.onDispose(service.close);
  return service;
});

/// Software animated-effect engine (drives region effects over the native path).
final spectrumEffectEngineProvider = Provider<SpectrumEffectEngine>((ref) {
  final engine = SpectrumEffectEngine(ref.watch(spectrumRgbRepositoryProvider));
  ref.onDispose(engine.dispose);
  return engine;
});

/// Persists the per-key RGB config (so it survives navigation + restarts).
final rgbLightingStoreProvider = Provider<RgbLightingStore>(
  (ref) => RgbLightingStore(Hive.box<dynamic>('rgb_lighting')),
);

final keyboardBrightnessScheduleStoreProvider =
    Provider<KeyboardBrightnessScheduleStore?>((ref) => null);
final keyboardIdleStoreProvider = Provider<KeyboardIdleStore?>((ref) => null);
final desktopIdleMonitorProvider = Provider<DesktopIdleMonitor>(
  (ref) => DesktopIdleMonitor(),
);

/// Per-key RGB bloc; auto-loads the keyboard on creation.
final rgbLightingBlocProvider = BlocProvider<RgbLightingBloc, RgbLightingState>(
  (ref) {
    final repository = RgbLightingRepository(
      openRgb: ref.watch(openRgbServiceProvider),
      spectrum: ref.watch(spectrumRgbRepositoryProvider),
      readProductName: () async {
        if (!ref.mounted) return null;
        return ref.read(legionSysfsServiceProvider).readDeviceProductName();
      },
    );
    final store = ref.watch(rgbLightingStoreProvider);
    return RgbLightingBloc(
      repository: repository,
      store: store,
      idleMonitor: ref.watch(desktopIdleMonitorProvider),
      idleStore: ref.watch(keyboardIdleStoreProvider),
      brightnessScheduleStore: ref.watch(
        keyboardBrightnessScheduleStoreProvider,
      ),
      effectEngine: ref.watch(spectrumEffectEngineProvider),
    )..add(const RgbLightingStarted());
  },
);
