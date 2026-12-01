import 'package:material_ui/material_ui.dart';
import 'package:yaru/yaru.dart';

import '../../../core/theme/legion_accent.dart';
import '../../../core/widgets/legion_mark.dart';
import '../models/platform_event.dart';

class PlatformOsd extends StatelessWidget {
  const PlatformOsd({super.key, required this.event});

  final PlatformEvent event;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final accent =
        LegionAccent.fromPowerModeValue(event.powerModeValue)?.color ??
        scheme.primary;
    final title = event.title;
    final value = event.displayValue ?? 'Unavailable';
    final (icon, brightness) = switch (event) {
      PowerModeChanged() => (YaruIcons.power, null),
      KeyboardBrightnessChanged(:final validFraction) => (
        YaruIcons.keyboard,
        validFraction,
      ),
      FanBoostChanged() => (YaruIcons.snow, null),
      AutomationChanged() => (null, null),
    };

    return Semantics(
      container: true,
      label: '$title: $value',
      child: ExcludeSemantics(
        child: Material(
          color: scheme.surfaceContainerHighest,
          elevation: 8,
          shadowColor: scheme.shadow,
          borderRadius: BorderRadius.circular(16),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 360),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 14),
              child: SingleChildScrollView(
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (icon == null)
                      LegionMark(color: accent, size: 28)
                    else
                      Icon(icon, color: accent, size: 28),
                    const SizedBox(width: 14),
                    Flexible(
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(title, style: theme.textTheme.bodySmall),
                          const SizedBox(height: 3),
                          Text(value, style: theme.textTheme.titleSmall),
                          if (brightness != null) ...[
                            const SizedBox(height: 8),
                            LinearProgressIndicator(
                              value: brightness,
                              color: accent,
                              backgroundColor: scheme.onSurface.withValues(
                                alpha: 0.12,
                              ),
                              borderRadius: BorderRadius.circular(4),
                            ),
                          ],
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
