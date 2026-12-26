# Page template

Use [Dashboard](../lib/features/dashboard/) as the reference for pages, reusing the shared widgets and theme roles below.

## 1. Page skeleton

Build pages with `ConsumerWidget` or `ConsumerStatefulWidget`, watch Blocs via `ref.watch`, and render inside `AppPageBody`:

```dart
class PowerPage extends ConsumerWidget {
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final state = ref.watch(powerBlocProvider);
    final sensors = ref.watch(liveSensorBlocProvider);
    return AppPageBody(
      errorMessage: state.errorMessage,
      children: [ /* cards */ ],
    );
  }
}
```

- Blocs never listen to other Blocs; compose state in the page widget and pass values down.
- Configure the page title and refresh button in the window title bar ([navigation_shell.dart](../lib/features/navigation/view/navigation_shell.dart), `centerTitle: false`, `YaruWindowTitleBar.actions`), omitting `AppPageBody.title`.
- Pass `errorMessage` to `AppPageBody` and show routine success through the updated control itself ([error and feedback standard](error-and-feedback-standard.md)).

## 2. Cards, layout, and icons

- **`SurfaceCard`** ([surface_card.dart](../lib/core/widgets/surface_card.dart)): radius 13, `surfaceContainerHighest` fill, `onSurface @ 6%` border. Separate stacked cards with `SizedBox(height: 16)`.
- **`ResponsiveCardGrid`** ([responsive_card_grid.dart](../lib/core/widgets/responsive_card_grid.dart)): width-responsive grid for equal cards (quick controls, mode selectors).
- **Icons:** Use `YaruIcons.*` (not Material `Icons.*`) for navigation and actions, plus `FanIcon` for Fans (which Yaru lacks). For detected GPUs, render vendor marks from [assets/gpu_vendors/](../assets/gpu_vendors/README.md) in their vendor color on a neutral background with an accessible label.

## 3. Telemetry widgets

- **`MetricGauge`** ([metric_gauge.dart](../lib/core/widgets/metric_gauge.dart)): 270° radial gauge for temperatures and fan speeds (size 116 on Dashboard).
- **`MetricTile`** ([metric_tile.dart](../lib/core/widgets/metric_tile.dart)): label, tabular value, and thin progress bar for utilization or power rows.
- **`TelemetryHistoryCard`** ([telemetry_history_card.dart](../lib/features/analytics/view/widgets/telemetry_history_card.dart)): shared time-series chart tinted with the active accent. Pair with `SegmentedButton` at wide widths and `YaruPopupMenuButton` at narrow widths.
- Keep formatting and threshold logic in [metric_format.dart](../lib/core/widgets/metric_format.dart); flip gauges and bars to `colorScheme.error` past `criticalThreshold`.
- Label units explicitly, show `—` for missing readings, hide unavailable optional rows, and never substitute one sensor (such as iGPU vs dGPU) for another.

## 4. Typography

Use Yaru's `TextTheme` directly, overriding only `color` for muted hierarchy:

| Role | Yaru slot | Muted color |
| --- | --- | --- |
| Device or section name | `titleMedium` | — |
| Card or control title | `titleSmall` | — |
| Accent banner emphasis | `titleSmall` | `.copyWith(color: accent)` |
| Caption, gauge, or bar label | `bodySmall` | `onSurface @ 0.7` |
| Subtitle or secondary text | `bodySmall` | `onSurface @ 0.56` |
| Micro stat label | `labelSmall` | `onSurface @ 0.5` |

Render telemetry numbers in Yaru's bundled `UbuntuMono` (`package: 'yaru'`) via [metric_text.dart](../lib/core/widgets/metric_text.dart) (`monoStatValueStyle`, `monoGaugeStyle`, `monoBarStyle`, `monoUnitStyle`, `monoMetaStyle`, `monoFactStyle`). **Never call `.copyWith()` on a packaged mono style**—it can drop `package` and fall back to sans-serif ([metric_text_test.dart](../test/core/widgets/metric_text_test.dart)). Pass state colors as arguments instead.

## 5. Color and accent

- Use theme-relative neutrals (`scheme.onSurface.withValues(alpha: …)`) with muted alphas `0.7`, `0.56`, `0.5`, and `0.08` (tracks/hairlines) so light and dark themes stay legible.
- `appearanceThemes` resolves the observed power-mode accent once app-wide (Quiet = blue, Balanced = dark gray in light mode / near-white in dark mode, Performance = red, Custom = violet). Pages read `Theme.of(context).colorScheme.primary` and never assign custom page accents.
- Keep three color roles distinct: **interaction accent** (selected controls, focus, charts), **semantic status** (active green, warning, `colorScheme.error`), and **vendor identity** (GPU badges only—never tint controls or charts with vendor colors).
- Avoid nested `ColorScheme.copyWith(primary: …)`, which leaves Yaru subthemes stale; set selected properties directly on a component when it needs a semantic color.

## 6. Loading states and privileged actions

- Keep missing values as `null` across repositories, Blocs, and views. Show a loading state until the first read completes—never flash zeros or empty lists.
- Enable controls only when supported, match existing Yaru widgets, and show a hardware setting as active only after reading it back.
- Wrap routine, reversible toggles in `guard(canApply: ..., apply: ...)` so controls disable while busy and Polkit prompts only when no helper session is active (see [dashboard_page.dart](../lib/features/dashboard/view/dashboard_page.dart)).
- Reserve `confirmPrivilegedAction(...)` (and outlined `colorScheme.error` buttons) for disruptive, risky, or persistent writes—graphics mode switches, overclocking, boot-logo writes, maximum fan speed, fan-controller lock, or launch-time permissions. Name affected PIDs or PCI addresses when known.
- Keep [AppWindowFrame](../lib/app/view/app_window_frame.dart) transparent for Wayland corner clipping ([Linux window corners](dependencies.md#linux-window-corners)).
- Format only edited files (`dart format <edited_files>`) and run `flutter analyze` and `flutter test` before committing.
