import 'package:dbus/dbus.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive_ce/hive.dart';
import 'package:legion_frontend/core/models/app_failure.dart';
import 'package:legion_frontend/core/providers/window_polling.dart';
import 'package:legion_frontend/features/fans/bloc/fans_bloc.dart';
import 'package:legion_frontend/features/fans/bloc/fans_event.dart';
import 'package:legion_frontend/features/fans/models/fans_snapshot.dart';
import 'package:legion_frontend/features/fans/providers/fans_provider.dart';
import 'package:legion_frontend/features/fans/repository/fans_repository.dart';
import 'package:legion_frontend/features/platform_surfaces/notifications/desktop_notifications.dart';
import 'package:legion_frontend/features/platform_surfaces/notifications/desktop_notifications_provider.dart';
import 'package:legion_frontend/features/power/bloc/power_bloc.dart';
import 'package:legion_frontend/features/power/bloc/power_event.dart';
import 'package:legion_frontend/features/power/models/power_mode.dart';
import 'package:legion_frontend/features/power/models/power_snapshot.dart';
import 'package:legion_frontend/features/power/providers/power_provider.dart';
import 'package:legion_frontend/features/power/repository/power_repository.dart';
import 'package:legion_frontend/features/settings/bloc/settings_event.dart';
import 'package:legion_frontend/features/settings/providers/settings_provider.dart';
import 'package:legion_frontend/features/settings/repository/desktop_notifications_store.dart';
import 'package:mocktail/mocktail.dart';

class _FakeBus extends Fake implements DBusClient {
  final messages = <({String summary, String body})>[];
  int closes = 0;

  @override
  Future<String?> getNameOwner(String name) async => ':1.42';

  @override
  Future<DBusMethodSuccessResponse> callMethod({
    String? destination,
    required DBusObjectPath path,
    String? interface,
    required String name,
    Iterable<DBusValue> values = const [],
    DBusSignature? replySignature,
    bool noReplyExpected = false,
    bool noAutoStart = false,
    bool allowInteractiveAuthorization = false,
  }) async {
    messages.add((
      summary: (values.elementAt(3) as DBusString).value,
      body: (values.elementAt(4) as DBusString).value,
    ));
    return DBusMethodSuccessResponse([const DBusUint32(1)]);
  }

  @override
  Future<void> close() async => closes++;
}

class _FakePowerRepo implements PowerRepository {
  PowerSnapshot snapshot = const PowerSnapshot(
    currentMode: PowerMode('balanced'),
    availableModes: [PowerMode('low-power'), PowerMode('balanced')],
    powerLimits: [],
    cpuOverclockEnabled: null,
    gpuOverclockEnabled: null,
    onPowerSupply: true,
  );
  Object? loadError;

