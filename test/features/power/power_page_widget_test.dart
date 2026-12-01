import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:legion_frontend/core/models/cpu_policy_snapshot.dart';
import 'package:legion_frontend/core/services/cpu_activity_service.dart';
import 'package:legion_frontend/features/power/bloc/cpu_activity_cubit.dart';
import 'package:legion_frontend/features/battery/models/battery_snapshot.dart';
import 'package:legion_frontend/features/battery/repository/battery_repository.dart';
import 'package:legion_frontend/features/battery/providers/battery_provider.dart';
import 'package:legion_frontend/features/power/bloc/power_bloc.dart';
import 'package:legion_frontend/features/power/bloc/power_event.dart';
import 'package:legion_frontend/core/models/power_profiles_daemon_snapshot.dart';
import 'package:legion_frontend/features/power/models/power_limit.dart';
import 'package:legion_frontend/features/power/models/power_mode.dart';
import 'package:legion_frontend/features/power/models/power_snapshot.dart';
import 'package:legion_frontend/features/power/providers/power_provider.dart';
import 'package:legion_frontend/features/power/repository/power_repository.dart';
import 'package:legion_frontend/features/power/view/power_page.dart';
import 'package:legion_frontend/features/sensors/bloc/live_sensor_bloc.dart';
import 'package:legion_frontend/features/sensors/bloc/live_sensor_event.dart';
import 'package:legion_frontend/features/sensors/models/live_sensor_snapshot.dart';
import 'package:legion_frontend/features/sensors/providers/live_sensor_provider.dart';
import 'package:legion_frontend/features/sensors/repository/live_sensor_repository.dart';
import 'package:mocktail/mocktail.dart';
import 'package:yaru/yaru.dart';

class _MockCpuActivityService extends Mock implements CpuActivityService {}

class _MockPowerRepository extends Mock implements PowerRepository {}

class _MockLiveSensorRepository extends Mock implements LiveSensorRepository {}

