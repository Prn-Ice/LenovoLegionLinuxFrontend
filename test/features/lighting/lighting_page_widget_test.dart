import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:legion_frontend/core/providers/system_services_provider.dart';
import 'package:legion_frontend/core/services/legion_sysfs_service.dart';
import 'package:legion_frontend/features/lighting/bloc/lighting_bloc.dart';
import 'package:legion_frontend/features/lighting/bloc/lighting_event.dart';
import 'package:legion_frontend/features/lighting/bloc/lighting_state.dart';
import 'package:legion_frontend/features/lighting/models/lighting_snapshot.dart';
import 'package:legion_frontend/features/lighting/bloc/rgb_lighting_bloc.dart';
import 'package:legion_frontend/features/lighting/bloc/rgb_lighting_event.dart';
import 'package:legion_frontend/features/lighting/models/rgb_lighting_device.dart';
import 'package:legion_frontend/features/lighting/providers/lighting_provider.dart';
import 'package:legion_frontend/features/lighting/repository/lighting_repository.dart';
import 'package:legion_frontend/features/lighting/repository/rgb_lighting_repository.dart';
import 'package:legion_frontend/features/lighting/services/openrgb_cli_service.dart';
import 'package:legion_frontend/features/lighting/services/spectrum_effect_engine.dart';
import 'package:legion_frontend/features/lighting/view/lighting_page.dart';
import 'package:mocktail/mocktail.dart';
import 'package:yaru/yaru.dart';

import '../../support/fake_desktop_idle_monitor.dart';
import '../../support/keyboard_automation_fakes.dart';

class MockLightingPageRepository extends Mock implements LightingRepository {}

class _MockSysfsService extends Mock implements LegionSysfsService {}

class _NoOpenRgbService extends OpenRgbCliService {
  @override
  Future<RgbLightingDevice?> loadKeyboard() async => null;
}

class _SingleOpenRgbService extends OpenRgbCliService {
  @override
  Future<RgbLightingDevice?> loadKeyboard() async => const RgbLightingDevice(
    index: 0,
    name: 'Legion KB',
    type: 'Keyboard',
    modes: ['Direct', 'Static'],
    leds: ['Key: Escape', 'Key: F1'],
  );

  @override
  Future<void> setBrightness(RgbLightingDevice device, int percent) async {}
}

