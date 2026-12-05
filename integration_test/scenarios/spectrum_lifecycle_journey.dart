import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:legion_frontend/features/lighting/view/lighting_page.dart';

import '../support/journey.dart';
import '../support/safe_app.dart';
import '../support/safe_spectrum.dart';

void main() {
  testWidgets(
    'paints native Spectrum and stops software animation on dispose',
    (tester) async {
      final app = await SafeApp.create();
      final spectrum = await SafeSpectrum.create(app);
      addTearDown(() async {
        await tester.pumpWidget(const SizedBox.shrink());
        await app.dispose();
      });
      await app.launch(additionalOverrides: spectrum.overrides);
      expect(spectrum.service.inspectHidraw().outcome.name, 'supported');

      await waitFor(
        tester,
        () => find.text('Lighting').hitTestable().evaluate().isNotEmpty,
        description: 'Lighting navigation control',
      );
      await tester.tap(find.text('Lighting').hitTestable().first);
      await waitFor(
        tester,
        () =>
            find.byType(LightingPage).evaluate().isNotEmpty &&
            find.text('Legion Keyboard').evaluate().isNotEmpty &&
            find.textContaining('Native Spectrum').evaluate().isNotEmpty,
        description:
            'native Spectrum identity selected by the real discovery path',
      );
      expect(spectrum.openRgbProbes, [
        ['--list-devices'],
      ]);
      await tester.pumpAndSettle();

      final colorField = find.byWidgetPredicate(
        (widget) => widget is TextField && widget.decoration?.prefixText == '#',
      );
      await tester.ensureVisible(colorField);
      await tester.enterText(colorField, '12A4EF');
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await waitFor(
        tester,
        () => spectrum.io.reports.any((report) => report[1] == 0xcb),
        description: 'native Spectrum firmware Static profile report after a UI paint',
      );
      // Solid whole-keyboard #12A4EF uses firmware Static (0xCB / 0x0B) with
      // raw RGB bytes [0x12, 0xA4, 0xEF] and no Direct (0xA1) frame.
      expect(spectrum.io.reports.where((r) => r[1] == 0xa1), isEmpty);
      final staticReport = spectrum.io.reports.firstWhere(
        (report) =>
            report[1] == 0xcb &&
            report[10] == 0x0b &&
            report[22] == 0x12 &&
            report[23] == 0xa4 &&
            report[24] == 0xef,
      );
      expect(staticReport.sublist(0, 2), [7, 0xcb]);
      expect(staticReport[4], 2);
      expect(staticReport.sublist(22, 25), [0x12, 0xa4, 0xef]);
      expect(spectrum.openRgbProbes, [
        ['--list-devices'],
      ]);

      final framesBeforePulse = spectrum.io.reports
          .where((report) => report[1] == 0xa1)
          .length;
      await tester.ensureVisible(find.text('Pulse'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Pulse'));
      await waitFor(
        tester,
        () =>
            spectrum.io.reports.where((report) => report[1] == 0xa1).length >=
            framesBeforePulse + 3,
        description:
            'multiple software animation frames through native Spectrum',
      );
      expect(
        spectrum.io.reports.any(
          (report) => report[1] == 0xd0 && report[4] == 0x01,
        ),
        isTrue,
      );
      await tester.pumpWidget(const SizedBox.shrink());
      await waitFor(
        tester,
        () => spectrum.io.closeCount == 1,
        description: 'native HID closed during provider disposal',
      );
      final writesAfterClose = spectrum.io.reports.length;
      await tester.pump(const Duration(milliseconds: 500));
      await tester.pump(const Duration(milliseconds: 500));
      await tester.pump(const Duration(milliseconds: 500));
      expect(spectrum.io.closeCount, 1);
      expect(spectrum.io.reports.length, writesAfterClose);
      await tester.pump(const Duration(milliseconds: 500));
      expect(spectrum.io.closeCount, 1);
      expect(spectrum.io.reports.length, writesAfterClose);
      expect(spectrum.io.openCount, 1);
    },
  );
}
