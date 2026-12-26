import 'package:fl_chart/fl_chart.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:legion_frontend/features/fans/models/fan_curve.dart';
import 'package:legion_frontend/features/fans/view/fan_curve_editor.dart';
import 'package:yaru/yaru.dart';

FanCurve _curve() => FanCurve(
  name: 'widget-test',
  fan1MaxRpm: 5000,
  fan2MaxRpm: 5000,
  points: List.generate(10, (index) {
    final cpuUpper = 20 + index * 7;
    final gpuUpper = 25 + index * 7;
    return FanCurvePoint(
      fan1Rpm: 500 + index * 350,
      fan2Rpm: 800 + index * 400,
      cpuLowerTemp: cpuUpper - 3,
      cpuUpperTemp: cpuUpper,
      gpuLowerTemp: gpuUpper - 4,
      gpuUpperTemp: gpuUpper,
      icLowerTemp: 30 + index,
      icUpperTemp: 35 + index,
      accel: 4 + index,
      decel: 14 + index,
    );
  }),
);

void main() {
  testWidgets('lays out without overflow at compact width', (tester) async {
    await _pumpEditor(tester, width: 320, dirty: true);

    expect(tester.takeException(), isNull);
    expect(find.text('Selected point'), findsWidgets);
    expect(find.text('Point 1 of 10'), findsOneWidget);
    await _expandPreciseControls(tester);
    expect(find.byKey(const ValueKey('fan-point-selector')), findsOneWidget);
  });

  testWidgets('lays out without overflow at wide width', (tester) async {
    await _pumpEditor(tester, width: 1000);

    expect(tester.takeException(), isNull);
    expect(find.byKey(const ValueKey('fan-curve-chart-plot')), findsOneWidget);
  });

  testWidgets('GPU edits preserve unrelated point fields', (tester) async {
    FanCurvePoint? changedPoint;
    final original = _curve().points[8];
    await _pumpEditor(
      tester,
      width: 800,
      channel: FanChannel.gpu,
      onPointChanged: (_, point) => changedPoint = point,
    );

    await _expandPreciseControls(tester);
    await tester.tap(
      find.descendant(
        of: find.byKey(const ValueKey('fan-point-selector')),
        matching: find.text('9'),
      ),
    );
    await tester.pump();
    expect(find.text('81°C'), findsWidgets);
    expect(find.textContaining('4000 RPM'), findsOneWidget);

    final temperatureSlider = tester.widget<Slider>(
      find.byKey(const ValueKey('fan-temperature-slider')),
    );
    temperatureSlider.onChanged!(82);
    await tester.pump();
    expect(
      changedPoint,
      original.copyWith(gpuUpperTemp: 82),
      reason:
          'GPU temperature edits must preserve both fan RPMs and all fields',
    );

    final speedSlider = tester.widget<Slider>(
      find.byKey(const ValueKey('fan-speed-slider')),
    );
    speedSlider.onChanged!(72);
    await tester.pump();
    expect(
      changedPoint,
      original.copyWith(gpuUpperTemp: 82, fan2Rpm: 3600),
      reason: '72 percent must be written as RPM in the 5000 RPM domain',
    );
  });

  testWidgets('point selector exposes every point and sliders accept arrows', (
    tester,
  ) async {
    FanCurvePoint? changedPoint;
    await _pumpEditor(
      tester,
      width: 800,
      onPointChanged: (_, point) => changedPoint = point,
    );
    await _expandPreciseControls(tester);

    final selector = tester.widget<Wrap>(
      find.byKey(const ValueKey('fan-point-selector')),
    );
    expect(selector.children, hasLength(10));
    expect(
      find.descendant(
        of: find.byKey(const ValueKey('fan-point-selector')),
        matching: find.text('10'),
      ),
      findsOneWidget,
    );

    await tester.tap(find.byKey(const ValueKey('fan-speed-slider')));
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await tester.pump();

    expect(changedPoint, isNotNull);
    expect(changedPoint!.fan1Rpm, greaterThan(_curve().points.first.fan1Rpm!));
  });

  testWidgets('drag maps exact plot bounds to temperature and RPM', (
    tester,
  ) async {
    int? changedIndex;
    FanCurvePoint? changedPoint;
    await _pumpEditor(
      tester,
      width: 800,
      onPointChanged: (index, point) {
        changedIndex = index;
        changedPoint = point;
      },
    );

    final plot = find.byKey(const ValueKey('fan-curve-chart-plot'));
    final size = tester.getSize(plot);
    final origin = tester.getTopLeft(plot);
    final gesture = await tester.startGesture(
      origin + Offset(size.width * 0.76, size.height * 0.34),
    );
    await gesture.moveTo(
      origin + Offset(size.width * 0.76, size.height * 0.25),
    );
    await tester.pump();
    await gesture.up();
    await tester.pump();

    expect(changedIndex, 8);
    expect(changedPoint!.cpuUpperTemp, closeTo(76, 1));
    expect(changedPoint!.fan1Rpm, 3650);
    await _expandPreciseControls(tester);
    final selected = tester.widget<ChoiceChip>(
      find.widgetWithText(ChoiceChip, '9'),
    );
    expect(selected.selected, isTrue);
    expect(
      tester
          .widget<Slider>(find.byKey(const ValueKey('fan-speed-slider')))
          .value,
      73,
    );
  });

  testWidgets('edits stay within hysteresis and neighboring curve points', (
    tester,
  ) async {
    FanCurvePoint? changedPoint;
    await _pumpEditor(
      tester,
      width: 800,
      onPointChanged: (_, point) => changedPoint = point,
    );
    await _expandPreciseControls(tester);

    final temperatureSlider = tester.widget<Slider>(
      find.byKey(const ValueKey('fan-temperature-slider')),
    );
    temperatureSlider.onChanged!(0);
    await tester.pump();
    expect(changedPoint!.cpuUpperTemp, _curve().points.first.cpuLowerTemp);

    final speedSlider = tester.widget<Slider>(
      find.byKey(const ValueKey('fan-speed-slider')),
    );
    speedSlider.onChanged!(100);
    await tester.pump();
    expect(changedPoint!.fan1Rpm, _curve().points[1].fan1Rpm);
  });

  testWidgets('tooltip-only dragging leaves the editor controls untouched', (
    tester,
  ) async {
    var edits = 0;
    await _pumpEditor(tester, width: 800, onPointChanged: (_, _) => edits++);
    await _expandPreciseControls(tester);
    final plot = find.byKey(const ValueKey('fan-curve-chart-plot'));
    final origin = tester.getTopLeft(plot);
    final size = tester.getSize(plot);
    final gesture = await tester.startGesture(
      origin + Offset(size.width * 0.2, size.height * 0.9),
    );
    await gesture.moveTo(origin + Offset(-30, size.height + 30));
    await tester.pump();
    final editsAtBoundary = edits;
    expect(editsAtBoundary, greaterThan(0));
    final save = tester.widget(find.byKey(const ValueKey('fan-curve-save')));
    final summary = tester.widget(find.text('Point 1 of 10'));
    final slider = tester.widget(
      find.byKey(const ValueKey('fan-speed-slider')),
    );

    await gesture.moveTo(origin + Offset(-60, size.height + 60));
    await tester.pump();
    expect(edits, editsAtBoundary);
    expect(
      tester.widget(find.byKey(const ValueKey('fan-curve-save'))),
      same(save),
    );
    expect(tester.widget(find.text('Point 1 of 10')), same(summary));
    expect(
      tester.widget(find.byKey(const ValueKey('fan-speed-slider'))),
      same(slider),
    );
    await gesture.up();
    await tester.pump();
    expect(
      tester.widget(find.byKey(const ValueKey('fan-curve-save'))),
      same(save),
    );
  });

  testWidgets('subpixel dragging moves the tooltip without another edit', (
    tester,
  ) async {
    var edits = 0;
    await _pumpEditor(tester, width: 800, onPointChanged: (_, _) => edits++);
    final plot = find.byKey(const ValueKey('fan-curve-chart-plot'));
    final origin = tester.getTopLeft(plot);
    final size = tester.getSize(plot);
    final gesture = await tester.startGesture(
      origin + Offset(size.width * 0.2, size.height * 0.9),
    );
    await gesture.moveTo(origin + Offset(size.width * 0.25, size.height * 0.9));
    await tester.pump();
    final editsBeforeMovement = edits;
    final tooltip = find.text('25°  ·  10%');
    final tooltipPosition = tester.getTopLeft(tooltip);
    final save = tester.widget(find.byKey(const ValueKey('fan-curve-save')));

    await gesture.moveBy(const Offset(0.01, 0));
    await tester.pump();
    expect(edits, editsBeforeMovement);
    expect(tester.getTopLeft(tooltip).dx, greaterThan(tooltipPosition.dx));
    expect(
      tester.widget(find.byKey(const ValueKey('fan-curve-save'))),
      same(save),
    );

    await gesture.moveBy(Offset(0, -size.height * 0.01));
    await tester.pump();
    expect(edits, editsBeforeMovement + 1);
    expect(find.text('25°  ·  11%'), findsOneWidget);
    await gesture.cancel();
    await tester.pump();
    expect(find.text('25°  ·  11%'), findsNothing);
  });

  testWidgets('applying a curve clears an active drag and prevents edits', (
    tester,
  ) async {
    var edits = 0;
    await _pumpEditor(tester, width: 800, onPointChanged: (_, _) => edits++);
    final plot = find.byKey(const ValueKey('fan-curve-chart-plot'));
    final origin = tester.getTopLeft(plot);
    final size = tester.getSize(plot);
    final gesture = await tester.startGesture(
      origin + Offset(size.width * 0.2, size.height * 0.9),
    );
    await gesture.moveTo(origin + Offset(size.width * 0.25, size.height * 0.9));
    await tester.pump();
    expect(find.text('25°  ·  10%'), findsOneWidget);
    final editsBeforeApplying = edits;

    await _pumpEditor(
      tester,
      width: 800,
      isApplying: true,
      onPointChanged: (_, _) => edits++,
    );
    expect(find.text('25°  ·  10%'), findsNothing);
    await gesture.moveBy(const Offset(0, -30));
    await gesture.up();
    await tester.pump();
    expect(edits, editsBeforeApplying);
    expect(tester.takeException(), isNull);
  });

  testWidgets('speed-only firmware shows a step chart and validation copy', (
    tester,
  ) async {
    await _pumpEditor(
      tester,
      width: 320,
      curve: const FanCurve(
        name: 'firmware',
        schema: FanCurveSchema.speedOnly,
        speedUnit: FanSpeedUnit.level,
        writeStatus: FanCurveWriteStatus.unvalidated,
        points: [
          FanCurvePoint(fan1Level: 1, fan1Rpm: 1200, fan2Rpm: 1100),
          FanCurvePoint(fan1Level: 2, fan1Rpm: 1800, fan2Rpm: 1700),
        ],
      ),
    );

    expect(find.byKey(const ValueKey('fan-step-chart')), findsOneWidget);
    expect(find.byKey(const ValueKey('fan-speed-table')), findsNothing);
    expect(find.text('Fan speed steps'), findsOneWidget);
    expect(
      find.textContaining('requires fan-table write validation'),
      findsOneWidget,
    );
    expect(find.textContaining('compatible models list'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('a qualified shared table edits one level for both fans', (
    tester,
  ) async {
    const curve = FanCurve(
      name: 'shared-levels',
      schema: FanCurveSchema.speedOnly,
      speedUnit: FanSpeedUnit.level,
      fan1LevelRpmTable: [
        0,
        1800,
        1900,
        2100,
        2400,
        2800,
        2900,
        3600,
        4100,
        4700,
      ],
      fan2LevelRpmTable: [
        0,
        1500,
        1700,
        2000,
        2300,
        2700,
        2800,
        3500,
        4000,
        4600,
      ],
      points: [
        FanCurvePoint(fan1Level: 1, fan1Rpm: 0, fan2Rpm: 0),
        FanCurvePoint(fan1Level: 2, fan1Rpm: 1800, fan2Rpm: 1500),
      ],
    );
    FanCurvePoint? changed;
    var saves = 0;
    await _pumpEditor(
      tester,
      width: 320,
      curve: curve,
      dirty: true,
      onPointChanged: (index, point) {
        expect(index, 0);
        changed = point;
      },
      onSave: () => saves++,
    );

    await tester.tap(find.byKey(const ValueKey('fan-level-value')));
    await tester.pumpAndSettle();
    expect(find.text('Level 3 · 1900 RPM'), findsNothing);
    await tester.tap(find.text('Level 2 · 1800 RPM'));
    await tester.pumpAndSettle();
    expect(changed?.fan1Level, 2);
    expect(changed?.fan1Rpm, 1800);
    expect(changed?.fan2Rpm, 1500);
    await tester.tap(find.byKey(const ValueKey('fan-curve-save')));
    expect(saves, 1);
    expect(tester.takeException(), isNull);

    await tester.pumpWidget(const SizedBox.shrink());
    await _pumpEditor(
      tester,
      width: 320,
      curve: curve.copyWith(writeStatus: FanCurveWriteStatus.requiresCustom),
    );
    expect(find.byKey(const ValueKey('fan-level-value')), findsNothing);
    expect(find.text('Saved Custom fan speed steps'), findsOneWidget);
    expect(
      find.text(
        'These saved levels apply only in Custom mode. Select Custom mode on the Power page to use or edit them.',
      ),
      findsOneWidget,
    );
  });

  testWidgets(
    'inactive custom table clarifies active mode and suppresses bar highlight',
    (tester) async {
      const accent = Color(0xFF8056D6);
      const curve = FanCurve(
        name: 'shared-levels',
        schema: FanCurveSchema.speedOnly,
        speedUnit: FanSpeedUnit.level,
        writeStatus: FanCurveWriteStatus.requiresCustom,
        points: [
          FanCurvePoint(fan1Level: 1, fan1Rpm: 0, fan2Rpm: 0),
          FanCurvePoint(fan1Level: 2, fan1Rpm: 1800, fan2Rpm: 1500),
        ],
      );

      List<Color?> barColors() {
        final chart = tester.widget<BarChart>(
          find.descendant(
            of: find.byKey(const ValueKey('fan-step-chart')),
            matching: find.byType(BarChart),
          ),
        );
        return [
          for (final group in chart.data.barGroups) group.barRods.single.color,
        ];
      }

      await _pumpEditor(tester, width: 420, curve: curve, currentRpm: 1800);
      expect(find.text('Saved Custom fan speed steps'), findsOneWidget);
      expect(
        find.text(
          'These saved levels apply only in Custom mode. Select Custom mode on the Power page to use or edit them.',
        ),
        findsOneWidget,
      );
      expect(find.byKey(const ValueKey('fan-level-value')), findsNothing);
      expect(barColors(), everyElement(isNot(accent)));

      await _pumpEditor(
        tester,
        width: 420,
        curve: curve,
        platformProfile: 'low-power',
        currentRpm: 0,
      );
      expect(find.text('Saved Custom fan speed steps'), findsOneWidget);
      expect(
        find.text(
          'Quiet mode controls the fans now. Select Custom mode on the Power page to use or edit these saved levels.',
        ),
        findsOneWidget,
      );
      expect(barColors(), everyElement(isNot(accent)));

      await _pumpEditor(
        tester,
        width: 420,
        curve: curve.copyWith(writeStatus: FanCurveWriteStatus.requiresAc),
        platformProfile: 'low-power',
        currentRpm: 0,
      );
      expect(find.text('Saved Custom fan speed steps'), findsOneWidget);
      expect(
        find.text(
          'Quiet mode controls the fans now. Connect AC power and select Custom mode on the Power page to use or edit these saved levels.',
        ),
        findsOneWidget,
      );
      expect(barColors(), everyElement(isNot(accent)));

      await _pumpEditor(
        tester,
        width: 420,
        curve: curve.copyWith(writeStatus: FanCurveWriteStatus.supported),
        platformProfile: 'custom',
        currentRpm: 1800,
      );
      expect(find.text('Fan speed steps'), findsOneWidget);
      expect(barColors(), [isNot(accent), accent]);
    },
  );

  testWidgets('save is enabled only while dirty and not applying', (
    tester,
  ) async {
    var saves = 0;
    await _pumpEditor(tester, width: 800, onSave: () => saves++);
    expect(
      tester
          .widget<FilledButton>(find.byKey(const ValueKey('fan-curve-save')))
          .onPressed,
      isNull,
    );

    await _pumpEditor(tester, width: 800, dirty: true, onSave: () => saves++);
    expect(find.textContaining('Unsaved changes'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('fan-curve-save')));
    expect(saves, 1);

    await _pumpEditor(
      tester,
      width: 800,
      dirty: true,
      isApplying: true,
      onSave: () => saves++,
    );
    await _expandPreciseControls(tester);
    expect(
      tester
          .widget<FilledButton>(find.byKey(const ValueKey('fan-curve-save')))
          .onPressed,
      isNull,
    );
    expect(
      tester
          .widget<Slider>(find.byKey(const ValueKey('fan-temperature-slider')))
          .onChanged,
      isNull,
    );
  });

  testWidgets('supports 9-point EC curves up to 127 C and keeps scale dirty', (
    tester,
  ) async {
    final ecCurve = FanCurve(
      name: 'ec-127',
      fan1MaxRpm: 4500,
      fan2MaxRpm: 4500,
      points: List.generate(9, (index) {
        final upper = index == 8 ? 127 : 40 + index * 6;
        final lower = index == 0 ? 0 : (index == 8 ? 85 : upper - 4);
        return FanCurvePoint(
          fan1Rpm: 500 + index * 400,
          fan2Rpm: 500 + index * 400,
          cpuLowerTemp: lower,
          cpuUpperTemp: upper,
          gpuLowerTemp: lower,
          gpuUpperTemp: upper,
          icLowerTemp: lower,
          icUpperTemp: upper,
          accel: 2,
          decel: 2,
        );
      }),
    );
    FanCurvePoint? changedPoint;
    await _pumpEditor(
      tester,
      width: 800,
      curve: ecCurve,
      dirty: true,
      onPointChanged: (_, point) => changedPoint = point,
    );
    expect(tester.takeException(), isNull);

    await _expandPreciseControls(tester);
    await tester.tap(
      find.descendant(
        of: find.byKey(const ValueKey('fan-point-selector')),
        matching: find.text('9'),
      ),
    );
    await tester.pump();
    expect(find.text('127°C'), findsWidgets);
    expect(
      tester
          .widget<Slider>(find.byKey(const ValueKey('fan-temperature-slider')))
          .max,
      127,
    );

    final plot = find.byKey(const ValueKey('fan-curve-chart-plot'));
    final origin = tester.getTopLeft(plot);
    final size = tester.getSize(plot);
    final gesture = await tester.startGesture(
      origin + Offset(size.width - 1, size.height * 0.2),
    );
    await gesture.moveTo(origin + Offset(size.width - 1, size.height * 0.1));
    await tester.pump();
    await gesture.up();
    await tester.pump();
    expect(changedPoint?.cpuUpperTemp, 127);
    expect(changedPoint?.fan1Rpm, greaterThan(ecCurve.points.last.fan1Rpm!));

    final slider = tester.widget<Slider>(
      find.byKey(const ValueKey('fan-temperature-slider')),
    );
    slider.onChanged!(95);
    await tester.pump();
    expect(changedPoint?.cpuUpperTemp, 95);
    expect(
      tester
          .widget<Slider>(find.byKey(const ValueKey('fan-temperature-slider')))
          .max,
      127,
    );
  });
}

Future<void> _pumpEditor(
  WidgetTester tester, {
  required double width,
  FanCurve? curve,
  bool dirty = false,
  bool isApplying = false,
  FanChannel channel = FanChannel.cpu,
  String? platformProfile,
  int? currentRpm,
  void Function(int index, FanCurvePoint point)? onPointChanged,
  VoidCallback? onSave,
}) async {
  tester.view.physicalSize = Size(width, 1200);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);

  await tester.pumpWidget(
    YaruTheme(
      data: const YaruThemeData(),
      builder: (context, yaru, child) => MaterialApp(
        theme: yaru.theme,
        home: Scaffold(
          body: SingleChildScrollView(
            padding: const EdgeInsets.all(20),
            child: _EditorHarness(
              curve: curve ?? _curve(),
              dirty: dirty,
              isApplying: isApplying,
              channel: channel,
              platformProfile: platformProfile,
              currentRpm: currentRpm,
              onPointChanged: onPointChanged,
              onSave: onSave,
            ),
          ),
        ),
      ),
    ),
  );
  await tester.pump();
}

class _EditorHarness extends StatefulWidget {
  const _EditorHarness({
    required this.curve,
    required this.dirty,
    required this.isApplying,
    required this.channel,
    this.platformProfile,
    this.currentRpm,
    this.onPointChanged,
    this.onSave,
  });

  final FanCurve curve;
  final bool dirty;
  final bool isApplying;
  final FanChannel channel;
  final String? platformProfile;
  final int? currentRpm;
  final void Function(int index, FanCurvePoint point)? onPointChanged;
  final VoidCallback? onSave;

  @override
  State<_EditorHarness> createState() => _EditorHarnessState();
}

class _EditorHarnessState extends State<_EditorHarness> {
  late FanCurve _curve = widget.curve;

  @override
  void didUpdateWidget(covariant _EditorHarness oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.curve != oldWidget.curve) {
      _curve = widget.curve;
    }
  }

  @override
  Widget build(BuildContext context) {
    return FanCurveEditor(
      curve: _curve,
      channel: widget.channel,
      currentTemperature: widget.channel == FanChannel.cpu ? 64 : 58,
      currentRpm:
          widget.currentRpm ?? (widget.channel == FanChannel.cpu ? 2180 : 1940),
      accent: const Color(0xFF8056D6),
      platformProfile: widget.platformProfile,
      enabled: true,
      dirty: widget.dirty,
      isApplying: widget.isApplying,
      onPointChanged: (index, point) {
        setState(() => _curve = _curve.copyWithPoint(index, point));
        widget.onPointChanged?.call(index, point);
      },
      onSave: widget.onSave,
    );
  }
}

Future<void> _expandPreciseControls(WidgetTester tester) async {
  await tester.tap(find.text('Precise point controls'));
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 300));
}