void main() {
  for (final backlightEnabled in [true, false]) {
    testWidgets(
      'Lighting shows readable keyboard backlight ${backlightEnabled ? 'on' : 'off'} read-only',
      (tester) async {
        final repository = MockLightingPageRepository();
        final bloc = LightingBloc(repository: repository);
        addTearDown(bloc.close);
        final state = LightingState.initial().copyWith(
          whiteKeyboardBacklightEnabled: backlightEnabled,
          whiteKeyboardBacklightSupported: true,
          whiteKeyboardBacklightWriteSupported: false,
        );

        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: BacklightSection(state: state, bloc: bloc),
            ),
          ),
        );

        expect(find.text('Keyboard backlight'), findsOneWidget);
        expect(
          find.text('${backlightEnabled ? 'On' : 'Off'} (read-only)'),
          findsOneWidget,
        );
        expect(find.byType(YaruSwitch), findsOneWidget);
        expect(
          tester.widget<YaruSwitch>(find.byType(YaruSwitch)).onChanged,
          isNull,
        );
        verifyNever(() => repository.setWhiteKeyboardBacklight(any()));
      },
    );
  }

  testWidgets('Lighting hides an absent keyboard backlight', (tester) async {
    final repository = MockLightingPageRepository();
    final bloc = LightingBloc(repository: repository);
    addTearDown(bloc.close);

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: BacklightSection(state: LightingState.initial(), bloc: bloc),
        ),
      ),
    );

    expect(find.text('Keyboard backlight'), findsNothing);
    expect(find.text('Backlight'), findsNothing);
  });

  testWidgets(
    'Lighting toggles writable Y-logo light without confirmation dialog',
    (tester) async {
      final repository = MockLightingPageRepository();
      when(repository.loadSnapshot).thenAnswer(
        (_) async => const LightingSnapshot(
          whiteKeyboardBacklightEnabled: null,
          whiteKeyboardBacklightSupported: false,
          yLogoLightEnabled: false,
          yLogoLightSupported: true,
          ioPortLightEnabled: null,
          ioPortLightSupported: false,
        ),
      );
      when(() => repository.setYLogoLight(true)).thenAnswer((_) async {});
      final bloc = LightingBloc(
        repository: repository,
        pollInterval: const Duration(days: 1),
      );
      addTearDown(bloc.close);
      final loaded = bloc.stream.firstWhere((s) => s.yLogoLightSupported);
      bloc.add(const LightingStarted());
      final state = await loaded;

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: BacklightSection(state: state, bloc: bloc),
          ),
        ),
      );

      await tester.tap(find.byType(YaruSwitch));
      await tester.pumpAndSettle();

      expect(find.text('Toggle Y-logo light'), findsNothing);
      verify(() => repository.setYLogoLight(true)).called(1);
    },
  );

  testWidgets(
    'LightingPage shows error dialog when IO-port light stays off after write',
    (tester) async {
      final repository = MockLightingPageRepository();
      when(repository.loadSnapshot).thenAnswer(
        (_) async => const LightingSnapshot(
          whiteKeyboardBacklightEnabled: null,
          whiteKeyboardBacklightSupported: false,
          yLogoLightEnabled: null,
          yLogoLightSupported: false,
          ioPortLightEnabled: false,
          ioPortLightSupported: true,
        ),
      );
      when(() => repository.setIoPortLight(true)).thenAnswer((_) async {});
      final sysfs = _MockSysfsService();
      when(sysfs.readDeviceProductName).thenAnswer((_) async => null);
      final bloc = LightingBloc(
        repository: repository,
        pollInterval: const Duration(days: 1),
      );
      final loaded = bloc.stream.firstWhere((s) => s.ioPortLightSupported);
      bloc.add(const LightingStarted());
      await loaded;

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            lightingBlocProvider.overrideWith((ref) => bloc),
            legionSysfsServiceProvider.overrideWithValue(sysfs),
            openRgbServiceProvider.overrideWithValue(_NoOpenRgbService()),
            spectrumRgbRepositoryProvider.overrideWithValue(NoNativeKeyboard()),
            desktopIdleMonitorProvider.overrideWithValue(
              FakeDesktopIdleMonitor(supported: false),
            ),
            rgbLightingStoreProvider.overrideWithValue(
              MemoryLightingProfiles(),
            ),
          ],
          child: YaruTheme(
            data: const YaruThemeData(),
            builder: (context, yaru, child) => MaterialApp(
              theme: yaru.theme,
              darkTheme: yaru.darkTheme,
              home: const Scaffold(body: LightingPage()),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      final toggle = find.descendant(
        of: find.widgetWithText(Row, 'IO-port light'),
        matching: find.byType(YaruSwitch),
      );
      await tester.ensureVisible(toggle);
      await tester.tap(toggle);
      await tester.pumpAndSettle();

      verify(() => repository.setIoPortLight(true)).called(1);
      expect(
        find.textContaining(
          'Could not confirm enabling IO-port light. '
          'The firmware still reports it as off.',
        ),
        findsOneWidget,
      );
      await tester.tap(find.text('Close'));
      await tester.pumpAndSettle();
      expect(find.byType(AlertDialog), findsNothing);
      expect(tester.widget<YaruSwitch>(toggle).value, isFalse);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'LightingPage toggles time-of-day brightness schedule and shows manual override status',
    (tester) async {
      tester.view.physicalSize = const Size(1200, 1600);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final repository = MockLightingPageRepository();
      when(repository.loadSnapshot).thenAnswer(
        (_) async => const LightingSnapshot(
          whiteKeyboardBacklightEnabled: null,
          whiteKeyboardBacklightSupported: false,
          yLogoLightEnabled: null,
          yLogoLightSupported: false,
          ioPortLightEnabled: null,
          ioPortLightSupported: false,
        ),
      );
      final sysfs = _MockSysfsService();
      when(sysfs.readDeviceProductName).thenAnswer((_) async => null);
      final lightingBloc = LightingBloc(
        repository: repository,
        pollInterval: const Duration(days: 1),
      )..add(const LightingStarted());
      final rgbRepository = RgbLightingRepository(
        openRgb: _SingleOpenRgbService(),
        spectrum: NoNativeKeyboard(),
      );
      final rgbBloc = RgbLightingBloc(
        repository: rgbRepository,
        now: () => DateTime(2026, 12, 11, 14, 0),
      )..add(const RgbLightingStarted());
      await rgbBloc.stream.firstWhere((s) => s.available && !s.isLoading);

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            lightingBlocProvider.overrideWith((ref) => lightingBloc),
            rgbLightingBlocProvider.overrideWith((ref) => rgbBloc),
            legionSysfsServiceProvider.overrideWithValue(sysfs),
            spectrumEffectEngineProvider.overrideWithValue(
              SpectrumEffectEngine(NoNativeKeyboard()),
            ),
            desktopIdleMonitorProvider.overrideWithValue(
              FakeDesktopIdleMonitor(supported: false),
            ),
            rgbLightingStoreProvider.overrideWithValue(
              MemoryLightingProfiles(),
            ),
          ],
          child: YaruTheme(
            data: const YaruThemeData(),
            builder: (context, yaru, child) => MaterialApp(
              theme: yaru.theme,
              darkTheme: yaru.darkTheme,
              home: const Scaffold(body: LightingPage()),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      final scheduleSwitch = find.byKey(
        const ValueKey('brightness-schedule-switch'),
      );
      await tester.ensureVisible(scheduleSwitch);
      await tester.pumpAndSettle();
      expect(tester.widget<YaruSwitch>(scheduleSwitch).value, isFalse);
      expect(
        find.text(
          '100% daytime (07:00), 50% evening (19:00), 10% night (22:00).',
        ),
        findsOneWidget,
      );

      await tester.tap(scheduleSwitch);
      await tester.pumpAndSettle();

      expect(tester.widget<YaruSwitch>(scheduleSwitch).value, isTrue);
      expect(find.text('Daytime (100%) · 50% at 19:00.'), findsOneWidget);

      rgbBloc.add(const RgbBrightnessChanged(40));
      await tester.pumpAndSettle();

      expect(find.text('Manual brightness until 19:00 (50%).'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );
}
