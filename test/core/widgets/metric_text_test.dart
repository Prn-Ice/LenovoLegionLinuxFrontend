import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:legion_frontend/core/widgets/metric_format.dart';
import 'package:legion_frontend/core/widgets/metric_text.dart';

void main() {
  const scheme = ColorScheme.dark();

  test(
    'mono telemetry roles render in the Yaru-bundled Ubuntu Mono, not sans',
    () {
      final styles = <TextStyle>[
        monoStatValueStyle,
        monoGaugeStyle(116, scheme.onSurface),
        monoGaugeStyle(82, scheme.onSurface, fontSize: 20),
        monoReadoutStyle(scheme.onSurface),
        monoBarStyle(scheme.onSurface),
        monoBarStyle(
          scheme.onSurface,
          fontSize: 22,
          fontWeight: FontWeight.w700,
        ),
        monoUnitStyle(scheme),
        monoMetaStyle(scheme),
        monoMetaStyle(
          scheme,
          color: scheme.primary,
          fontWeight: FontWeight.w700,
        ),
        monoFactStyle(scheme),
        monoFactStyle(
          scheme,
          color: scheme.onSurface,
          fontWeight: FontWeight.w500,
        ),
      ];

      for (final style in styles) {
        // Setting `package: 'yaru'` makes Flutter rewrite the family to
        // 'packages/yaru/UbuntuMono'; assert both halves so a dropped package
        // (which silently falls back to sans) fails the test.
        expect(style.fontFamily, contains(kMonoFontFamily));
        expect(style.fontFamily, contains(kMonoFontPackage));
      }
    },
  );
}
