import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:legion_frontend/core/models/gpu_reading.dart';
import 'package:legion_frontend/features/fans/models/fan_curve.dart';
import 'package:legion_frontend/features/fans/view/fan_cooling_deck.dart';
import 'package:legion_frontend/features/sensors/models/live_sensor_snapshot.dart';
import 'package:legion_frontend/features/settings/models/fan_visual_style.dart';
import 'package:yaru/yaru.dart';

void main() {
  test('fanSpeedPercent handles missing, zero, normal, and over-max RPM', () {
    expect(fanSpeedPercent(null, 5000), isNull);
    expect(fanSpeedPercent(2100, null), isNull);
    expect(fanSpeedPercent(2100, 0), isNull);
    expect(fanSpeedPercent(0, 5000), 0);
    expect(fanSpeedPercent(2250, 5000), 45);
    expect(fanSpeedPercent(6000, 5000), 100);
  });

  test(
    'fanVisualRadiansPerSecond stops at zero/null and increases with RPM',
    () {
      expect(fanVisualRadiansPerSecond(null, 5000), 0.0);
      expect(fanVisualRadiansPerSecond(0, 5000), 0.0);
      expect(fanVisualRadiansPerSecond(-100, 5000), 0.0);

      final low = fanVisualRadiansPerSecond(1200, 5000);
      final mid = fanVisualRadiansPerSecond(2500, 5000);
      final max = fanVisualRadiansPerSecond(5000, 5000);
      final fallbackMax = fanVisualRadiansPerSecond(2500, null);

      expect(low, greaterThan(0.18));
      expect(low, lessThan(0.75));
      expect(mid, greaterThan(low * 2.5));
      expect(mid, lessThan(2.5));
      expect(max, closeTo(9.0, 0.001));
      expect(max, greaterThan(low * 10));
      expect(fallbackMax, closeTo(mid, 0.001));
    },
  );

  for (final style in FanVisualStyle.values) {
    for (final dark in [false, true]) {
      for (final width in [320.0, 420.0, 1100.0]) {
        testWidgets(
          'renders ${style.name} in ${dark ? 'dark' : 'light'} theme at ${width.toInt()}px without overflow',
          (tester) async {
            FanChannel? selected;
            await _pumpDeck(
              tester,
              width: width,
              dark: dark,
              visualStyle: style,
              selectedChannel: FanChannel.cpu,
              onChannelSelected: (channel) => selected = channel,
            );

            expect(tester.takeException(), isNull);
            expect(find.text('CPU fan'), findsOneWidget);
            expect(find.text('GPU fan'), findsOneWidget);
            expect(find.text('2100 RPM'), findsNWidgets(2));
            expect(find.text('43°C · 45% of max'), findsOneWidget);
            expect(find.text('41°C · 45% of max'), findsOneWidget);
            expect(find.text('Step 2 of 2 (estimated)'), findsNWidgets(2));

            await tester.tap(find.byKey(const ValueKey('fan-channel-gpu')));
            await tester.pump();
            expect(selected, FanChannel.gpu);
          },
        );
      }
    }
  }

  testWidgets('disables selection when onChannelSelected is null', (
    tester,
  ) async {
    await _pumpDeck(tester, width: 900, onChannelSelected: null);

    final cpuInkWell = tester.widget<InkWell>(
      find.byKey(const ValueKey('fan-channel-cpu')),
    );
    final gpuInkWell = tester.widget<InkWell>(
      find.byKey(const ValueKey('fan-channel-gpu')),
    );
    expect(cpuInkWell.onTap, isNull);
    expect(gpuInkWell.onTap, isNull);
  });

  testWidgets('exposes accessible semantics and optional third fan footer', (
    tester,
  ) async {
    await _pumpDeck(tester, width: 900, sensors: _sensors(fan3Rpm: 1650));

    expect(find.text('Additional fan'), findsOneWidget);
    expect(find.text('1650 RPM'), findsOneWidget);

    final cpuSemantics = tester.getSemantics(
      find.byKey(const ValueKey('fan-channel-cpu')),
    );
    expect(cpuSemantics.label, contains('CPU fan, selected, 2100 RPM'));
    expect(cpuSemantics.label, contains('43 degrees Celsius'));
  });

  testWidgets('hides third fan footer when fan3Rpm is null', (tester) async {
    await _pumpDeck(tester, width: 900, sensors: _sensors(fan3Rpm: null));

    expect(find.text('Additional fan'), findsNothing);
  });

  testWidgets(
    'animates rotor angle with RPM and freezes when paused or stopped',
    (tester) async {
      double cpuAngle() =>
          (tester
                      .widget<CustomPaint>(
                        find.byKey(const ValueKey('fan-rotor-cpu')),
                      )
                      .painter!
                  as FanRotorPainter)
              .angle;
      double gpuAngle() =>
          (tester
                      .widget<CustomPaint>(
                        find.byKey(const ValueKey('fan-rotor-gpu')),
                      )
                      .painter!
                  as FanRotorPainter)
              .angle;

      // Active non-zero RPM advances both rotors and counter-rotates GPU.
      await _pumpDeck(
        tester,
        width: 900,
        animationsActive: true,
        sensors: _sensors(fan1Rpm: 2100, fan2Rpm: 2100),
      );
      final cpuPainter =
          tester
                  .widget<CustomPaint>(
                    find.byKey(const ValueKey('fan-rotor-cpu')),
                  )
                  .painter!
              as FanRotorPainter;
      final gpuPainter =
          tester
                  .widget<CustomPaint>(
                    find.byKey(const ValueKey('fan-rotor-gpu')),
                  )
                  .painter!
              as FanRotorPainter;
      expect(cpuPainter.mirrored, isFalse);
      expect(gpuPainter.mirrored, isTrue);
      final initialCpu = cpuAngle();
      final initialGpu = gpuAngle();
      await tester.pump(const Duration(milliseconds: 50));
      await tester.pump(const Duration(milliseconds: 120));
      expect(cpuAngle(), greaterThan(initialCpu));
      expect(gpuAngle(), greaterThan(initialGpu));

      // Pausing via animationsActive=false freezes the rotors.
      await _pumpDeck(
        tester,
        width: 900,
        animationsActive: false,
        sensors: _sensors(fan1Rpm: 2100, fan2Rpm: 2100),
      );
      final pausedCpu = cpuAngle();
      await tester.pump(const Duration(milliseconds: 120));
      expect(cpuAngle(), pausedCpu);

      // Dropping RPM to zero coasts down smoothly and settles to a full stop.
      await _pumpDeck(
        tester,
        width: 900,
        animationsActive: true,
        sensors: _sensors(fan1Rpm: 0, fan2Rpm: null),
      );
      for (var i = 0; i < 40; i++) {
        await tester.pump(const Duration(milliseconds: 50));
      }
      final settledCpu = cpuAngle();
      final settledGpu = gpuAngle();
      await tester.pump(const Duration(milliseconds: 120));
      expect(cpuAngle(), settledCpu);
      expect(gpuAngle(), settledGpu);

      // Fresh zero or null RPM deck stays completely stationary.
      await _pumpDeck(
        tester,
        key: const ValueKey('zero-rpm-deck'),
        width: 900,
        animationsActive: true,
        sensors: _sensors(fan1Rpm: 0, fan2Rpm: null),
      );
      final stoppedCpu = cpuAngle();
      final stoppedGpu = gpuAngle();
      await tester.pump(const Duration(milliseconds: 120));
      expect(cpuAngle(), stoppedCpu);
      expect(gpuAngle(), stoppedGpu);

      // MediaQuery disableAnimations freezes motion.
      await _pumpDeck(
        tester,
        key: const ValueKey('reduced-motion-deck'),
        width: 900,
        animationsActive: true,
        disableAnimations: true,
        sensors: _sensors(fan1Rpm: 3000, fan2Rpm: 3000),
      );
      final reducedCpu = cpuAngle();
      await tester.pump(const Duration(milliseconds: 120));
      expect(cpuAngle(), reducedCpu);
    },
  );
}

