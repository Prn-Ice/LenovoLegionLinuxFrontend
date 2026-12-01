import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:legion_frontend/features/automation/bloc/automation_event.dart';
import 'package:legion_frontend/features/automation/models/automation_config.dart';
import 'package:legion_frontend/features/automation/providers/automation_provider.dart';
import 'package:legion_frontend/features/automation/providers/automation_runtime_provider.dart';
import 'package:legion_frontend/features/dashboard/bloc/dashboard_event.dart';
import 'package:legion_frontend/features/dashboard/providers/dashboard_provider.dart';
import 'package:legion_frontend/features/lighting/bloc/rgb_lighting_event.dart';
import 'package:legion_frontend/features/lighting/providers/lighting_provider.dart';

import '../../support/keyboard_automation_fakes.dart';

ProviderContainer _startShell({
  required MemoryAssignments assignments,
  required ObservedPowerMode power,
  required RecordingKeyboard keyboard,
  required MemoryLightingProfiles profiles,
}) {
  final container = ProviderContainer(
    overrides: [
      automationRepositoryProvider.overrideWithValue(assignments),
      dashboardRepositoryProvider.overrideWithValue(power),
      rgbLightingRepositoryProvider.overrideWithValue(keyboard),
      spectrumRgbRepositoryProvider.overrideWithValue(NoNativeKeyboard()),
      rgbLightingStoreProvider.overrideWithValue(profiles),
    ],
  );
  container.listen(automationRuntimeProvider, (_, _) {});
  return container;
}

Future<void> _observeMode(
  ProviderContainer container,
  ObservedPowerMode power,
  String? mode,
) async {
  power.mode = mode;
  final dashboard = container.read(dashboardBlocProvider.bloc);
  final read = dashboard.stream.firstWhere((s) => !s.isLoading);
  dashboard.add(const DashboardRefreshRequested());
  await read;
  await container.pump();
}

void main() {
  test(
    'default assignments do not initialize or write to the keyboard',
    () async {
      final container = ProviderContainer(
        overrides: [
          automationRepositoryProvider.overrideWithValue(MemoryAssignments()),
          dashboardRepositoryProvider.overrideWithValue(ObservedPowerMode()),
          rgbLightingStoreProvider.overrideWithValue(MemoryLightingProfiles()),
          rgbLightingRepositoryProvider.overrideWith(
            (ref) => throw StateError(
              'Unassigned modes must not initialize lighting',
            ),
          ),
        ],
      );
      addTearDown(container.dispose);
      container.listen(automationRuntimeProvider, (_, _) {});
      await container
          .read(automationBlocProvider.bloc)
          .stream
          .firstWhere((s) => s.hasLoaded);
      await container.pump();
      expect(container.read(activeKeyboardAssignmentProvider).profile, isNull);
      expect(container.read(rgbLightingBlocProvider.exists), isFalse);
    },
  );

  test(
    'startup restores saved lighting when the current mode has no assignment',
    () async {
      final assignments = MemoryAssignments()
        ..config = AutomationConfig(
          profiles: {KeyboardPowerMode.performance: 'Gaming'},
        );
      final profiles = MemoryLightingProfiles();
      profiles.savedSnapshot = profiles.profiles['Night'];
      final keyboard = RecordingKeyboard();
      final container = _startShell(
        assignments: assignments,
        power: ObservedPowerMode(),
        keyboard: keyboard,
        profiles: profiles,
      );
      addTearDown(container.dispose);

      await container.pump();

      expect(keyboard.writes, [profiles.savedSnapshot!.keyColors]);
      expect(container.read(rgbLightingBlocProvider).brightness, 40);
    },
  );

  testWidgets('startup waits for a keyboard and stops probing after applying', (
    tester,
  ) async {
    final assignments = MemoryAssignments()
      ..config = AutomationConfig(
        profiles: {KeyboardPowerMode.balanced: 'Night'},
      );
    final keyboard = RecordingKeyboard()..available = false;
    final profiles = MemoryLightingProfiles();
    final container = _startShell(
      assignments: assignments,
      power: ObservedPowerMode(),
      keyboard: keyboard,
      profiles: profiles,
    );

    try {
      await tester.pump(Duration.zero);
      expect(keyboard.probes, 1);
      expect(
        container.read(rgbLightingBlocProvider).visibleErrorMessage,
        isNull,
      );
      expect(keyboard.writes, isEmpty);

      keyboard.available = true;
      await tester.pump(const Duration(seconds: 5));
      expect(keyboard.writes, [profiles.profiles['Night']!.keyColors]);

      await tester.pump(const Duration(seconds: 10));
      expect(keyboard.probes, 2);
      expect(keyboard.writes, hasLength(1));
    } finally {
      container.dispose();
    }
  });

  test('shell lifetime applies external modes once and keeps Lighting alive across page disposal', () async {
    final assignments = MemoryAssignments()
      ..config = AutomationConfig(
        profiles: {
          KeyboardPowerMode.balanced: 'Night',
          KeyboardPowerMode.performance: 'Gaming',
        },
      );
    final power = ObservedPowerMode()..mode = null;
    final keyboard = RecordingKeyboard();
    final container = _startShell(
      assignments: assignments,
      power: power,
      keyboard: keyboard,
      profiles: MemoryLightingProfiles(),
    );
    addTearDown(container.dispose);
    await container.pump();
    expect(keyboard.probes, 0);
    expect(keyboard.writes, isEmpty);

    await _observeMode(container, power, 'balanced');
    final lighting = container.read(rgbLightingBlocProvider.bloc);
    if (lighting.state.brightness != 40) {
      await lighting.stream.firstWhere((state) => state.brightness == 40);
    }
    expect(keyboard.writes, hasLength(1));
    final page = container.listen(rgbLightingBlocProvider, (_, _) {});
    page.close();
    await container.pump();
    expect(lighting.isClosed, isFalse);

    Future<void> observe(String? mode) => _observeMode(container, power, mode);

    await observe('balanced');
    expect(keyboard.writes, hasLength(1));
    final gaming = lighting.stream.firstWhere(
      (s) => s.brightness == 90 && !s.isApplying,
    );
    await observe('performance');
    await gaming;
    expect(keyboard.writes, hasLength(2));
    await observe('quiet');
    expect(keyboard.writes, hasLength(2));

    // Assigning the currently observed mode applies after the save succeeds.
    final night = lighting.stream.firstWhere(
      (s) => s.brightness == 40 && !s.isApplying,
    );
    container
        .read(automationBlocProvider.bloc)
        .add(const KeyboardProfileAssigned(KeyboardPowerMode.quiet, 'Night'));
    await night;
    expect(keyboard.writes, hasLength(3));

    // Deleting an assigned profile does not crash or silently claim success.
    final deleted = lighting.stream.firstWhere(
      (s) => !s.profileNames.contains('Night'),
    );
    lighting.add(const RgbProfileDeleted('Night'));
    await deleted;
    await observe('unknown');
    final failure = lighting.stream.firstWhere((s) => s.errorMessage != null);
    await observe('quiet');
    await failure;
    expect(keyboard.writes, hasLength(3));
  });
}
