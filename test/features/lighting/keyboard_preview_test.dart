import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:legion_frontend/features/lighting/models/keyboard_layout.dart';
import 'package:legion_frontend/features/lighting/view/keyboard_preview.dart';

void main() {
  testWidgets(
    'Legion ANSI navigation, arrows, and numpad match the laptop keyboard',
    (tester) async {
      const leds = ['Key: Number Pad Enter', 'Key: Number Pad +'];
      final painted = <int>[];
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: KeyboardPreview(
              leds: leds,
              keyColors: const [Colors.black, Colors.black],
              enabled: true,
              onPaint: painted.add,
              onErase: (_) {},
              onPick: (_) {},
            ),
          ),
        ),
      );
      Rect key(String name) =>
          tester.getRect(find.byKey(ValueKey('Key: $name')));
      final functionRow = [
        'F12',
        'Insert',
        'Print Screen',
        'Delete',
        'Home',
        'End',
        'Page Up',
        'Page Down',
      ];
      for (var i = 1; i < functionRow.length; i++) {
        final previous = key(functionRow[i - 1]);
        final next = key(functionRow[i]);
        expect(next.topLeft, previous.topRight);
      }
      expect(key('Backspace').topRight, key('Num Lock').topLeft);
      expect(key('Up Arrow').top, key('Space').top);
      expect(key('Down Arrow').topCenter, key('Up Arrow').bottomCenter);
      expect(key('Left Arrow').topRight, key('Down Arrow').topLeft);
      expect(key('Right Arrow').topLeft, key('Down Arrow').topRight);
      final plus = key('Number Pad +');
      final enter = key('Number Pad Enter');
      expect(plus.top, key('Number Pad 9').top);
      expect(plus.bottom, key('Number Pad 6').bottom);
      expect(enter.top, key('Number Pad 3').top);
      expect(enter.bottom, key('Number Pad .').bottom);
      for (final cap in [plus, enter]) {
        await tester.tapAt(cap.topCenter + const Offset(0, 4));
        await tester.tapAt(cap.bottomCenter - const Offset(0, 4));
      }
      expect(painted, [1, 1, 0, 0]);
    },
  );

  testWidgets('uses the supplied model layout and maps its key interaction', (
    tester,
  ) async {
    int? painted;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: KeyboardPreview(
            layout: const KeyboardLayout(
              name: 'Test layout',
              rows: [
                KeyRow(main: [KeyCap('Fixture key', 'Test')]),
              ],
              neonLeds: [],
              mainUnits: 1,
              numpadUnits: 0,
            ),
            leds: const ['Unshown key', 'Fixture key'],
            keyColors: const [Colors.black, Colors.white],
            enabled: true,
            onPaint: (index) => painted = index,
            onErase: (_) {},
            onPick: (_) {},
          ),
        ),
      ),
    );
    expect(find.text('Esc'), findsNothing);
    await tester.tap(find.text('Test'));
    expect(painted, 1);
    expect(tester.takeException(), isNull);
  });

  testWidgets('a key painted white renders a white fill (not transparent)', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData.dark(),
        home: Scaffold(
          body: KeyboardPreview(
            leds: const ['Key: Escape'],
            keyColors: const [Color(0xFFFFFFFF)],
            enabled: true,
            onPaint: (_) {},
            onErase: (_) {},
            onPick: (_) {},
          ),
        ),
      ),
    );

    final whiteFills = tester
        .widgetList<Container>(find.byType(Container))
        .where((c) {
          final d = c.decoration;
          return d is BoxDecoration && d.color == const Color(0xFFFFFFFF);
        });
    expect(whiteFills, isNotEmpty);
  });
}
