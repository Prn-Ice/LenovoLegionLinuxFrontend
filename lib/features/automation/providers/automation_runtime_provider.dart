import 'package:riverbloc/riverbloc.dart';

import '../../../core/providers/platform_profile_provider.dart';
import '../../dashboard/providers/dashboard_provider.dart';
import '../../lighting/bloc/rgb_lighting_event.dart';
import '../../lighting/providers/lighting_provider.dart';
import '../models/automation_config.dart';
import 'automation_provider.dart';

export '../../../core/providers/platform_profile_provider.dart';

// Include the mode in the value: two modes may deliberately use the same
// profile. Unrelated telemetry and navigation must not reapply it.
final activeKeyboardAssignmentProvider =
    Provider<({KeyboardPowerMode? mode, String? profile})>((ref) {
      final config = ref.watch(automationBlocProvider);
      final hasAssignments = config.config.profiles.isNotEmpty;
      final rawMode = hasAssignments
          ? ref.watch(platformProfileProvider).value
          : ref.watch(
              dashboardBlocProvider.select(
                (s) => s.snapshot.status.powerProfile,
              ),
            );
      final mode = KeyboardPowerMode.fromPlatformProfile(rawMode);
      return (
        mode: mode,
        profile: config.hasLoaded ? config.config.profiles[mode] : null,
      );
    });

/// The shell retains this wiring, so assignments and animations outlive pages.
final automationRuntimeProvider = Provider.autoDispose<void>((ref) {
  final hasAssignments = ref.watch(
    automationBlocProvider.select((s) => s.config.profiles.isNotEmpty),
  );
  if (!hasAssignments) return;
  ref.listen(activeKeyboardAssignmentProvider, (previous, next) {
    if (previous == next || next.profile == null) return;
    ref.read(rgbLightingBlocProvider.bloc).add(RgbProfileLoaded(next.profile!));
  }, fireImmediately: true);
});
