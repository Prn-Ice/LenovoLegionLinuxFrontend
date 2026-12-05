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
        expect(next.topLeft, within(distance: 1e-9, from: previous.topRight));
      }
      expect(
        key('Backspace').topRight,
        within(distance: 1e-9, from: key('Num Lock').topLeft),
      );
      expect(key('Up Arrow').top, closeTo(key('Space').top, 1e-9));
      expect(
        key('Down Arrow').topCenter,
        within(distance: 1e-9, from: key('Up Arrow').bottomCenter),
      );
      expect(
        key('Left Arrow').topRight,
        within(distance: 1e-9, from: key('Down Arrow').topLeft),
      );
      expect(
        key('Right Arrow').topLeft,
        within(distance: 1e-9, from: key('Down Arrow').topRight),
      );
      final plus = key('Number Pad +');
      final enter = key('Number Pad Enter');
      expect(plus.top, closeTo(key('Number Pad 9').top, 1e-9));
      expect(plus.bottom, closeTo(key('Number Pad 6').bottom, 1e-9));
      expect(enter.top, closeTo(key('Number Pad 3').top, 1e-9));
      expect(enter.bottom, closeTo(key('Number Pad .').bottom, 1e-9));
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

  testWidgets(
    'fills available desktop card width instead of stopping at a narrow cap',
    (tester) async {
      tester.view.physicalSize = const Size(1000, 700);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Align(
              alignment: Alignment.topLeft,
              child: SizedBox(
                width: 960,
                child: KeyboardPreview(
                  leds: const [],
                  keyColors: const [],
                  enabled: true,
                  onPaint: (_) {},
                  onErase: (_) {},
                  onPick: (_) {},
                ),
              ),
            ),
          ),
        ),
      );

      final escapeRect = tester.getRect(
        find.byKey(const ValueKey('Key: Escape')),
      );
      final pageDownRect = tester.getRect(
        find.byKey(const ValueKey('Key: Page Down')),
      );
      expect(escapeRect.left, closeTo(0.0, 0.01));
      expect(pageDownRect.right, closeTo(960.0, 0.01));
    },
  );

  testWidgets(
    'centers and caps key size when container exceeds max keyboard width',
    (tester) async {
      tester.view.physicalSize = const Size(1600, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Align(
              alignment: Alignment.topLeft,
              child: SizedBox(
                width: 1600,
                child: KeyboardPreview(
                  leds: const [],
                  keyColors: const [],
                  enabled: true,
                  onPaint: (_) {},
                  onErase: (_) {},
                  onPick: (_) {},
                ),
              ),
            ),
          ),
        ),
      );

      final escapeRect = tester.getRect(
        find.byKey(const ValueKey('Key: Escape')),
      );
      final pageDownRect = tester.getRect(
        find.byKey(const ValueKey('Key: Page Down')),
      );
      expect(escapeRect.left, closeTo(208.0, 0.01));
      expect(pageDownRect.right, closeTo(1392.0, 0.01));
      expect(pageDownRect.right - escapeRect.left, closeTo(1184.0, 0.01));
    },
  );

  testWidgets('renders custom hint when provided and default paint hint otherwise', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: KeyboardPreview(
            leds: const [],
            keyColors: const [],
            enabled: true,
            onPaint: (_) {},
            onErase: (_) {},
            onPick: (_) {},
          ),
        ),
      ),
    );
    expect(find.textContaining('Click or drag to paint'), findsOneWidget);

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: KeyboardPreview(
            leds: const [],
            keyColors: const [],
            enabled: false,
            hint: 'Select Custom keys below to paint individual keys.',
            onPaint: (_) {},
            onErase: (_) {},
            onPick: (_) {},
          ),
        ),
      ),
    );
    expect(
      find.text('Select Custom keys below to paint individual keys.'),
      findsOneWidget,
    );
    expect(find.textContaining('Click or drag to paint'), findsNothing);
  });
}
