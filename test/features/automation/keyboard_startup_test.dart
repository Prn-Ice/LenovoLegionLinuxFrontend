import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:legion_frontend/core/providers/window_polling.dart';
import 'package:legion_frontend/features/automation/models/automation_config.dart';
import 'package:legion_frontend/features/automation/providers/automation_provider.dart';
import 'package:legion_frontend/features/automation/providers/automation_runtime_provider.dart';
import 'package:legion_frontend/features/lighting/models/rgb_lighting_device.dart';
import 'package:legion_frontend/features/lighting/providers/lighting_provider.dart';

import '../../support/fake_desktop_idle_monitor.dart';
import '../../support/keyboard_automation_fakes.dart';

class _LoginKeyboard extends RecordingKeyboard {
  final firstProbe = Completer<RgbLightingDevice?>();
  int probes = 0;

  @override
  Future<RgbLightingDevice?> loadKeyboard() async {
    probes++;
    return probes == 1 ? firstProbe.future : RecordingKeyboard.device;
  }
}

ProviderContainer _startHidden(_LoginKeyboard keyboard) {
  final assignments = MemoryAssignments()
    ..config = AutomationConfig(
      profiles: {KeyboardPowerMode.balanced: 'Night'},
    );
  final container = ProviderContainer(
    overrides: [
      automationRepositoryProvider.overrideWithValue(assignments),
      platformProfileProvider.overrideWith((ref) async => 'balanced'),
      openRgbServiceProvider.overrideWithValue(keyboard),
      spectrumRgbRepositoryProvider.overrideWithValue(NoNativeKeyboard()),
      desktopIdleMonitorProvider.overrideWithValue(
        FakeDesktopIdleMonitor(supported: false),
      ),
      rgbLightingStoreProvider.overrideWithValue(MemoryLightingProfiles()),
    ],
  );
  container.read(windowVisibleProvider.notifier).setVisible(false);
  container.listen(automationRuntimeProvider, (_, _) {});
  return container;
}

void main() {
  testWidgets(
    'hidden startup applies the assigned profile once when keyboard discovery finishes',
    (tester) async {
      final keyboard = _LoginKeyboard();
      final container = _startHidden(keyboard);
      try {
        await tester.pump(Duration.zero);
        expect(keyboard.probes, 1);
        expect(keyboard.writes, isEmpty);
        keyboard.firstProbe.complete(RecordingKeyboard.device);
        await tester.pump(Duration.zero);
        await tester.pump(const Duration(seconds: 30));
        expect(keyboard.writes, [
          MemoryLightingProfiles().loadProfile('Night')!.keyColors,
        ]);
        expect(container.read(rgbLightingBlocProvider).errorMessage, isNull);
      } finally {
        container.dispose();
      }
    },
  );
}
