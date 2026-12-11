import 'dart:async';
import 'dart:io';
import 'dart:ui' show Color;

import 'package:bloc_test/bloc_test.dart';
import 'package:hive_ce/hive.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:legion_frontend/core/models/app_failure.dart';
import 'package:legion_frontend/features/lighting/bloc/rgb_lighting_bloc.dart';
import 'package:legion_frontend/features/lighting/bloc/rgb_lighting_event.dart';
import 'package:legion_frontend/features/lighting/bloc/rgb_lighting_state.dart';
import 'package:legion_frontend/features/lighting/models/rgb_lighting_device.dart';
import 'package:legion_frontend/features/lighting/models/rgb_lighting_snapshot.dart';
import 'package:legion_frontend/features/lighting/models/spectrum_keyboard_profile.dart';
import 'package:legion_frontend/features/lighting/repository/rgb_lighting_repository.dart';
import 'package:legion_frontend/features/lighting/repository/rgb_lighting_store.dart';
import 'package:legion_frontend/features/lighting/repository/spectrum_rgb_repository.dart';
import 'package:legion_frontend/features/lighting/services/spectrum_effects.dart';
import 'package:legion_frontend/features/lighting/services/spectrum_hid_service.dart';
import 'package:legion_frontend/features/lighting/services/spectrum_protocol.dart';
import 'package:legion_frontend/features/lighting/services/spectrum_effect_engine.dart';
import 'package:legion_frontend/features/lighting/services/openrgb_cli_service.dart';

import 'package:legion_frontend/features/lighting/repository/keyboard_brightness_schedule_store.dart';
import 'package:legion_frontend/features/lighting/repository/keyboard_idle_store.dart';

import '../../support/fake_desktop_idle_monitor.dart';

enum _OpenRgbEdit { direct, static, effect, brightness, profile }

const _kbd = RgbLightingDevice(
  index: 0,
  name: 'Legion KB',
  type: 'Keyboard',
  modes: ['Static', 'Direct'],
  leds: ['a', 'b', 'c'],
);

class _FakeOpenRgb extends OpenRgbCliService {
  _FakeOpenRgb({this.device = _kbd, this.loadError}) : super();

  final RgbLightingDevice? device;
  final Object? loadError;

  String? lastMode;
  Color? lastModeColor;
  List<Color>? lastDirect;
  bool rejectNextFrame = false;
  int? lastBrightness;

  @override
  Future<RgbLightingDevice?> loadKeyboard() async {
    if (loadError case final error?) throw error;
    return device;
  }

  @override
  Future<void> applyMode(
    RgbLightingDevice device,
    String mode, {
    Color? color,
    int? brightness,
  }) async {
    lastMode = mode;
    lastModeColor = color;
    lastBrightness = brightness;
  }

  @override
  Future<void> applyDirect(
    RgbLightingDevice device,
    List<Color> colors, {
    int? brightness,
  }) async {
    if (rejectNextFrame) {
      rejectNextFrame = false;
      throw StateError('Keyboard rejected the frame.');
    }
    lastDirect = colors;
    lastBrightness = brightness;
  }

  @override
  Future<void> setBrightness(RgbLightingDevice device, int percent) async {
    lastBrightness = percent;
  }
}

class _FakeStore extends RgbLightingStore {
  _FakeStore([this.saved]) : super(null);

  RgbLightingSnapshot? saved;
  final Map<String, RgbLightingSnapshot> profiles = {};

  @override
  RgbLightingSnapshot? load() => saved;

  @override
  Future<void> save(RgbLightingSnapshot snapshot) async => saved = snapshot;

  @override
  List<String> profileNames() => profiles.keys.toList();

  @override
  RgbLightingSnapshot? loadProfile(String name) => profiles[name];

  @override
  Future<void> saveProfile(String name, RgbLightingSnapshot s) async =>
      profiles[name] = s;

  @override
  Future<void> deleteProfile(String name) async => profiles.remove(name);
}

class _RecordingHid extends SpectrumHidService {
  _RecordingHid({super.productId});

  List<SpectrumLed>? lastFrame;
  List<SpectrumEffectGroup>? lastGroups;
  int paints = 0;
  int profileWrites = 0;
  int directWrites = 0;
  int level = 4;
  @override
  int? readBrightnessLevel() => level;

  @override
  String? findHidrawPath() => '/dev/hidraw0';

  @override
  bool sendProfileGroups(List<SpectrumEffectGroup> groups) {
    lastGroups = groups;
    profileWrites++;
    paints++;
    return true;
  }

  @override
  bool sendDirectFrame(List<SpectrumLed> leds) {
    lastFrame = leds;
    directWrites++;
    paints++;
    return true;
  }

  @override
  bool setBrightness(int brightness) {
    level = brightness;
    return true;
  }
}

class _FailingHid extends SpectrumHidService {
  @override
  String? findHidrawPath() => throw StateError('hidraw probe failed');
}

class _ControlledOpenRgb extends _FakeOpenRgb {
  final firstWrite = Completer<void>();
  final started = Completer<void>();
  final writes = <List<Color>>[];
  bool fail = false;
  @override
  Future<void> applyDirect(
    RgbLightingDevice device,
    List<Color> colors, {
    int? brightness,
  }) async {
    writes.add(colors);
    if (writes.length == 1) {
      started.complete();
      await firstWrite.future;
    }
    if (fail) throw StateError('write failed');
    await super.applyDirect(device, colors, brightness: brightness);
  }
}

class _PendingKeyboard extends _FakeOpenRgb {
  final loaded = Completer<RgbLightingDevice?>();
  @override
  Future<RgbLightingDevice?> loadKeyboard() => loaded.future;
}

class _NativeKeyboard extends SpectrumRgbRepository {
  int writes = 0;
  int staticWrites = 0;
  int directWrites = 0;
  int firmwareEffectWrites = 0;
  SpectrumHardwareEffect? lastFirmwareEffect;
  Color? lastFirmwareColor;
  List<Color>? lastStaticColors;
  int? initialBrightnessPercent;
  bool fail = false;

  @override
  bool get isAvailable => true;

  @override
  SpectrumKeyboardProfile get keyboardProfile => kSpectrumC987Profile;

  @override
  bool paintStatic(List<String> ledNames, List<Color> colors) {
    writes++;
    staticWrites++;
    lastStaticColors = List.of(colors);
    return !fail;
  }

  @override
  bool paintDirect(List<String> ledNames, List<Color> colors) {
    writes++;
    directWrites++;
    return !fail;
  }

  @override
  bool applyFirmwareEffect(
    SpectrumHardwareEffect effect, {
    required List<String> ledNames,
    Color? color,
  }) {
    writes++;
    firmwareEffectWrites++;
    lastFirmwareEffect = effect;
    lastFirmwareColor = color;
    return !fail;
  }

  @override
  int? readBrightnessPercent() => initialBrightnessPercent;

  @override
  bool setBrightness(int percent) => !fail;
}

/// act() that loads the device, then runs [more].
Future<void> _startThen(RgbLightingBloc bloc, void Function() more) async {
  bloc.add(const RgbLightingStarted());
  await Future<void>.delayed(Duration.zero);
  more();
}

RgbLightingBloc _buildBloc({
  required OpenRgbCliService openRgb,
  SpectrumRgbRepository? nativeRepository,
  RgbLightingStore? store,
  SpectrumEffectEngine? effectEngine,
  FakeDesktopIdleMonitor? idleMonitor,
  KeyboardBrightnessScheduleStore? brightnessScheduleStore,
  DateTime Function()? now,
  Duration brightnessScheduleInterval = const Duration(minutes: 1),
}) => RgbLightingBloc(
  repository: RgbLightingRepository(
    openRgb: openRgb,
    spectrum: nativeRepository,
  ),
  store: store,
  effectEngine: effectEngine,
  idleMonitor: idleMonitor,
  brightnessScheduleStore: brightnessScheduleStore,
  now: now,
  brightnessScheduleInterval: brightnessScheduleInterval,
);

