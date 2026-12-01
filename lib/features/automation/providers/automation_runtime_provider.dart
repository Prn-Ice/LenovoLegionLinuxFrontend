import 'dart:async';

import 'package:riverbloc/riverbloc.dart';

import '../../dashboard/providers/dashboard_provider.dart';
import '../../lighting/bloc/rgb_lighting_event.dart';
import '../../lighting/providers/lighting_provider.dart';
import '../models/automation_config.dart';
import 'automation_provider.dart';

// Include the mode in the value: two modes may deliberately use the same
// profile. Unrelated telemetry and navigation must not reapply it.
final activeKeyboardAssignmentProvider =
    Provider<({KeyboardPowerMode? mode, String? profile})>((ref) {
      final config = ref.watch(automationBlocProvider);
      final rawMode = ref.watch(
        dashboardBlocProvider.select(
          (state) => state.snapshot.status.powerProfile,
        ),
      );
      final mode = KeyboardPowerMode.fromPlatformProfile(rawMode);
      return (
        mode: mode,
        profile: config.hasLoaded ? config.config.profiles[mode] : null,
      );
    });

final _keyboardAssignmentReadinessProvider = Provider.autoDispose((ref) {
  final assignment = ref.watch(activeKeyboardAssignmentProvider);
  final keyboard = assignment.profile == null
      ? null
      : ref.watch(
          rgbLightingBlocProvider.select(
            (state) => (available: state.available, loading: state.isLoading),
          ),
        );
  return (assignment: assignment, keyboard: keyboard);
});

const _keyboardRetryInterval = Duration(seconds: 5);

/// Applies power-mode assignments for as long as the app shell is open.
final automationRuntimeProvider = Provider.autoDispose<void>((ref) {
  if (ref.read(rgbLightingStoreProvider).hasSavedLighting) {
    // Initialize Lighting so the saved snapshot can be restored at launch.
    ref.read(rgbLightingBlocProvider.bloc);
  }

  Timer? keyboardRetry;
  var attemptedAssignment = false;
  ref.onDispose(() => keyboardRetry?.cancel());
  ref.listen(_keyboardAssignmentReadinessProvider, (previous, next) {
    if (previous?.assignment != next.assignment) attemptedAssignment = false;

    final profile = next.assignment.profile;
    final keyboard = next.keyboard;
    if (profile == null || keyboard == null || attemptedAssignment) {
      keyboardRetry?.cancel();
      keyboardRetry = null;
      return;
    }
    if (keyboard.loading) return;

    if (keyboard.available) {
      keyboardRetry?.cancel();
      keyboardRetry = null;
      attemptedAssignment = true;
      ref.read(rgbLightingBlocProvider.bloc).add(RgbProfileLoaded(profile));
      return;
    }

    keyboardRetry ??= Timer.periodic(_keyboardRetryInterval, (_) {
      if (!ref.read(rgbLightingBlocProvider).isLoading) {
        ref
            .read(rgbLightingBlocProvider.bloc)
            .add(const RgbLightingRefreshRequested());
      }
    });
  }, fireImmediately: true);
});