Future<void> _pumpDeck(
  WidgetTester tester, {
  Key? key,
  required double width,
  bool dark = false,
  bool animationsActive = false,
  bool disableAnimations = false,
  FanVisualStyle visualStyle = FanVisualStyle.flat,
  FanChannel selectedChannel = FanChannel.cpu,
  ValueChanged<FanChannel>? onChannelSelected,
  LiveSensorSnapshot? sensors,
}) async {
  tester.view.physicalSize = Size(width, 900);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);

  const curve = FanCurve(
    name: 'custom',
    schema: FanCurveSchema.speedOnly,
    speedUnit: FanSpeedUnit.level,
    writeStatus: FanCurveWriteStatus.supported,
    points: [
      FanCurvePoint(fan1Level: 1, fan1Rpm: 1600, fan2Rpm: 1600),
      FanCurvePoint(fan1Level: 3, fan1Rpm: 2100, fan2Rpm: 2100),
    ],
  );

  await tester.pumpWidget(
    MediaQuery(
      data: MediaQueryData(disableAnimations: disableAnimations),
      child: YaruTheme(
        data: const YaruThemeData(),
        builder: (context, yaru, child) => MaterialApp(
          theme: yaru.theme,
          darkTheme: yaru.darkTheme,
          themeMode: dark ? ThemeMode.dark : ThemeMode.light,
          home: Scaffold(
            body: SingleChildScrollView(
              padding: const EdgeInsets.all(20),
              child: FanCoolingDeck(
                key: key,
                selectedChannel: selectedChannel,
                onChannelSelected: onChannelSelected,
                visualStyle: visualStyle,
                sensors: sensors ?? _sensors(),
                curve: curve,
                platformProfile: 'custom',
                accent: const Color(0xFFFF6675),
                animationsActive: animationsActive,
              ),
            ),
          ),
        ),
      ),
    ),
  );
  await tester.pump();
}

LiveSensorSnapshot _sensors({
  int? fan1Rpm = 2100,
  int? fan2Rpm = 2100,
  int? fan3Rpm,
}) => LiveSensorSnapshot(
  cpuName: 'Test CPU',
  cpuTempC: 43,
  cpuUtilPercent: 20,
  cpuClockGhz: 3.4,
  cpuPackagePowerW: 18,
  fan1Rpm: fan1Rpm,
  fan1MaxRpm: 4667,
  fan2Rpm: fan2Rpm,
  fan2MaxRpm: 4667,
  fan3Rpm: fan3Rpm,
  dgpu: const GpuReading(name: 'Test GPU', tempC: 41),
  motherboardTempC: 35,
  batteryPercent: 100,
  batteryCharging: true,
  batteryPowerDrawW: 0,
  diskTempC: 34,
);
