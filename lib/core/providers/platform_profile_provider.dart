import 'dart:async';

import 'package:riverbloc/riverbloc.dart';

import 'system_services_provider.dart';

/// Watches the firmware platform profile via sysfs notifications, falling back
/// to a short retry timer when file watching is unavailable.
final platformProfileProvider = FutureProvider.autoDispose<String?>((
  ref,
) async {
  final sysfs = ref.watch(legionSysfsServiceProvider);
  Timer? retry;
  void retryLater() {
    retry ??= Timer(const Duration(seconds: 3), ref.invalidateSelf);
  }

  final changes = sysfs.platformProfileChanges.listen((_) {
    if (sysfs.isWatchingPlatformProfile) {
      ref.invalidateSelf();
    } else {
      retryLater();
    }
  });
  ref.onDispose(changes.cancel);
  ref.onDispose(() => retry?.cancel());
  final profile = await sysfs.readPlatformProfile(forDisplay: true);
  if (ref.mounted && !sysfs.isWatchingPlatformProfile) retryLater();
  return profile;
});