  @override
  Future<PowerSnapshot> loadSnapshot() async {
    if (loadError != null) throw loadError!;
    return snapshot;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FakeFansRepo implements FansRepository {
  FansSnapshot snapshot = const FansSnapshot(
    platformProfile: 'balanced',
    onPowerSupply: true,
    recommendedPreset: null,
    availablePresets: [],
    miniFanCurveEnabled: null,
    lockFanControllerEnabled: null,
    maximumFanSpeedEnabled: false,
    fanCurve: null,
  );
  Object? loadError;

  @override
  Future<FansSnapshot> loadSnapshot() async {
    if (loadError != null) throw loadError!;
    return snapshot;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _MockPreferencesBox extends Mock implements Box<dynamic> {}

Future<void> _pumpQueue() async {
  for (var i = 0; i < 8; i++) {
    await Future<void>.delayed(Duration.zero);
  }
}

void main() {
  test('runtime stays idle when disabled and sends only confirmed hidden transitions when enabled', () async {
    final bus = _FakeBus();
    final powerRepo = _FakePowerRepo();
    final fansRepo = _FakeFansRepo();
    final box = _MockPreferencesBox();
    when(() => box.get('desktopNotifications')).thenReturn(false);
    when(() => box.put('desktopNotifications', any())).thenAnswer((_) async {});

    final container = ProviderContainer(
      overrides: [
        desktopNotificationsStoreProvider.overrideWithValue(
          DesktopNotificationsStore(box),
        ),
        desktopNotificationsProvider.overrideWith((ref) {
          final service = DesktopNotifications(
            createClient: () => bus,
            checkSessionLocked: (_) async => false,
          );
          ref.onDispose(service.close);
          return service;
        }),
        powerRepositoryProvider.overrideWithValue(powerRepo),
        fansRepositoryProvider.overrideWithValue(fansRepo),
        powerBlocProvider.overrideWith(
          (ref) => PowerBloc(
            repository: powerRepo,
            polling: ref.watch(windowPollingProvider),
            pollInterval: const Duration(days: 1),
          ),
        ),
        fansBlocProvider.overrideWith(
          (ref) => FansBloc(
            repository: fansRepo,
            polling: ref.watch(windowPollingProvider),
            pollInterval: const Duration(days: 1),
          ),
        ),
      ],
    );
    addTearDown(container.dispose);

    container.read(windowVisibleProvider.notifier).setVisible(false);
    final runtimeSub = container.listen(
      desktopNotificationsRuntimeProvider,
      (_, _) {},
    );
    addTearDown(runtimeSub.close);
    await _pumpQueue();
    expect(bus.messages, isEmpty);

    // Enable notifications and load initial state: must not announce initial values.
    container
        .read(settingsBlocProvider.bloc)
        .add(const DesktopNotificationsChanged(true));
    await _pumpQueue();
    container.read(powerBlocProvider.bloc).add(const PowerRefreshRequested());
    container.read(fansBlocProvider.bloc).add(const FansRefreshRequested());
    await _pumpQueue();
    expect(bus.messages, isEmpty);

    // Confirmed power-mode change while hidden sends a notification.
    powerRepo.snapshot = const PowerSnapshot(
      currentMode: PowerMode('low-power'),
      availableModes: [PowerMode('low-power'), PowerMode('balanced')],
      powerLimits: [],
      cpuOverclockEnabled: null,
      gpuOverclockEnabled: null,
      onPowerSupply: true,
    );
    container.read(powerBlocProvider.bloc).add(const PowerRefreshRequested());
    await _pumpQueue();
    const quietMessage = (
      summary: 'Power mode: Quiet',
      body: 'Keeps heat, noise, and power use low.',
    );
    expect(bus.messages, [quietMessage]);

    // Error state does not send a notification.
    powerRepo.loadError = const AppFailure('read failed');
    container.read(powerBlocProvider.bloc).add(const PowerRefreshRequested());
    await _pumpQueue();
    expect(bus.messages, [quietMessage]);
    powerRepo.loadError = null;

    // Confirmed fan-boost change while hidden sends a notification.
    fansRepo.snapshot = const FansSnapshot(
      platformProfile: 'low-power',
      onPowerSupply: true,
      recommendedPreset: null,
      availablePresets: [],
      miniFanCurveEnabled: null,
      lockFanControllerEnabled: null,
      maximumFanSpeedEnabled: true,
      fanCurve: null,
    );
    container.read(fansBlocProvider.bloc).add(const FansRefreshRequested());
    await _pumpQueue();
    const fanBoostMessage = (
      summary: 'Fan boost enabled',
      body: 'Fans run at maximum speed.',
    );
    expect(bus.messages, [quietMessage, fanBoostMessage]);

    // Change while window is visible is suppressed.
    container.read(windowVisibleProvider.notifier).setVisible(true);
    powerRepo.snapshot = const PowerSnapshot(
      currentMode: PowerMode('balanced'),
      availableModes: [PowerMode('low-power'), PowerMode('balanced')],
      powerLimits: [],
      cpuOverclockEnabled: null,
      gpuOverclockEnabled: null,
      onPowerSupply: true,
    );
    container.read(powerBlocProvider.bloc).add(const PowerRefreshRequested());
    await _pumpQueue();
    expect(bus.messages, [quietMessage, fanBoostMessage]);
  });
}