class _ChargingRepository implements BatteryRepository {
  bool enabled = false;
  bool supported = true;
  int writes = 0;
  @override
  Future<BatterySnapshot> loadSnapshot() async => BatterySnapshot(
    batteryConservationEnabled: false,
    batteryConservationSupported: true,
    rapidChargingEnabled: supported ? enabled : null,
    rapidChargingSupported: supported,
    batteryPercent: 50,
    batteryCharging: false,
    batteryPowerDrawW: null,
    cycleCounts: null,
    fullCapacityWh: null,
    designCapacityWh: null,
    currentCapacityWh: null,
    batteryTempC: null,
  );
  @override
  Future<void> setRapidCharging(bool value) async {
    writes++;
    enabled = value;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  testWidgets(
    'rapid charging on battery is a preference with confirmation and readback',
    (tester) async {
      final charging = _ChargingRepository();
      await _pumpPage(
        tester,
        width: 420,
        snapshot: _snapshot(onPowerSupply: false),
        charging: charging,
      );
      await tester.pumpAndSettle();
      final control = find.text('Rapid charging');
      await tester.ensureVisible(control);
      await tester.pumpAndSettle();
      await tester.tap(control);
      await tester.pumpAndSettle();
      expect(charging.writes, 0);
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      expect(charging.writes, 0);
      await tester.tap(control);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Enable'));
      await tester.pumpAndSettle();
      expect(charging.writes, 1);
      expect(charging.enabled, isTrue);
      expect(
        tester
            .widget<YaruSwitchListTile>(find.byType(YaruSwitchListTile))
            .value,
        isTrue,
      );
      expect(
        find.textContaining('charging starts only with external power'),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('unsupported rapid charging is hidden', (tester) async {
    await _pumpPage(
      tester,
      width: 900,
      charging: _ChargingRepository()..supported = false,
    );
    await tester.pumpAndSettle();
    expect(find.text('Rapid charging'), findsNothing);
  });
  setUpAll(() {
    registerFallbackValue(const PowerMode('test'));
    registerFallbackValue(PowerRepository.allPowerLimits.first);
    registerFallbackValue(<PowerLimitReading>[]);
  });

  testWidgets('Power controls and reference values fit at compact width', (
    tester,
  ) async {
    await _pumpPage(tester, width: 320);

    expect(find.text('Power'), findsNothing);
    expect(find.text('CPU activity'), findsOneWidget);
    expect(find.text('Total CPU use 75%'), findsOneWidget);
    expect(find.text('renderer'), findsOneWidget);
    expect(find.text('PID 123'), findsOneWidget);
    expect(find.text('42.5%'), findsOneWidget);
    expect(find.text('xhci_hcd · IRQ 7 · 18 events'), findsOneWidget);
    expect(find.text('Quiet'), findsOneWidget);
    expect(find.text('Balanced'), findsWidgets);
    expect(find.text('Performance'), findsOneWidget);
    expect(find.text('Custom'), findsOneWidget);
    expect(find.text('Silent and cool'), findsNothing);
    expect(find.byKey(const ValueKey('power-limits-card')), findsOneWidget);
    expect(
      find.byKey(const ValueKey('power-limit-slider-cpu_longterm')),
      findsOneWidget,
    );
    expect(
      tester
          .widget<Text>(
            find.byKey(const ValueKey('power-limit-default-cpu_longterm')),
          )
          .data,
      '54 W',
    );
    expect(find.text('Additional limits'), findsOneWidget);
    expect(find.text('Reference'), findsWidgets);
    expect(find.text('Default'), findsNothing);
    expect(
      find.textContaining('not verified factory defaults'),
      findsOneWidget,
    );
    expect(find.text('CPU overclock'), findsOneWidget);
    expect(find.text('GPU overclock'), findsNothing);
    expect(find.text('Admin privileges required'), findsNothing);
    expect(find.text('Refresh'), findsNothing);

    final additionalLimits = find.text('Additional limits');
    await tester.ensureVisible(additionalLimits);
    await tester.pumpAndSettle();
    await tester.tap(additionalLimits);
    await tester.pumpAndSettle();
    expect(find.text('CPU temperature limit'), findsOneWidget);
    expect(find.text('GPU AC power-target offset'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Power page has no overflow at wide dark layout', (tester) async {
    await _pumpPage(tester, width: 1100, dark: true);

    expect(tester.takeException(), isNull);
    expect(
      tester.getTopLeft(find.text('Quiet')).dy,
      tester.getTopLeft(find.text('Custom')).dy,
    );
    final quietControl = find.ancestor(
      of: find.text('Quiet'),
      matching: find.byType(ChoiceChip),
    );
    final performanceControl = find.ancestor(
      of: find.text('Performance'),
      matching: find.byType(ChoiceChip),
    );
    expect(
      tester.getSize(quietControl.first).width,
      lessThan(tester.getSize(performanceControl.first).width),
    );
    expect(find.text('Balances performance and power use.'), findsOneWidget);
    expect(find.byType(Slider), findsNWidgets(3));
  });

  testWidgets('unsupported tuning renders a compact truthful state', (
    tester,
  ) async {
    await _pumpPage(
      tester,
      width: 800,
      snapshot: const PowerSnapshot(
        currentMode: PowerMode('balanced'),
        availableModes: [PowerMode('balanced')],
        powerLimits: [],
        cpuOverclockEnabled: null,
        gpuOverclockEnabled: null,
      ),
    );

    expect(
      find.text(
        'The platform controller did not provide usable power-limit values.',
      ),
      findsOneWidget,
    );
    expect(find.byKey(const ValueKey('overclocking-card')), findsNothing);
    expect(find.byType(Slider), findsNothing);
  });

  testWidgets('mode chip applies the matching platform profile', (
    tester,
  ) async {
    final harness = await _pumpPage(tester, width: 800);

    await tester.tap(find.text('Performance'));
    await tester.pumpAndSettle();

    verify(
      () => harness.repository.setPowerMode(const PowerMode('performance')),
    ).called(1);
  });

  testWidgets('power sliders stage changes before applying them together', (
    tester,
  ) async {
    final harness = await _pumpPage(
      tester,
      width: 800,
      snapshot: _snapshot(currentMode: const PowerMode('custom')),
    );
    final slider = find.byKey(
      const ValueKey('power-limit-slider-cpu_longterm'),
    );

    await tester.drag(slider, const Offset(60, 0));
    await tester.pumpAndSettle();
    expect(find.text('Unsaved limit changes'), findsOneWidget);

    await tester.tap(find.text('Apply changes').first);
    await tester.pumpAndSettle();

    final captured =
        verify(() => harness.repository.setPowerLimits(captureAny()))
                .captured
                .single
            as List<PowerLimitReading>;
    expect(captured.single.value, greaterThan(55));
  });

  testWidgets('mismatched readback keeps the requested draft for retry', (
    tester,
  ) async {
    final harness = await _pumpPage(
      tester,
      width: 800,
      snapshot: _snapshot(currentMode: const PowerMode('custom')),
    );
    final spec = PowerRepository.allPowerLimits.first;
    when(() => harness.repository.setPowerLimits(any())).thenThrow(
      PowerLimitReadbackException(limit: spec, requested: 60, actual: 55),
    );

    await tester.drag(
      find.byKey(const ValueKey('power-limit-slider-cpu_longterm')),
      const Offset(60, 0),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Apply changes').first);
    await tester.pumpAndSettle();

    expect(find.text('Unsaved limit changes'), findsOneWidget);
    expect(find.textContaining('did not accept'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('missing readback keeps the requested draft for retry', (
    tester,
  ) async {
    final harness = await _pumpPage(
      tester,
      width: 800,
      snapshot: _snapshot(currentMode: const PowerMode('custom')),
    );
    final spec = PowerRepository.allPowerLimits.first;
    when(() => harness.repository.loadSnapshot()).thenAnswer(
      (_) async => _snapshot(
        currentMode: const PowerMode('custom'),
        omitPowerLimitIds: {'cpu_longterm'},
      ),
    );
    when(() => harness.repository.setPowerLimits(any()))
        .thenThrow(PowerLimitReadbackException(limit: spec, requested: 60));

    await tester.drag(
      find.byKey(const ValueKey('power-limit-slider-cpu_longterm')),
      const Offset(60, 0),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Apply changes').first);
    await tester.pumpAndSettle();

    expect(find.text('Unsaved limit changes'), findsOneWidget);
    expect(find.textContaining('actual value is unavailable'), findsOneWidget);
    expect(find.textContaining('temporarily unavailable'), findsOneWidget);
    expect(find.text('Discard pending changes'), findsOneWidget);
    final apply = find.widgetWithText(FilledButton, 'Apply changes');
    expect(tester.widget<FilledButton>(apply).onPressed, isNull);
    verify(() => harness.repository.setPowerLimits(any())).called(1);
  });

  testWidgets('power limits explain Custom and AC prerequisites', (
    tester,
  ) async {
    await _pumpPage(tester, width: 800);

    expect(
      find.text('Switch to Custom mode to edit controller power limits.'),
      findsOneWidget,
    );
    expect(tester.widget<Slider>(find.byType(Slider).first).onChanged, isNull);
  });

  testWidgets('controller-only limits show current and reference values', (
    tester,
  ) async {
    await _pumpPage(tester, width: 800);

    await tester.tap(find.text('Additional limits'));
    await tester.pumpAndSettle();

    expect(find.text('CPU temperature limit'), findsOneWidget);
    expect(find.text('100 °C'), findsWidgets);
    expect(find.text('GPU AC power-target offset'), findsOneWidget);
    expect(find.text('45 W'), findsWidgets);
    expect(find.text('Adjustable'), findsNothing);
    expect(find.text('Controller readings'), findsNothing);
    expect(find.text('Read only'), findsNothing);
    expect(
      tester
          .widget<Text>(
            find.byKey(const ValueKey('power-limit-default-cpu_temperature')),
          )
          .data,
      '100 °C',
    );
    expect(
      tester
          .widget<Text>(
            find.byKey(
              const ValueKey('power-limit-default-gpu_power_target_offset'),
            ),
          )
          .data,
      '45 W',
    );
    expect(find.text('Change'), findsNWidgets(3));
    expect(find.text('No staged changes'), findsNothing);
    expect(
      tester
          .widget<OutlinedButton>(
            find.byKey(const ValueKey('power-limit-change-cpu_temperature')),
          )
          .onPressed,
      isNull,
    );
    expect(
      tester
          .widget<OutlinedButton>(
            find.byKey(
              const ValueKey('power-limit-change-gpu_power_target_offset'),
            ),
          )
          .onPressed,
      isNull,
    );
  });

  testWidgets('compact additional limit changes stage without clutter', (
    tester,
  ) async {
    await _pumpPage(
      tester,
      width: 320,
      snapshot: _snapshot(currentMode: const PowerMode('custom')),
    );

    final additionalLimits = find.text('Additional limits');
    await tester.ensureVisible(additionalLimits);
    await tester.pumpAndSettle();
    await tester.tap(additionalLimits);
    await tester.pumpAndSettle();

    final change = find.byKey(
      const ValueKey('power-limit-change-gpu_temperature'),
    );
    await tester.ensureVisible(change);
    await tester.pumpAndSettle();
    await tester.tap(change);
    await tester.pumpAndSettle();
    expect(
      find.descendant(
        of: find.byType(AlertDialog),
        matching: find.text('GPU Temperature Limit'),
      ),
      findsOneWidget,
    );

    await tester.enterText(find.byType(TextField), '90');
    await tester.tap(find.text('Continue'));
    await tester.pumpAndSettle();

    expect(find.text('Unsaved limit changes'), findsOneWidget);
    expect(find.text('No staged changes'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('additional limit action does not crowd values', (tester) async {
    await _pumpPage(
      tester,
      width: 570,
      snapshot: _snapshot(currentMode: const PowerMode('custom')),
    );

    final additionalLimits = find.text('Additional limits');
    await tester.ensureVisible(additionalLimits);
    await tester.pumpAndSettle();
    await tester.tap(additionalLimits);
    await tester.pumpAndSettle();

    final baseline = find.byKey(
      const ValueKey('power-limit-default-gpu_temperature'),
    );
    final change = find.byKey(
      const ValueKey('power-limit-change-gpu_temperature'),
    );
    await tester.ensureVisible(change);
    await tester.pumpAndSettle();

    final baselineRect = tester.getRect(baseline);
    final changeRect = tester.getRect(change);
    expect(changeRect.width, 92);
    expect(baselineRect.right, lessThanOrEqualTo(changeRect.left - 12));
    expect(tester.takeException(), isNull);
  });

  testWidgets('unknown hardware shows reference values as unavailable', (
    tester,
  ) async {
    final limit = PowerLimitReading(
      spec: PowerRepository.allPowerLimits.first,
      value: 55,
    );
    await _pumpPage(
      tester,
      width: 800,
      snapshot: PowerSnapshot(
        currentMode: const PowerMode('balanced'),
        availableModes: const [PowerMode('balanced')],
        powerLimits: [limit],
        cpuOverclockEnabled: null,
        gpuOverclockEnabled: null,
      ),
    );

    expect(
      tester
          .widget<Text>(
            find.byKey(const ValueKey('power-limit-default-cpu_longterm')),
          )
          .data,
      'Unavailable',
    );
  });

  testWidgets('custom power limits remain disabled on battery', (tester) async {
    await _pumpPage(
      tester,
      width: 800,
      snapshot: _snapshot(
        currentMode: const PowerMode('custom'),
        onPowerSupply: false,
      ),
    );

    expect(
      find.text('Connect AC power to edit custom power limits.'),
      findsOneWidget,
    );
    expect(tester.widget<Slider>(find.byType(Slider).first).onChanged, isNull);
  });

  testWidgets('shows effective CPU policy without redundant status copy', (
    tester,
  ) async {
    await _pumpPage(
      tester,
      width: 800,
      snapshot: _snapshot(
        daemonSnapshot: _daemonSnapshot,
        cpuPolicy: _cpuPolicy,
      ),
    );

    expect(find.text('CPU policy details'), findsOneWidget);
    expect(find.text('System power management active'), findsNothing);
    expect(find.text('On AC power'), findsNothing);

    expect(find.text('PPD 0.30'), findsOneWidget);
    expect(find.text('amd-pstate-epp (active)'), findsOneWidget);
    expect(find.text('platform_profile'), findsOneWidget);
    expect(find.text('powersave'), findsOneWidget);
    expect(find.text('balance_performance'), findsOneWidget);
    expect(find.text('420-3800 MHz'), findsOneWidget);
    expect(find.text('3.10 GHz'), findsOneWidget);
    expect(find.text('24.5 W'), findsOneWidget);
  });

  testWidgets('live CPU facts show a truthful unavailable state', (
    tester,
  ) async {
    await _pumpPage(
      tester,
      width: 800,
      sensorSnapshot: LiveSensorSnapshot.initial(),
    );

    expect(find.text('Average clock'), findsOneWidget);
    expect(find.text('CPU package power'), findsOneWidget);
    expect(find.text('Unavailable'), findsNWidgets(2));
  });

  testWidgets('CPU overclock confirmation uses focused Yaru warning copy', (
    tester,
  ) async {
    final harness = await _pumpPage(tester, width: 800);

    expect(
      find.text(
        'Overclocking can increase temperature, power use, and instability.',
      ),
      findsNothing,
    );
    await tester.tap(
      find.descendant(
        of: find.byKey(const ValueKey('cpu-overclock')),
        matching: find.byType(YaruSwitch),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Enable CPU overclock'), findsOneWidget);
    expect(find.byType(YaruDialogTitleBar), findsOneWidget);
    expect(
      tester.getSize(find.byType(YaruDialogTitleBar)).width,
      lessThanOrEqualTo(460),
    );
    expect(
      find.text(
        'CPU overclocking can increase heat, power use, and instability. '
        'This change requires privileged access.',
      ),
      findsOneWidget,
    );
    expect(
      find.text(
        'GPU overclocking can increase heat, power use, and instability. '
        'This change requires privileged access.',
      ),
      findsNothing,
    );

    await tester.tap(find.text('Enable'));
    await tester.pumpAndSettle();
    verify(() => harness.repository.setCpuOverclock(true)).called(1);
  });

  testWidgets('GPU overclock confirmation uses GPU warning copy', (
    tester,
  ) async {
    final harness = await _pumpPage(
      tester,
      width: 800,
      snapshot: _snapshot(gpuOverclockSupported: true),
    );

    await tester.tap(
      find.descendant(
        of: find.byKey(const ValueKey('gpu-overclock')),
        matching: find.byType(YaruSwitch),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Enable GPU overclock'), findsOneWidget);
    expect(
      find.text(
        'GPU overclocking can increase heat, power use, and instability. '
        'This change requires privileged access.',
      ),
      findsOneWidget,
    );
    expect(
      find.text(
        'CPU overclocking can increase heat, power use, and instability. '
        'This change requires privileged access.',
      ),
      findsNothing,
    );

    await tester.tap(find.text('Enable'));
    await tester.pumpAndSettle();
    verify(() => harness.repository.setGpuOverclock(true)).called(1);
  });
}

Future<_PowerHarness> _pumpPage(
  WidgetTester tester, {
  required double width,
  bool dark = false,
  PowerSnapshot? snapshot,
  LiveSensorSnapshot? sensorSnapshot,
  _ChargingRepository? charging,
}) async {
  tester.view.physicalSize = Size(width, 1200);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);

  final cpu = _MockCpuActivityService();
  when(cpu.sample).thenAnswer(
    (_) async => const CpuActivity(
      busyPercent: 75,
      processes: [(pid: 123, name: 'renderer', percent: 42.5)],
      busiestInterrupt: (irq: 7, handlers: 'xhci_hcd', count: 18),
    ),
  );
  final repository = _MockPowerRepository();
  final resolvedSnapshot = snapshot ?? _snapshot();
  when(() => repository.loadSnapshot())
      .thenAnswer((_) async => resolvedSnapshot);
  when(() => repository.setPowerMode(any())).thenAnswer((_) async {});
  when(() => repository.setPowerLimit(any(), any())).thenAnswer((_) async {});
  when(() => repository.setPowerLimits(any())).thenAnswer((_) async {});
  when(() => repository.setCpuOverclock(any())).thenAnswer((_) async {});
  when(() => repository.setGpuOverclock(any())).thenAnswer((_) async {});
  final sensorRepository = _MockLiveSensorRepository();
  final resolvedSensorSnapshot = sensorSnapshot ?? _liveSensorSnapshot;
  when(() => sensorRepository.loadSnapshot(onReading: any(named: 'onReading')))
      .thenAnswer((_) async => resolvedSensorSnapshot);

  final bloc = PowerBloc(
    repository: repository,
    pollInterval: const Duration(days: 1),
  );
  final loaded = bloc.stream.firstWhere((state) => !state.isLoading);
  bloc.add(const PowerStarted());
  await loaded;

  final sensorBloc = LiveSensorBloc(
    repository: sensorRepository,
    pollInterval: const Duration(days: 1),
  );
  final sensorsLoaded = sensorBloc.stream.firstWhere(
    (state) => !state.isLoading,
  );
  sensorBloc.add(const LiveSensorStarted());
  await sensorsLoaded;

  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        batteryRepositoryProvider.overrideWithValue(
          charging ?? _ChargingRepository(),
        ),
        powerBlocProvider.overrideWith((ref) => bloc),
        cpuActivityProvider.overrideWith(
          (ref) => CpuActivityCubit(cpu)..refresh(),
        ),
        liveSensorBlocProvider.overrideWith((ref) => sensorBloc),
      ],
      child: YaruTheme(
        data: const YaruThemeData(),
        builder: (context, yaru, child) => MaterialApp(
          theme: yaru.theme,
          darkTheme: yaru.darkTheme,
          themeMode: dark ? ThemeMode.dark : ThemeMode.light,
          home: const Scaffold(body: PowerPage()),
        ),
      ),
    ),
  );
  await tester.pump();

  return _PowerHarness(repository: repository);
}

PowerSnapshot _snapshot({
  PowerMode currentMode = const PowerMode('balanced'),
  bool? onPowerSupply = true,
  bool gpuOverclockSupported = false,
  PowerProfilesDaemonSnapshot? daemonSnapshot,
  CpuPolicySnapshot? cpuPolicy,
  Set<String> omitPowerLimitIds = const {},
}) {
  PowerLimitReading reading(String id, int value, int reference) =>
      PowerLimitReading(
        spec: PowerRepository.allPowerLimits.firstWhere(
          (spec) => spec.id == id,
        ),
        value: value,
        reference: reference,
      );

  return PowerSnapshot(
    currentMode: currentMode,
    availableModes: const [
      PowerMode('quiet'),
      PowerMode('balanced'),
      PowerMode('performance'),
      PowerMode('balanced-performance'),
    ],
    powerLimits: [
      reading('cpu_longterm', 55, 54),
      reading('cpu_shortterm', 75, 54),
      reading('gpu_ctgp', 140, 60),
      reading('cpu_temperature', 100, 100),
      reading('gpu_temperature', 87, 87),
      reading('gpu_power_target_offset', 45, 45),
    ].where((reading) => !omitPowerLimitIds.contains(reading.spec.id)).toList(),
    cpuOverclockEnabled: false,
    gpuOverclockEnabled: gpuOverclockSupported ? false : null,
    onPowerSupply: onPowerSupply,
    daemonSnapshot: daemonSnapshot,
    cpuPolicy: cpuPolicy,
  );
}

const _daemonSnapshot = PowerProfilesDaemonSnapshot(
  activeProfile: 'balanced',
  profiles: [
    PowerProfileDescriptor(
      profile: 'balanced',
      cpuDriver: 'amd_pstate',
      platformDriver: 'platform_profile',
    ),
  ],
  batteryAware: true,
  version: '0.30',
  performanceDegraded: '',
);

const _cpuPolicy = CpuPolicySnapshot(
  driver: 'amd-pstate-epp',
  pstateStatus: 'active',
  governor: 'powersave',
  energyPerformancePreference: 'balance_performance',
  boostEnabled: true,
  minimumFrequencyKhz: 420000,
  maximumFrequencyKhz: 3800000,
);

const _liveSensorSnapshot = LiveSensorSnapshot(
  cpuName: 'Test CPU',
  cpuTempC: 62,
  cpuUtilPercent: 18,
  cpuClockGhz: 3.1,
  cpuPackagePowerW: 24.5,
  fan1Rpm: null,
  fan2Rpm: null,
  motherboardTempC: null,
  batteryPercent: null,
  batteryCharging: null,
  batteryPowerDrawW: null,
  diskTempC: null,
);

class _PowerHarness {
  const _PowerHarness({required this.repository});

  final _MockPowerRepository repository;
}
