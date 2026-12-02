import 'package:flutter_test/flutter_test.dart';
import 'package:hive_ce/hive.dart';
import 'package:material_ui/material_ui.dart';
import 'package:legion_frontend/features/lighting/providers/lighting_provider.dart';
import 'package:legion_frontend/features/lighting/repository/keyboard_idle_store.dart';

import '../../test/support/fake_desktop_idle_monitor.dart';
import '../support/journey.dart';
import '../support/keyboard_journey.dart';
import '../support/safe_app.dart';
import '../support/safe_lighting.dart';

void main() {
  testWidgets('idle keyboard restores its painting on desktop activity', (
    tester,
  ) async {
    final app = await SafeApp.create();
    final lighting = SafeLighting(app);
    final idle = FakeDesktopIdleMonitor();
    final preferences = KeyboardIdleStore(Hive.box<dynamic>('preferences'));
    addTearDown(() async {
      await tester.pumpWidget(const SizedBox.shrink());
      await app.dispose();
    });
    await app.launch(
      additionalOverrides: [
        ...lighting.overrides,
        desktopIdleMonitorProvider.overrideWithValue(idle),
        keyboardIdleStoreProvider.overrideWithValue(preferences),
      ],
    );
    await openLighting(tester);
    await paintKeyboard(tester, lighting, '1133FF');
    final toggle = find.text('Turn off when idle');
    await tester.ensureVisible(toggle);
    await tester.tap(toggle);
    await waitFor(
      tester,
      () => idle.notify != null,
      description: 'desktop idle watch',
    );
    expect(preferences.enabled, isTrue);
    await tester.tap(find.text('1 minute'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('30 seconds').last);
    await waitFor(
      tester,
      () =>
          preferences.timeout == KeyboardIdleTimeout.thirtySeconds &&
          idle.notify != null,
      description: 'saved 30-second timeout',
    );
    idle.notify!(true);
    await waitFor(
      tester,
      () => lighting.writes.last.first == '000000',
      description: 'keyboard turns off',
    );
    idle.notify!(false);
    await waitFor(
      tester,
      () => lighting.writes.last.first == '1133FF',
      description: 'original keyboard colors',
    );
    expect(lighting.writes.last, ['1133FF', '1133FF', '1133FF']);
  });
}