void main() {
  group('chassis lighting zones', () {
    test('the 82Y4 native keyboard keeps its saved color indices and hides the accent strip', () async {
      final found = await RgbLightingRepository(
        openRgb: _FakeOpenRgb(device: null),
        spectrum: _NativeKeyboard(),
        readProductName: () async => '82Y4',
      ).discover();
      expect(found.layout.neonLeds, isEmpty);
      expect(found.device!.leds, kSpectrumC987Profile.ledValues.keys.toList());
    });

    test('the Slim 7 model correction applies only to its built-in OpenRGB keyboard', () async {
      for (final name in ['Lenovo Legion 7S Gen 8', 'External keyboard']) {
        final device = RgbLightingDevice(
          index: 0,
          name: name,
          leds: const ['Key: Escape', 'Neon group 2'],
        );
        final found = await RgbLightingRepository(
          openRgb: _FakeOpenRgb(device: device),
          readProductName: () async => '82Y4',
        ).discover();
        expect(
          found.layout.neonLeds,
          name == 'External keyboard' ? ['Neon group 2'] : isEmpty,
        );
        expect(found.device, same(device));
      }
    });
  });

  group('lighting preferences across restarts', () {
    late Directory directory;
    late RgbLightingStore store;
    late _FakeOpenRgb openRgb;

    setUp(() async {
      directory = await Directory.systemTemp.createTemp('rgb-lighting-test-');
      final box = await Hive.openBox<dynamic>(
        'rgb_lighting',
        path: directory.path,
      );
      store = RgbLightingStore(box);
      openRgb = _FakeOpenRgb();
    });
    tearDown(() async {
      await Hive.close();
      await directory.delete(recursive: true);
    });

    test(
      'choosing a brush restores the brush and leaves firmware colors alone',
      () async {
        const brush = Color(0xffc81234);
        final first = _buildBloc(openRgb: openRgb, store: store);
        first.add(const RgbLightingStarted());
        first.add(const RgbColorSelected(brush));
        await first.prepareToQuit();
        await first.close();
        expect(store.hasSavedLighting, isFalse);
        expect(store.load(), isNull);

        final restarted = _buildBloc(openRgb: openRgb, store: store);
        restarted.add(const RgbLightingStarted());
        await restarted.prepareToQuit();
        expect(restarted.state.selectedColor, brush);
        expect(openRgb.lastDirect, isNull);
        expect(openRgb.lastMode, isNull);
        await restarted.close();
      },
    );

    test(
      'picking a new brush preserves the firmware tint on wake and restart',
      () async {
        const red = Color(0xffff0000);
        const blue = Color(0xff0000ff);
        openRgb = _FakeOpenRgb(
          device: const RgbLightingDevice(
            index: 0,
            name: 'Keyboard',
            type: 'Keyboard',
            modes: ['Direct', 'Wave'],
            leds: ['a', 'b', 'c'],
          ),
        );
        final idle = FakeDesktopIdleMonitor();
        final first = _buildBloc(
          openRgb: openRgb,
          store: store,
          idleMonitor: idle,
        );
        first.add(const RgbLightingStarted());
        first.add(const RgbColorSelected(red));
        first.add(const RgbModeSelected('Wave'));
        first.add(const RgbColorSelected(blue));
        first.add(
          const RgbIdleSettingChanged(true, KeyboardIdleTimeout.oneMinute),
        );
        await idle.started.future;
        idle.notify!(true);
        await first.stream.firstWhere((s) => s.idleOff);
        idle.notify!(false);
        await first.prepareToQuit();
        expect(openRgb.lastModeColor, red);
        await first.close();
        final restarted = _buildBloc(openRgb: openRgb, store: store);
        restarted.add(const RgbLightingStarted());
        await restarted.prepareToQuit();
        expect(openRgb.lastModeColor, red);
        expect(restarted.state.selectedColor, blue);
        await restarted.close();
      },
    );

    test(
      'brightness alone restores only brightness, even after a rejected edit',
      () async {
        final native = _NativeKeyboard();
        final first = _buildBloc(
          openRgb: openRgb,
          nativeRepository: native,
          store: store,
        );
        first.add(const RgbLightingStarted());
        first.add(const RgbBrightnessChanged(35));
        await first.stream.firstWhere((s) => s.brightness == 35);
        native.fail = true;
        first.add(const RgbBrightnessChanged(75));
        await first.prepareToQuit();
        expect(first.state.brightness, 35);
        expect(first.state.errorMessage?.message, contains('brightness'));
        expect(store.brightness, 35);
        expect(store.hasSavedLighting, isTrue);
        expect(store.load(), isNull);
        await first.close();

        final restarted = _buildBloc(openRgb: openRgb, store: store);
        restarted.add(const RgbLightingStarted());
        await restarted.prepareToQuit();
        expect(openRgb.lastBrightness, 35);
        expect(openRgb.lastDirect, isNull);
        expect(openRgb.lastMode, isNull);
        await restarted.close();
      },
    );
  });

  group('idle lighting', () {
    const painting = RgbLightingSnapshot(
      keyColors: [Color(0xff010203), Color(0xff040506), Color(0xff070809)],
      selectedColor: Color(0xff010203),
      brightness: 42,
      activeMode: 'Direct',
      effects: [],
    );
    const black = Color(0xff000000);
    late _FakeOpenRgb repo;
    late _FakeStore store;
    late FakeDesktopIdleMonitor idle;
    late RgbLightingBloc bloc;

    Future<void> start({bool supported = true}) async {
      repo = _FakeOpenRgb();
      store = _FakeStore(painting);
      idle = FakeDesktopIdleMonitor(supported: supported);
      bloc = _buildBloc(openRgb: repo, store: store, idleMonitor: idle);
      addTearDown(bloc.close);
      final ready = bloc.stream.firstWhere(
        (s) => s.hasPainting && s.idleMonitorAvailable == supported,
      );
      bloc.add(const RgbLightingStarted());
      await ready;
    }

    Future<void> enable() async {
      bloc.add(
        const RgbIdleSettingChanged(true, KeyboardIdleTimeout.thirtySeconds),
      );
      expect(await idle.started.future, const Duration(seconds: 30));
    }

    Future<void> goIdle() async {
      final dark = bloc.stream.firstWhere((s) => s.idleOff);
      idle.notify!(true);
      await dark;
    }

    test(
      'Spectrum restores the measured level without repainting firmware colors',
      () async {
        final hid = _RecordingHid();
        final idle = FakeDesktopIdleMonitor();
        final bloc = _buildBloc(
          openRgb: _FakeOpenRgb(device: null),
          nativeRepository: SpectrumRgbRepository(service: hid),
          idleMonitor: idle,
        );
        addTearDown(bloc.close);
        bloc.add(const RgbLightingStarted());
        bloc.add(
          const RgbIdleSettingChanged(true, KeyboardIdleTimeout.oneMinute),
        );
        await idle.started.future;
        final dark = bloc.stream.firstWhere((s) => s.idleOff);
        idle.notify!(true);
        await dark;
        expect(hid.level, 0);
        await bloc.prepareToQuit();
        expect(hid.level, 4);
        expect(hid.paints, 0);
      },
    );

    test(
      'default and unsupported desktops leave the painting in place',
      () async {
        await start(supported: false);
        expect(bloc.state.idleEnabled, isFalse);
        expect(bloc.state.idleUnavailableReason, contains('desktop'));
        expect(idle.notify, isNull);
        expect(repo.lastDirect, painting.keyColors);
      },
    );

    test(
      'input restores the current profile and preserves the saved painting',
      () async {
        await start();
        expect(idle.notify, isNull);
        await enable();
        await goIdle();
        expect(repo.lastDirect, [black, black, black]);
        expect(store.saved!.toMap(), painting.toMap());
        const second = RgbLightingSnapshot(
          keyColors: [black, black, Color(0xffaabbcc)],
          selectedColor: Color(0xffaabbcc),
          brightness: 25,
          activeMode: 'Direct',
          effects: [],
        );
        store.profiles['Evening'] = second;
        final selected = bloc.stream.firstWhere((s) => s.brightness == 25);
        bloc.add(const RgbProfileLoaded('Evening'));
        await selected;
        expect(repo.lastDirect, [black, black, black]);
        final restored = bloc.stream.firstWhere((s) => !s.idleOff);
        idle.notify!(false);
        await restored;
        expect(repo.lastDirect, second.keyColors);
        expect(repo.lastBrightness, 25);
        expect(store.saved!.toMap(), second.toMap());
        expect(store.profiles['Evening'], same(second));
      },
    );

    test(
      'an idle notification queued behind a timeout change uses the new watch',
      () async {
        final keyboard = _ControlledOpenRgb();
        final idle = FakeDesktopIdleMonitor();
        final bloc = _buildBloc(openRgb: keyboard, idleMonitor: idle);
        addTearDown(bloc.close);
        bloc.add(const RgbLightingStarted());
        bloc.add(
          const RgbIdleSettingChanged(true, KeyboardIdleTimeout.thirtySeconds),
        );
        bloc.add(const RgbModeSelected('Static'));
        await idle.started.future;
        bloc.add(const RgbAllKeysFilled(Color(0xff123456)));
        await keyboard.started.future;
        bloc.add(
          const RgbIdleSettingChanged(true, KeyboardIdleTimeout.fiveMinutes),
        );
        idle.notify!(true);
        keyboard.firstWrite.complete();
        await bloc.prepareToQuit();
        expect(keyboard.writes, [List.filled(3, const Color(0xff123456))]);
      },
    );

    test(
      'disabling restores the keyboard and ignores late notifications',
      () async {
        await start();
        await enable();
        final oldWatch = idle.notify!;
        await goIdle();
        final disabled = bloc.stream.firstWhere((s) => !s.idleEnabled);
        bloc.add(
          const RgbIdleSettingChanged(false, KeyboardIdleTimeout.thirtySeconds),
        );
        await disabled;
        oldWatch(true);
        await bloc.prepareToQuit();
        expect(idle.notify, isNull);
        expect(repo.lastDirect, painting.keyColors);
      },
    );

    test(
      'quitting waits for restoration and lets the user retry a failed write',
      () async {
        await start();
        await enable();
        await goIdle();
        repo.rejectNextFrame = true;
        await expectLater(bloc.prepareToQuit(), throwsStateError);
        expect(bloc.state.idleOff, isTrue);
        await bloc.prepareToQuit();
        expect(repo.lastDirect, painting.keyColors);
        expect(bloc.state.idleOff, isFalse);
      },
    );

    test(
      'a failed idle write restores the painting and reports the error',
      () async {
        await start();
        await enable();
        repo.rejectNextFrame = true;
        final failed = bloc.stream.firstWhere((s) => s.errorMessage != null);
        idle.notify!(true);
        expect((await failed).idleOff, isFalse);
        expect(repo.lastDirect, painting.keyColors);
        expect(store.saved!.toMap(), painting.toMap());
      },
    );
  });

  test('dismissing an old RGB error preserves a newer failure', () async {
    final bloc = _buildBloc(openRgb: _FakeOpenRgb());
    addTearDown(bloc.close);
    final firstFailed = bloc.stream.firstWhere((s) => s.errorMessage != null);
    bloc.add(const RgbProfileLoaded('First'));
    final firstError = (await firstFailed).errorMessage!;
    final secondFailed = bloc.stream.firstWhere((s) => s.errorMessage != null);
    bloc.add(const RgbProfileLoaded('Second'));
    final secondError = (await secondFailed).errorMessage!;
    final brushChanged = bloc.stream.firstWhere(
      (s) => s.selectedColor == const Color(0xFF123456),
    );
    bloc.add(RgbErrorDismissed(firstError));
    bloc.add(const RgbColorSelected(Color(0xFF123456)));
    expect((await brushChanged).errorMessage, same(secondError));

    final dismissed = bloc.stream.firstWhere(
      (s) => s.visibleErrorMessage == null,
    );
    bloc.add(RgbErrorDismissed(secondError));
    await dismissed;
    expect(bloc.state.visibleErrorMessage, isNull);
    expect(bloc.state.errorMessage, same(secondError));
  });

  for (final edit in _OpenRgbEdit.values) {
    test(
      'failed OpenRGB ${edit.name} keeps the last successful values and can retry',
      () async {
        const previous = RgbLightingSnapshot(
          keyColors: [Color(0xFFFF0000), Color(0xFFFF0000), Color(0xFFFF0000)],
          selectedColor: Color(0xFF00FF00),
          activeMode: 'Direct',
          brightness: 75,
          effects: [],
        );
        const profile = RgbLightingSnapshot(
          keyColors: [Color(0xFF0000FF), Color(0xFF0000FF), Color(0xFF0000FF)],
          selectedColor: Color(0xFF0000FF),
          activeMode: 'Static',
          brightness: 25,
          effects: [],
        );
        final store = _FakeStore(previous)..profiles['Blue'] = profile;
        Completer<ProcessResult>? pending;
        final requested = Completer<void>();
        final service = OpenRgbCliService(
          processRunner: (_, args) async {
            if (args.singleOrNull == '--list-devices') {
              return ProcessResult(1, 0, '''0: Legion KB
Type: Keyboard
Modes: [Direct] Static 'Rainbow Wave'
LEDs: a b c
''', '');
            }
            if (pending != null) {
              requested.complete();
              return pending.future;
            }
            return ProcessResult(1, 0, '', '');
          },
        );
        final bloc = _buildBloc(openRgb: service, store: store);
        addTearDown(() async {
          final operation = pending;
          if (operation != null && !operation.isCompleted) {
            operation.complete(ProcessResult(1, 0, '', ''));
          }
          await bloc.close();
        });
        final initialized = bloc.stream.firstWhere(
          (s) => s.available && !s.isLoading,
        );
        bloc.add(const RgbLightingStarted());
        await initialized;
        final event = switch (edit) {
          _OpenRgbEdit.direct => const RgbAllKeysFilled(Color(0xFF0000FF)),
          _OpenRgbEdit.static => const RgbModeSelected('Static'),
          _OpenRgbEdit.effect => const RgbModeSelected('Rainbow Wave'),
          _OpenRgbEdit.brightness => const RgbBrightnessChanged(25),
          _OpenRgbEdit.profile => const RgbProfileLoaded('Blue'),
        };
        pending = Completer<ProcessResult>();
        final failed = bloc.stream.firstWhere((s) => s.errorMessage != null);
        bloc.add(event);
        await requested.future;
        expect(bloc.state.isApplying, isTrue);
        expect(bloc.state.keyColors, previous.keyColors);
        expect(bloc.state.activeMode, previous.activeMode);
        expect(bloc.state.brightness, previous.brightness);
        pending.complete(ProcessResult(1, 9, 'started', 'command rejected'));
        final failure = await failed;
        expect(failure.isApplying, isFalse);
        expect(failure.errorMessage?.kind, AppFailureKind.commandFailed);
        expect(failure.errorMessage?.details, contains('Exit code: 9'));
        expect(failure.errorMessage?.details, contains('command rejected'));
        expect(failure.keyColors, previous.keyColors);
        expect(failure.activeMode, previous.activeMode);
        expect(failure.brightness, previous.brightness);
        expect(store.saved?.toMap(), previous.toMap());

        pending = null;
        final retried = bloc.stream.firstWhere(
          (s) => !s.isApplying && s.errorMessage == null,
        );
        bloc.add(event);
        final applied = await retried;
        switch (edit) {
          case _OpenRgbEdit.direct:
            expect(applied.keyColors, profile.keyColors);
          case _OpenRgbEdit.static:
            expect(applied.activeMode, 'Static');
            expect(applied.keyColors, List.filled(3, previous.selectedColor));
          case _OpenRgbEdit.effect:
            expect(applied.activeMode, 'Rainbow Wave');
          case _OpenRgbEdit.brightness:
            expect(applied.brightness, 25);
          case _OpenRgbEdit.profile:
            expect(applied.keyColors, profile.keyColors);
            expect(applied.activeMode, profile.activeMode);
            expect(applied.brightness, profile.brightness);
        }
      },
    );
  }

  test('closing during discovery prevents queued profile writes', () async {
    final repo = _PendingKeyboard();
    final store = _FakeStore();
    store.profiles['Night'] = const RgbLightingSnapshot(
      keyColors: [Color(0xFF0000FF), Color(0xFF0000FF), Color(0xFF0000FF)],
      selectedColor: Color(0xFF0000FF),
      brightness: 40,
      activeMode: 'Direct',
      effects: [],
    );
    final bloc = _buildBloc(openRgb: repo, store: store);
    final loading = bloc.stream.firstWhere((s) => s.isLoading);
    bloc.add(const RgbLightingStarted());
    await loading;
    bloc.add(const RgbProfileLoaded('Night'));
    final closed = bloc.close();
    repo.loaded.complete(_kbd);
    await closed;
    expect(repo.lastDirect, isNull);
  });

  test('profiles for another keyboard fail without writing colors', () async {
    final repo = _FakeOpenRgb();
    final store = _FakeStore();
    store.profiles['Other keyboard'] = const RgbLightingSnapshot(
      keyColors: [Color(0xFF0000FF)],
      selectedColor: Color(0xFF0000FF),
      brightness: 40,
      activeMode: 'Direct',
      effects: [],
    );
    final bloc = _buildBloc(openRgb: repo, store: store);
    final failed = bloc.stream.firstWhere((s) => s.errorMessage != null);
    bloc.add(const RgbLightingStarted());
    bloc.add(const RgbProfileLoaded('Other keyboard'));
    expect(
      (await failed).errorMessage!.details,
      contains('different keyboard'),
    );
    expect(repo.lastDirect, isNull);
    await bloc.close();
  });

  test(
    'profile writes are ordered and a failed profile can be retried',
    () async {
      final repo = _ControlledOpenRgb();
      final store = _FakeStore();
      store.profiles['Night'] = const RgbLightingSnapshot(
        keyColors: [Color(0xFF0000FF), Color(0xFF0000FF), Color(0xFF0000FF)],
        selectedColor: Color(0xFF0000FF),
        brightness: 40,
        activeMode: 'Direct',
        effects: [],
      );
      store.profiles['Gaming'] = const RgbLightingSnapshot(
        keyColors: [Color(0xFFFF0000), Color(0xFFFF0000), Color(0xFFFF0000)],
        selectedColor: Color(0xFFFF0000),
        brightness: 90,
        activeMode: 'Direct',
        effects: [],
      );
      final bloc = _buildBloc(openRgb: repo, store: store);
      addTearDown(bloc.close);
      bloc.add(const RgbLightingStarted());
      bloc.add(const RgbProfileLoaded('Night'));
      await repo.started.future;
      bloc.add(const RgbProfileLoaded('Gaming'));
      expect(repo.writes, hasLength(1));
      final gaming = bloc.stream.firstWhere(
        (s) => s.brightness == 90 && !s.isApplying,
      );
      repo.firstWrite.complete();
      await gaming;
      expect(repo.writes, [
        store.profiles['Night']!.keyColors,
        store.profiles['Gaming']!.keyColors,
      ]);
      repo.fail = true;
      final failure = bloc.stream.firstWhere((s) => s.errorMessage != null);
      bloc.add(const RgbProfileLoaded('Night'));
      expect((await failure).brightness, 90);
      repo.fail = false;
      final retry = bloc.stream.firstWhere(
        (s) => s.brightness == 40 && !s.isApplying,
      );
      bloc.add(const RgbProfileLoaded('Night'));
      expect((await retry).errorMessage, isNull);
    },
  );

  test(
    'animated profiles run without a page and stop on write failure and close',
    () async {
      final native = _NativeKeyboard();
      final engine = SpectrumEffectEngine(native);
      final store = _FakeStore();
      store.profiles['Pulse'] = const RgbLightingSnapshot(
        keyColors: [Color(0xFF0000FF), Color(0xFF0000FF), Color(0xFF0000FF)],
        selectedColor: Color(0xFF0000FF),
        brightness: 40,
        activeMode: 'Direct',
        effects: [
          SpectrumRegionEffect(
            ledIndices: [0, 1],
            effect: SpectrumEffect.pulse,
            color: Color(0xFF0000FF),
          ),
        ],
      );
      final bloc = _buildBloc(
        openRgb: _FakeOpenRgb(),
        nativeRepository: native,
        store: store,
        effectEngine: engine,
      );
      addTearDown(() async {
        if (!bloc.isClosed) await bloc.close();
        engine.dispose();
      });
      final applied = bloc.stream.firstWhere(
        (s) => s.brightness == 40 && !s.isApplying,
      );
      bloc.add(const RgbLightingStarted());
      bloc.add(const RgbProfileLoaded('Pulse'));
      await applied;
      expect(engine.isRunning, isTrue);
      final writes = native.writes;
      final frame = Completer<void>();
      void onFrame() {
        if (engine.frame.value != null && !frame.isCompleted) frame.complete();
      }

      engine.frame.addListener(onFrame);
      await frame.future;
      engine.frame.removeListener(onFrame);
      expect(native.writes, greaterThan(writes));
      final failed = bloc.stream.firstWhere((s) => s.errorMessage != null);
      native.fail = true;
      await failed;
      expect(engine.isRunning, isFalse);
      expect(bloc.state.errorMessage, isNotNull);
      final dismissed = bloc.stream.firstWhere((s) => s.errorDismissed);
      bloc.add(RgbErrorDismissed(bloc.state.errorMessage!));
      await dismissed;
      expect(bloc.state.visibleErrorMessage, isNull);
      expect(engine.isRunning, isFalse);
      final brushChanged = bloc.stream.firstWhere(
        (s) => s.selectedColor == const Color(0xFF00FF00),
      );
      bloc.add(const RgbColorSelected(Color(0xFF00FF00)));
      await brushChanged;
      expect(engine.isRunning, isFalse);
      native.fail = false;
      final retried = bloc.stream.firstWhere(
        (s) => !s.isApplying && s.errorMessage == null,
      );
      bloc.add(const RgbProfileLoaded('Pulse'));
      await retried;
      expect(engine.isRunning, isTrue);
      await bloc.close();
      expect(engine.isRunning, isFalse);
    },
  );

  test(
    'profile load queued at startup applies its saved firmware mode',
    () async {
      final repo = _FakeOpenRgb(
        device: const RgbLightingDevice(
          index: 0,
          name: 'Keyboard',
          type: 'Keyboard',
          modes: ['Direct', 'Rainbow Wave'],
          leds: ['a', 'b', 'c'],
        ),
      );
      final store = _FakeStore();
      store.profiles['Gaming'] = const RgbLightingSnapshot(
        keyColors: [Color(0xFFFF0000), Color(0xFFFF0000), Color(0xFFFF0000)],
        selectedColor: Color(0xFFFF0000),
        brightness: 60,
        activeMode: 'Rainbow Wave',
        effects: [],
      );
      final bloc = _buildBloc(openRgb: repo, store: store);
      final applied = bloc.stream.firstWhere(
        (s) => s.activeMode == 'Rainbow Wave' && !s.isApplying,
      );
      bloc.add(const RgbLightingStarted());
      bloc.add(const RgbProfileLoaded('Gaming'));
      await applied;
      expect(repo.lastMode, 'Rainbow Wave');
      expect(repo.lastBrightness, 60);
      expect(repo.lastDirect, isNull);
      await bloc.close();
    },
  );

  test(
    'deleted profile reports failure instead of silently succeeding',
    () async {
      final bloc = _buildBloc(openRgb: _FakeOpenRgb(), store: _FakeStore());
      bloc.add(const RgbLightingStarted());
      await bloc.stream.firstWhere((s) => s.available);
      final failed = bloc.stream.firstWhere((s) => s.errorMessage != null);
      bloc.add(const RgbProfileLoaded('Deleted'));
      expect((await failed).errorMessage.toString(), contains('Deleted'));
      await bloc.close();
    },
  );

  group('RgbLightingBloc', () {
    late _FakeOpenRgb repo;
    setUp(() => repo = _FakeOpenRgb());

    blocTest<RgbLightingBloc, RgbLightingState>(
      'Started loads the keyboard and sizes the key buffer',
      build: () => _buildBloc(openRgb: repo),
      act: (b) => b.add(const RgbLightingStarted()),
      verify: (b) {
        expect(b.state.available, isTrue);
        expect(b.state.device?.name, 'Legion KB');
        expect(b.state.keyColors.length, 3);
      },
    );

    blocTest<RgbLightingBloc, RgbLightingState>(
      'Started with no device marks unavailable',
      build: () => _buildBloc(openRgb: _FakeOpenRgb(device: null)),
      act: (b) => b.add(const RgbLightingStarted()),
      verify: (b) => expect(b.state.available, isFalse),
    );

    blocTest<RgbLightingBloc, RgbLightingState>(
      'unknown native identity cannot synthesize a c987 keyboard',
      build: () => _buildBloc(
        openRgb: _FakeOpenRgb(device: null),
        nativeRepository: SpectrumRgbRepository(
          service: _RecordingHid(productId: 0xC988),
        ),
      ),
      act: (b) => b.add(const RgbLightingStarted()),
      verify: (b) {
        expect(b.state.available, isFalse);
        expect(b.state.nativeAvailable, isFalse);
        expect(b.state.device, isNull);
      },
    );

    blocTest<RgbLightingBloc, RgbLightingState>(
      'Started keeps the native keyboard when OpenRGB is absent',
      build: () => _buildBloc(
        openRgb: _FakeOpenRgb(device: null),
        nativeRepository: SpectrumRgbRepository(service: _RecordingHid()),
      ),
      act: (b) => b.add(const RgbLightingStarted()),
      verify: (b) {
        expect(b.state.available, isTrue);
        expect(b.state.nativeAvailable, isTrue);
        expect(
          b.state.device!.leds,
          kSpectrumC987Profile.ledValues.keys.toList(),
        );
        expect(b.state.keyboardLayout, same(kSpectrumC987Profile.layout));
        expect(b.state.device?.name, 'Legion Keyboard');
        expect(
          b.state.device?.modes,
          containsAll(['Direct', 'Static', ...kSpectrumFirmwareEffectModes]),
        );
      },
    );

    blocTest<RgbLightingBloc, RgbLightingState>(
      'Started keeps the native keyboard when the OpenRGB probe fails',
      build: () => _buildBloc(
        openRgb: _FakeOpenRgb(loadError: StateError('OpenRGB probe failed')),
        nativeRepository: SpectrumRgbRepository(service: _RecordingHid()),
      ),
      act: (b) => b.add(const RgbLightingStarted()),
      verify: (b) {
        expect(b.state.available, isTrue);
        expect(b.state.nativeAvailable, isTrue);
        expect(b.state.errorMessage, isNull);
      },
    );

    blocTest<RgbLightingBloc, RgbLightingState>(
      'Started surfaces OpenRGB errors when native Spectrum is unavailable',
      build: () => _buildBloc(
        openRgb: _FakeOpenRgb(loadError: StateError('OpenRGB probe failed')),
      ),
      act: (b) => b.add(const RgbLightingStarted()),
      verify: (b) {
        expect(b.state.available, isFalse);
        expect(b.state.errorMessage?.message, contains('OpenRGB probe failed'));
      },
    );

    blocTest<RgbLightingBloc, RgbLightingState>(
      'Started records native probe failures instead of blaming OpenRGB',
      build: () => _buildBloc(
        openRgb: _FakeOpenRgb(device: null),
        nativeRepository: SpectrumRgbRepository(service: _FailingHid()),
      ),
      act: (b) => b.add(const RgbLightingStarted()),
      verify: (b) {
        expect(b.state.available, isFalse);
        expect(
          b.state.nativeAvailabilityError,
          contains('hidraw probe failed'),
        );
      },
    );

    blocTest<RgbLightingBloc, RgbLightingState>(
      'ModeSelected applies the mode with the selected color',
      build: () => _buildBloc(openRgb: repo),
      act: (b) => _startThen(b, () => b.add(const RgbModeSelected('Static'))),
      verify: (b) {
        expect(repo.lastMode, 'Static');
        expect(repo.lastModeColor, b.state.selectedColor);
        expect(b.state.activeMode, 'Static');
      },
    );

    blocTest<RgbLightingBloc, RgbLightingState>(
      'ColorSelected updates the paint color without touching the device',
      build: () => _buildBloc(openRgb: repo),
      act: (b) =>
          _startThen(b, () => b.add(const RgbColorSelected(Color(0xFF00FF00)))),
      verify: (b) {
        expect(b.state.selectedColor, const Color(0xFF00FF00));
        expect(repo.lastMode, isNull);
        expect(repo.lastDirect, isNull);
      },
    );

    blocTest<RgbLightingBloc, RgbLightingState>(
      'BrightnessChanged applies brightness',
      build: () => _buildBloc(openRgb: repo),
      act: (b) => _startThen(b, () => b.add(const RgbBrightnessChanged(40))),
      verify: (b) {
        expect(repo.lastBrightness, 40);
        expect(b.state.brightness, 40);
      },
    );

    blocTest<RgbLightingBloc, RgbLightingState>(
      'KeyPainted paints one LED via Direct and records it in the buffer',
      build: () => _buildBloc(openRgb: repo),
      act: (b) => _startThen(b, () {
        b.add(const RgbColorSelected(Color(0xFFFF0000)));
        b.add(const RgbKeyPainted(1));
      }),
      verify: (b) {
        expect(b.state.activeMode, 'Direct');
        expect(b.state.keyColors[1], const Color(0xFFFF0000));
        expect(repo.lastDirect?[1], const Color(0xFFFF0000));
        expect(repo.lastDirect?.length, 3);
      },
    );

    blocTest<RgbLightingBloc, RgbLightingState>(
      'AllKeysFilled fills every LED via Direct',
      build: () => _buildBloc(openRgb: repo),
      act: (b) =>
          _startThen(b, () => b.add(const RgbAllKeysFilled(Color(0xFF0000FF)))),
      verify: (b) {
        expect(b.state.keyColors, everyElement(const Color(0xFF0000FF)));
        expect(repo.lastDirect?.length, 3);
      },
    );

    blocTest<RgbLightingBloc, RgbLightingState>(
      'KeyErased turns a painted LED off',
      build: () => _buildBloc(openRgb: repo),
      act: (b) => _startThen(b, () {
        b.add(const RgbColorSelected(Color(0xFFFF0000)));
        b.add(const RgbKeyPainted(1));
        b.add(const RgbKeyErased(1));
      }),
      verify: (b) {
        expect(b.state.keyColors[1], const Color(0xFF000000));
        expect(repo.lastDirect?[1], const Color(0xFF000000));
      },
    );

    blocTest<RgbLightingBloc, RgbLightingState>(
      'KeyPicked copies an LED color into the selected color',
      build: () => _buildBloc(openRgb: repo),
      act: (b) => _startThen(b, () {
        b.add(const RgbColorSelected(Color(0xFF00FF00)));
        b.add(const RgbKeyPainted(2));
        b.add(const RgbColorSelected(Color(0xFFFF0000)));
        b.add(const RgbKeyPicked(2));
      }),
      verify: (b) => expect(b.state.selectedColor, const Color(0xFF00FF00)),
    );

    blocTest<RgbLightingBloc, RgbLightingState>(
      'RegionFilled paints only the given LEDs',
      build: () => _buildBloc(openRgb: repo),
      act: (b) => _startThen(b, () {
        b.add(const RgbColorSelected(Color(0xFF0000FF)));
        b.add(const RgbRegionFilled([0, 2]));
      }),
      verify: (b) {
        expect(b.state.keyColors[0], const Color(0xFF0000FF));
        expect(b.state.keyColors[1], const Color(0xFF000000));
        expect(b.state.keyColors[2], const Color(0xFF0000FF));
      },
    );

    blocTest<RgbLightingBloc, RgbLightingState>(
      'Static fills the keyboard, saving the Direct buffer; Direct restores it',
      build: () => _buildBloc(openRgb: repo),
      act: (b) => _startThen(b, () {
        b.add(const RgbColorSelected(Color(0xFFFF0000)));
        b.add(const RgbKeyPainted(0));
        b.add(const RgbColorSelected(Color(0xFF00FF00)));
        b.add(const RgbModeSelected('Static'));
        b.add(const RgbModeSelected('Direct'));
      }),
      verify: (b) {
        expect(b.state.activeMode, 'Direct');
        expect(b.state.keyColors[0], const Color(0xFFFF0000));
        expect(b.state.keyColors[1], const Color(0xFF000000));
      },
    );

    blocTest<RgbLightingBloc, RgbLightingState>(
      'Static applies color changes immediately as a uniform fill',
      build: () => _buildBloc(openRgb: repo),
      act: (b) => _startThen(b, () {
        b.add(const RgbModeSelected('Static'));
        b.add(const RgbColorSelected(Color(0xFF123456)));
      }),
      verify: (b) {
        expect(b.state.activeMode, 'Static');
        expect(b.state.keyColors, everyElement(const Color(0xFF123456)));
      },
    );

    blocTest<RgbLightingBloc, RgbLightingState>(
      'EffectAssigned adds a region effect tinted by the selected color',
      build: () => _buildBloc(openRgb: repo),
      act: (b) => _startThen(b, () {
        b.add(const RgbColorSelected(Color(0xFFFF0000)));
        b.add(const RgbEffectAssigned('Numpad', [1, 2], SpectrumEffect.pulse));
      }),
      verify: (b) {
        expect(b.state.effects.single.label, 'Numpad');
        expect(b.state.effects.single.ledIndices, [1, 2]);
        expect(b.state.effects.single.effect, SpectrumEffect.pulse);
        expect(b.state.effects.single.color, const Color(0xFFFF0000));
      },
    );

    blocTest<RgbLightingBloc, RgbLightingState>(
      'EffectAssigned replaces the effect already on that scope',
      build: () => _buildBloc(openRgb: repo),
      act: (b) => _startThen(b, () {
        b.add(const RgbEffectAssigned('Numpad', [1], SpectrumEffect.pulse));
        b.add(const RgbEffectAssigned('Numpad', [1], SpectrumEffect.wave));
      }),
      verify: (b) {
        expect(b.state.effects.length, 1);
        expect(b.state.effects.single.effect, SpectrumEffect.wave);
      },
    );

    blocTest<RgbLightingBloc, RgbLightingState>(
      'EffectsCleared removes every effect',
      build: () => _buildBloc(openRgb: repo),
      act: (b) => _startThen(b, () {
        b.add(
          const RgbEffectAssigned('All', [0, 1, 2], SpectrumEffect.rainbow),
        );
        b.add(const RgbEffectsCleared());
      }),
      verify: (b) => expect(b.state.effects, isEmpty),
    );

    blocTest<RgbLightingBloc, RgbLightingState>(
      'ScopeEffectCleared removes only that scope effect',
      build: () => _buildBloc(openRgb: repo),
      act: (b) => _startThen(b, () {
        b.add(const RgbEffectAssigned('Numpad', [1], SpectrumEffect.pulse));
        b.add(const RgbEffectAssigned('Function', [0], SpectrumEffect.wave));
        b.add(const RgbScopeEffectCleared('Numpad'));
      }),
      verify: (b) {
        expect(b.state.effects.length, 1);
        expect(b.state.effects.single.label, 'Function');
      },
    );

    blocTest<RgbLightingBloc, RgbLightingState>(
      'Started restores and re-applies a saved snapshot that fits the device',
      build: () => _buildBloc(
        openRgb: repo,
        store: _FakeStore(
          const RgbLightingSnapshot(
            keyColors: [
              Color(0xFFFF0000),
              Color(0xFF00FF00),
              Color(0xFF0000FF),
            ],
            selectedColor: Color(0xFF00FF00),
            brightness: 55,
            activeMode: 'Direct',
            effects: [],
          ),
        ),
      ),
      act: (b) => b.add(const RgbLightingStarted()),
      verify: (b) {
        expect(b.state.keyColors, [
          const Color(0xFFFF0000),
          const Color(0xFF00FF00),
          const Color(0xFF0000FF),
        ]);
        expect(b.state.brightness, 55);
        expect(b.state.selectedColor, const Color(0xFF00FF00));
        expect(repo.lastDirect, isNotNull); // re-applied (native absent → CLI)
      },
    );

    test('persists the painting whenever it changes', () async {
      final store = _FakeStore();
      final bloc = _buildBloc(openRgb: repo, store: store);
      await _startThen(bloc, () {
        bloc.add(const RgbColorSelected(Color(0xFFAABBCC)));
        bloc.add(const RgbKeyPainted(0));
      });
      await Future<void>.delayed(Duration.zero);
      expect(store.saved, isNotNull);
      expect(store.saved!.keyColors[0], const Color(0xFFAABBCC));
      await bloc.close();
    });

    test('ProfileSaved stores the current setup and lists the name', () async {
      final store = _FakeStore();
      final bloc = _buildBloc(openRgb: repo, store: store);
      await _startThen(bloc, () {
        bloc.add(const RgbColorSelected(Color(0xFF112233)));
        bloc.add(const RgbKeyPainted(0));
        bloc.add(const RgbProfileSaved('Gaming'));
      });
      await Future<void>.delayed(Duration.zero);
      expect(store.profiles['Gaming']?.keyColors[0], const Color(0xFF112233));
      expect(bloc.state.profileNames, contains('Gaming'));
      await bloc.close();
    });

    test('ProfileLoaded restores and re-applies a saved profile', () async {
      final store = _FakeStore();
      store.profiles['Work'] = const RgbLightingSnapshot(
        keyColors: [Color(0xFFAA0000), Color(0xFF00BB00), Color(0xFF0000CC)],
        selectedColor: Color(0xFF00BB00),
        brightness: 42,
        activeMode: 'Direct',
        effects: [],
      );
      final bloc = _buildBloc(openRgb: repo, store: store);
      await _startThen(bloc, () => bloc.add(const RgbProfileLoaded('Work')));
      await Future<void>.delayed(Duration.zero);
      expect(bloc.state.keyColors[0], const Color(0xFFAA0000));
      expect(bloc.state.brightness, 42);
      expect(repo.lastDirect, isNotNull); // re-applied (native absent → CLI)
      await bloc.close();
    });

    test('ProfileDeleted removes the profile and its name', () async {
      final store = _FakeStore();
      store.profiles['Old'] = const RgbLightingSnapshot(
        keyColors: [Color(0xFF000000), Color(0xFF000000), Color(0xFF000000)],
        selectedColor: Color(0xFFFFFFFF),
        brightness: 100,
        activeMode: 'Direct',
        effects: [],
      );
      final bloc = _buildBloc(openRgb: repo, store: store);
      await _startThen(bloc, () => bloc.add(const RgbProfileDeleted('Old')));
      await Future<void>.delayed(Duration.zero);
      expect(store.profiles.containsKey('Old'), isFalse);
      expect(bloc.state.profileNames, isNot(contains('Old')));
      await bloc.close();
    });

    test(
      'AllKeysFilled re-paints natively even when the color is unchanged',
      () async {
        final hid = _RecordingHid();
        const realKbd = RgbLightingDevice(
          index: 0,
          name: 'KB',
          type: 'Keyboard',
          modes: ['Direct'],
          leds: ['Key: Escape', 'Key: F1', 'Key: F2'],
        );
        final bloc = _buildBloc(
          openRgb: _FakeOpenRgb(device: realKbd),
          nativeRepository: SpectrumRgbRepository(service: hid),
        );
        await _startThen(bloc, () {});
        bloc.add(const RgbAllKeysFilled(Color(0xFFFFFFFF)));
        await Future<void>.delayed(Duration.zero);
        final before = hid.profileWrites;
        // Re-fill the SAME color — must still push the static profile.
        bloc.add(const RgbAllKeysFilled(Color(0xFFFFFFFF)));
        await Future<void>.delayed(Duration.zero);
        expect(hid.profileWrites, greaterThan(before));
        expect(hid.directWrites, 0);
        await bloc.close();
      },
    );

    test(
      'native Spectrum applies built-in firmware effects without OpenRGB',
      () async {
        final native = _NativeKeyboard();
        final openRgb = _FakeOpenRgb(device: null);
        final bloc = _buildBloc(openRgb: openRgb, nativeRepository: native);
        addTearDown(bloc.close);

        await _startThen(bloc, () {
          bloc.add(const RgbColorSelected(Color(0xFF112233)));
          bloc.add(const RgbModeSelected('Color Pulse'));
        });
        await Future<void>.delayed(Duration.zero);

        expect(bloc.state.activeMode, 'Color Pulse');
        expect(native.firmwareEffectWrites, 1);
        expect(native.lastFirmwareEffect, SpectrumHardwareEffect.colorPulse);
        expect(native.lastFirmwareColor, const Color(0xFF112233));
        expect(openRgb.lastMode, isNull);
      },
    );

    test('assigning a software effect uses Direct mode and clearing restores firmware Static', () async {
      final native = _NativeKeyboard();
      final engine = SpectrumEffectEngine(native);
      final bloc = _buildBloc(
        openRgb: _FakeOpenRgb(device: null),
        nativeRepository: native,
        effectEngine: engine,
      );
      addTearDown(() async {
        if (!bloc.isClosed) await bloc.close();
        engine.dispose();
      });

      await _startThen(bloc, () {
        bloc.add(const RgbAllKeysFilled(Color(0xFFFFFFFF)));
        bloc.add(
          const RgbEffectAssigned('Numpad', [0, 1], SpectrumEffect.pulse),
        );
      });
      await Future<void>.delayed(Duration.zero);
      expect(native.staticWrites, 1);
      expect(native.directWrites, greaterThanOrEqualTo(1));

      final staticBeforeClear = native.staticWrites;
      bloc.add(const RgbScopeEffectCleared('Numpad'));
      await Future<void>.delayed(Duration.zero);
      expect(native.staticWrites, staticBeforeClear + 1);
      expect(engine.isRunning, isFalse);
    });

    test('quitting during a software animation restores the base static painting on firmware', () async {
      final native = _NativeKeyboard();
      final engine = SpectrumEffectEngine(native);
      final bloc = _buildBloc(
        openRgb: _FakeOpenRgb(device: null),
        nativeRepository: native,
        effectEngine: engine,
      );
      addTearDown(() async {
        if (!bloc.isClosed) await bloc.close();
        engine.dispose();
      });

      await _startThen(bloc, () {
        bloc.add(const RgbAllKeysFilled(Color(0xFFFFFFFF)));
        bloc.add(const RgbEffectAssigned('All', [0, 1], SpectrumEffect.pulse));
      });
      await Future<void>.delayed(Duration.zero);
      final staticBeforeQuit = native.staticWrites;

      await bloc.prepareToQuit();
      expect(native.staticWrites, staticBeforeQuit + 1);
      expect(engine.isRunning, isFalse);
    });

    test(
      'startup reads hardware brightness when no brightness is saved yet',
      () async {
        final native = _NativeKeyboard()..initialBrightnessPercent = 33;
        final bloc = _buildBloc(
          openRgb: _FakeOpenRgb(device: null),
          nativeRepository: native,
        );
        addTearDown(bloc.close);

        bloc.add(const RgbLightingStarted());
        final started = await bloc.stream.firstWhere((s) => !s.isLoading);
        expect(started.brightness, 33);
      },
    );

    group('time-of-day brightness schedule', () {
      test('resolves period boundaries and transitions', () {
        expect(
          KeyboardBrightnessPeriod.forTime(DateTime(2026, 12, 11, 0, 0)),
          KeyboardBrightnessPeriod.night,
        );
        expect(
          KeyboardBrightnessPeriod.forTime(DateTime(2026, 12, 11, 6, 59)),
          KeyboardBrightnessPeriod.night,
        );
        expect(
          KeyboardBrightnessPeriod.forTime(DateTime(2026, 12, 11, 7, 0)),
          KeyboardBrightnessPeriod.day,
        );
        expect(
          KeyboardBrightnessPeriod.forTime(DateTime(2026, 12, 11, 18, 59)),
          KeyboardBrightnessPeriod.day,
        );
        expect(
          KeyboardBrightnessPeriod.forTime(DateTime(2026, 12, 11, 19, 0)),
          KeyboardBrightnessPeriod.evening,
        );
        expect(
          KeyboardBrightnessPeriod.forTime(DateTime(2026, 12, 11, 21, 59)),
          KeyboardBrightnessPeriod.evening,
        );
        expect(
          KeyboardBrightnessPeriod.forTime(DateTime(2026, 12, 11, 22, 0)),
          KeyboardBrightnessPeriod.night,
        );
        expect(
          KeyboardBrightnessPeriod.day.next,
          KeyboardBrightnessPeriod.evening,
        );
        expect(
          KeyboardBrightnessPeriod.evening.next,
          KeyboardBrightnessPeriod.night,
        );
        expect(
          KeyboardBrightnessPeriod.night.next,
          KeyboardBrightnessPeriod.day,
        );
        expect(KeyboardBrightnessPeriod.day.formattedStartHour, '07:00');
      });

      test('persists enabled setting across restarts and applies scheduled brightness on launch', () async {
        final dir = await Directory.systemTemp.createTemp(
          'brightness-schedule-',
        );
        addTearDown(() async {
          await Hive.close();
          await dir.delete(recursive: true);
        });
        var box = await Hive.openBox<dynamic>('preferences', path: dir.path);
        var scheduleStore = KeyboardBrightnessScheduleStore(box);
        final rgbBox = await Hive.openBox<dynamic>(
          'rgb_lighting',
          path: dir.path,
        );
        final rgbStore = RgbLightingStore(rgbBox);
        await rgbStore.save(
          const RgbLightingSnapshot(
            keyColors: [
              Color(0xFFFF0000),
              Color(0xFFFF0000),
              Color(0xFFFF0000),
            ],
            selectedColor: Color(0xFFFF0000),
            brightness: 80,
            activeMode: 'Direct',
            effects: [],
          ),
        );

        var currentTime = DateTime(2026, 12, 11, 20, 0);
        final first = _buildBloc(
          openRgb: repo,
          store: rgbStore,
          brightnessScheduleStore: scheduleStore,
          now: () => currentTime,
        );
        await _startThen(first, () {
          first.add(const RgbBrightnessScheduleChanged(true));
        });
        await first.stream.firstWhere(
          (s) =>
              s.brightnessScheduleEnabled &&
              s.brightnessSchedulePeriod == KeyboardBrightnessPeriod.evening &&
              s.brightness == 50,
        );
        expect(repo.lastBrightness, 50);
        expect(scheduleStore.enabled, isTrue);
        await first.close();

        await box.close();
        box = await Hive.openBox<dynamic>('preferences', path: dir.path);
        scheduleStore = KeyboardBrightnessScheduleStore(box);
        expect(scheduleStore.enabled, isTrue);

        currentTime = DateTime(2026, 12, 11, 23, 30);
        final restartedRepo = _FakeOpenRgb();
        final restarted = _buildBloc(
          openRgb: restartedRepo,
          store: rgbStore,
          brightnessScheduleStore: scheduleStore,
          now: () => currentTime,
        );
        addTearDown(restarted.close);
        restarted.add(const RgbLightingStarted());
        final ready = await restarted.stream.firstWhere((s) => !s.isLoading);
        expect(ready.brightnessScheduleEnabled, isTrue);
        expect(ready.brightnessSchedulePeriod, KeyboardBrightnessPeriod.night);
        expect(ready.brightness, 10);
        expect(restartedRepo.lastBrightness, 10);
      });

      test(
        'loading a power-mode profile keeps the scheduled brightness',
        () async {
          final store = _FakeStore()
            ..profiles['Gaming'] = const RgbLightingSnapshot(
              keyColors: [
                Color(0xFF00FF00),
                Color(0xFF00FF00),
                Color(0xFF00FF00),
              ],
              selectedColor: Color(0xFF00FF00),
              brightness: 95,
              activeMode: 'Direct',
              effects: [],
            );
          final bloc = _buildBloc(
            openRgb: repo,
            store: store,
            now: () => DateTime(2026, 12, 11, 22, 15),
          );
          addTearDown(bloc.close);
          await _startThen(bloc, () {
            bloc.add(const RgbBrightnessScheduleChanged(true));
          });
          await bloc.stream.firstWhere(
            (s) => s.brightness == 10 && !s.isApplying,
          );

          bloc.add(const RgbProfileLoaded('Gaming'));
          final applied = await bloc.stream.firstWhere(
            (s) =>
                s.keyColors.first == const Color(0xFF00FF00) && !s.isApplying,
          );
          expect(applied.brightness, 10);
          expect(repo.lastBrightness, 10);
        },
      );

      test('manual brightness holds within the current period and resets on the next period', () async {
        var currentTime = DateTime(2026, 12, 11, 18, 50);
        final bloc = _buildBloc(
          openRgb: repo,
          now: () => currentTime,
          brightnessScheduleInterval: const Duration(milliseconds: 20),
        );
        addTearDown(bloc.close);
        await _startThen(bloc, () {
          bloc.add(const RgbBrightnessScheduleChanged(true));
        });
        await bloc.stream.firstWhere(
          (s) => s.brightness == 100 && !s.isApplying,
        );

        bloc.add(const RgbBrightnessChanged(35));
        final manual = await bloc.stream.firstWhere(
          (s) => s.brightness == 35 && s.brightnessScheduleManualOverride,
        );
        expect(manual.brightnessSchedulePeriod, KeyboardBrightnessPeriod.day);

        // Stay inside daytime across ticks: manual brightness must hold.
        await Future<void>.delayed(const Duration(milliseconds: 50));
        expect(bloc.state.brightness, 35);
        expect(bloc.state.brightnessScheduleManualOverride, isTrue);

        // Cross into evening: schedule resets brightness to 50%.
        currentTime = DateTime(2026, 12, 11, 19, 0);
        final nextPeriod = await bloc.stream.firstWhere(
          (s) =>
              s.brightnessSchedulePeriod == KeyboardBrightnessPeriod.evening &&
              s.brightness == 50,
        );
        expect(nextPeriod.brightnessScheduleManualOverride, isFalse);
        expect(repo.lastBrightness, 50);
      });

      test('scheduled transition does not wake an idle-dark Spectrum keyboard and applies on wake', () async {
        final hid = _RecordingHid()..level = 9;
        final idle = FakeDesktopIdleMonitor();
        var currentTime = DateTime(2026, 12, 11, 18, 55);
        final bloc = _buildBloc(
          openRgb: _FakeOpenRgb(device: null),
          nativeRepository: SpectrumRgbRepository(service: hid),
          idleMonitor: idle,
          now: () => currentTime,
        );
        addTearDown(bloc.close);

        bloc.add(const RgbLightingStarted());
        bloc.add(const RgbBrightnessScheduleChanged(true));
        bloc.add(
          const RgbIdleSettingChanged(true, KeyboardIdleTimeout.oneMinute),
        );
        await idle.started.future;
        final dark = bloc.stream.firstWhere((s) => s.idleOff);
        idle.notify!(true);
        await dark;
        expect(hid.level, 0);

        currentTime = DateTime(2026, 12, 11, 22, 0);
        bloc.add(const RgbBrightnessScheduleTicked());
        final updatedWhileDark = await bloc.stream.firstWhere(
          (s) =>
              s.brightnessSchedulePeriod == KeyboardBrightnessPeriod.night &&
              s.brightness == 10,
        );
        expect(updatedWhileDark.idleOff, isTrue);
        expect(hid.level, 0);

        final awake = bloc.stream.firstWhere((s) => !s.idleOff);
        idle.notify!(false);
        await awake;
        expect(hid.level, 1); // 10% -> Spectrum level 1
      });

      test(
        'disabling schedule keeps current brightness and stops period updates',
        () async {
          var currentTime = DateTime(2026, 12, 11, 18, 55);
          final bloc = _buildBloc(openRgb: repo, now: () => currentTime);
          addTearDown(bloc.close);
          await _startThen(bloc, () {
            bloc.add(const RgbBrightnessScheduleChanged(true));
          });
          await bloc.stream.firstWhere((s) => s.brightness == 100);

          bloc.add(const RgbBrightnessScheduleChanged(false));
          final disabled = await bloc.stream.firstWhere(
            (s) => !s.brightnessScheduleEnabled,
          );
          expect(disabled.brightness, 100);
          expect(disabled.brightnessSchedulePeriod, isNull);

          currentTime = DateTime(2026, 12, 11, 22, 0);
          bloc.add(const RgbBrightnessScheduleTicked());
          await bloc.prepareToQuit();
          expect(bloc.state.brightness, 100);
        },
      );
    });
  });
}
