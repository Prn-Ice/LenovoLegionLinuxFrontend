import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:legion_frontend/core/models/app_failure.dart';
import 'package:legion_frontend/core/providers/system_services_provider.dart';
import 'package:legion_frontend/core/providers/window_polling.dart';
import 'package:legion_frontend/core/services/legion_sysfs_service.dart';
import 'package:legion_frontend/features/battery/bloc/battery_bloc.dart';
import 'package:legion_frontend/features/battery/models/battery_snapshot.dart';
import 'package:legion_frontend/features/battery/providers/battery_provider.dart';
import 'package:legion_frontend/features/battery/repository/battery_repository.dart';
import 'package:legion_frontend/features/dashboard/bloc/dashboard_bloc.dart';
import 'package:legion_frontend/features/dashboard/models/dashboard_snapshot.dart';
import 'package:legion_frontend/features/dashboard/providers/dashboard_provider.dart';
import 'package:legion_frontend/features/dashboard/repository/dashboard_repository.dart';
import 'package:legion_frontend/features/navigation/models/app_section.dart';
import 'package:legion_frontend/features/platform_surfaces/tray/tray_menu.dart';
import 'package:legion_frontend/features/platform_surfaces/tray/tray_quick_actions.dart';
import 'package:legion_frontend/features/power/bloc/power_bloc.dart';
import 'package:legion_frontend/features/power/models/power_mode.dart';
import 'package:legion_frontend/features/power/models/power_snapshot.dart';
import 'package:legion_frontend/features/power/providers/power_provider.dart';
import 'package:legion_frontend/features/power/repository/power_repository.dart';

class FakePowerRepository implements PowerRepository {
  PowerSnapshot snapshot = const PowerSnapshot(
    currentMode: PowerMode('balanced'),
    availableModes: [
      PowerMode('low-power'),
      PowerMode('balanced'),
      PowerMode('performance'),
      PowerMode('balanced-performance'),
    ],
    powerLimits: [],
    cpuOverclockEnabled: null,
    gpuOverclockEnabled: null,
    onPowerSupply: true,
  );
  int loadCount = 0;
  Object? loadError;
  Object? setModeError;
  final requestedModes = <PowerMode>[];
  Future<PowerSnapshot> Function()? onLoad;

  @override
  Future<PowerSnapshot> loadSnapshot() async {
    loadCount++;
    if (onLoad != null) return onLoad!();
    if (loadError != null) throw loadError!;
    return snapshot;
  }

  @override
  Future<void> setPowerMode(PowerMode mode) async {
    requestedModes.add(mode);
    if (setModeError != null) throw setModeError!;
    snapshot = PowerSnapshot(
      currentMode: mode,
      availableModes: snapshot.availableModes,
      powerLimits: snapshot.powerLimits,
      cpuOverclockEnabled: snapshot.cpuOverclockEnabled,
      gpuOverclockEnabled: snapshot.gpuOverclockEnabled,
      onPowerSupply: snapshot.onPowerSupply,
    );
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class FakeBatteryRepository implements BatteryRepository {
  BatterySnapshot snapshot = const BatterySnapshot(
    batteryConservationEnabled: false,
    batteryConservationSupported: true,
    rapidChargingEnabled: false,
    rapidChargingSupported: true,
    batteryPercent: 80,
    batteryCharging: false,
    batteryPowerDrawW: null,
    cycleCounts: null,
    fullCapacityWh: null,
    designCapacityWh: null,
    currentCapacityWh: null,
    batteryTempC: null,
  );
  int loadCount = 0;
  Object? loadError;
  Object? setConservationError;
  Object? setRapidError;
  final conservationRequests = <bool>[];
  final rapidRequests = <bool>[];
  Future<BatterySnapshot> Function()? onLoad;

  @override
  Future<BatterySnapshot> loadSnapshot() async {
    loadCount++;
    if (onLoad != null) return onLoad!();
    if (loadError != null) throw loadError!;
    return snapshot;
  }

  @override
  Future<void> setBatteryConservation(bool enabled) async {
    conservationRequests.add(enabled);
    if (setConservationError != null) throw setConservationError!;
    snapshot = BatterySnapshot(
      batteryConservationEnabled: enabled,
      batteryConservationSupported: snapshot.batteryConservationSupported,
      rapidChargingEnabled: enabled ? false : snapshot.rapidChargingEnabled,
      rapidChargingSupported: snapshot.rapidChargingSupported,
      batteryPercent: snapshot.batteryPercent,
      batteryCharging: snapshot.batteryCharging,
      batteryPowerDrawW: snapshot.batteryPowerDrawW,
      cycleCounts: snapshot.cycleCounts,
      fullCapacityWh: snapshot.fullCapacityWh,
      designCapacityWh: snapshot.designCapacityWh,
      currentCapacityWh: snapshot.currentCapacityWh,
      batteryTempC: snapshot.batteryTempC,
    );
  }

  @override
  Future<void> setRapidCharging(bool enabled) async {
    rapidRequests.add(enabled);
    if (setRapidError != null) throw setRapidError!;
    snapshot = BatterySnapshot(
      batteryConservationEnabled: enabled
          ? false
          : snapshot.batteryConservationEnabled,
      batteryConservationSupported: snapshot.batteryConservationSupported,
      rapidChargingEnabled: enabled,
      rapidChargingSupported: snapshot.rapidChargingSupported,
      batteryPercent: snapshot.batteryPercent,
      batteryCharging: snapshot.batteryCharging,
      batteryPowerDrawW: snapshot.batteryPowerDrawW,
      cycleCounts: snapshot.cycleCounts,
      fullCapacityWh: snapshot.fullCapacityWh,
      designCapacityWh: snapshot.designCapacityWh,
      currentCapacityWh: snapshot.currentCapacityWh,
      batteryTempC: snapshot.batteryTempC,
    );
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class FakeDashboardRepository implements DashboardRepository {
  int loadCount = 0;

  @override
  Future<DashboardSnapshot> loadSnapshot() async {
    loadCount++;
    return DashboardSnapshot.initial();
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

Future<void> _pumpEventQueue() async {
  for (var i = 0; i < 6; i++) {
    await Future<void>.delayed(Duration.zero);
  }
}

void main() {
  group('buildTrayMenuItems', () {
    test('shows only Open and Quit when snapshot is empty', () {
      final items = buildTrayMenuItems(
        snapshot: const TrayQuickActionsSnapshot.empty(),
        onOpen: () {},
        onQuit: () {},
      );
      expect(items.map((item) => item.id), [
        TrayQuickActionIds.open,
        TrayQuickActionIds.quit,
      ]);
      expect(items.any((item) => item.isSeparator), isFalse);
    });

    test('builds Power mode submenu, battery toggles, separator, Open, Quit', () {
      PowerMode? selectedMode;
      bool? conservation;
      bool? rapid;
      final items = buildTrayMenuItems(
        snapshot: const TrayQuickActionsSnapshot(
          currentPowerMode: PowerMode('balanced'),
          availablePowerModes: [
            PowerMode('low-power'),
            PowerMode('balanced'),
            PowerMode('balanced-performance'),
          ],
          onPowerSupply: true,
          isPowerApplying: false,
          batteryConservationSupported: true,
          batteryConservationEnabled: true,
          rapidChargingSupported: true,
          rapidChargingEnabled: false,
          isBatteryApplying: false,
        ),
        onOpen: () {},
        onQuit: () {},
        onSelectPowerMode: (mode) => selectedMode = mode,
        onSetBatteryConservation: (enabled) => conservation = enabled,
        onSetRapidCharging: (enabled) => rapid = enabled,
      );

      expect(items.map((item) => item.id), [
        TrayQuickActionIds.powerModeMenu,
        TrayQuickActionIds.batteryConservation,
        TrayQuickActionIds.rapidCharging,
        TrayQuickActionIds.separator,
        TrayQuickActionIds.open,
        TrayQuickActionIds.quit,
      ]);

      final powerMenu = items[0];
      expect(powerMenu.label, 'Power mode');
      expect(powerMenu.children.length, 3);
      expect(powerMenu.children[0].label, 'Quiet');
      expect(powerMenu.children[0].checked, isFalse);
      expect(powerMenu.children[0].toggleType, TrayMenuToggleType.radio);
      expect(powerMenu.children[1].label, 'Balanced');
      expect(powerMenu.children[1].checked, isTrue);
      // Clicking the already active mode does not trigger a write.
      powerMenu.children[1].onActivate?.call();
      expect(selectedMode, isNull);
      powerMenu.children[0].onActivate?.call();
      expect(selectedMode, const PowerMode('low-power'));

      final conservationItem = items[1];
      expect(conservationItem.toggleType, TrayMenuToggleType.checkmark);
      expect(conservationItem.checked, isTrue);
      conservationItem.onActivate?.call();
      expect(conservation, isFalse);

      final rapidItem = items[2];
      expect(rapidItem.toggleType, TrayMenuToggleType.checkmark);
      expect(rapidItem.checked, isFalse);
      rapidItem.onActivate?.call();
      expect(rapid, isTrue);
    });

    test('leaves radio checkmarks null when current power mode is unknown', () {
      final items = buildTrayMenuItems(
        snapshot: const TrayQuickActionsSnapshot(
          currentPowerMode: null,
          availablePowerModes: [PowerMode('low-power'), PowerMode('balanced')],
          onPowerSupply: true,
          isPowerApplying: false,
          batteryConservationSupported: false,
          batteryConservationEnabled: null,
          rapidChargingSupported: false,
          rapidChargingEnabled: null,
          isBatteryApplying: false,
        ),
        onOpen: () {},
        onQuit: () {},
        onSelectPowerMode: (_) {},
      );

      final powerMenu = items.first;
      expect(powerMenu.children.every((child) => child.checked == null), isTrue);
    });

    test('disables vendor modes on battery and enables them on AC or unknown', () {
      for (final onAc in [false, true, null]) {
        final items = buildTrayMenuItems(
          snapshot: TrayQuickActionsSnapshot(
            currentPowerMode: const PowerMode('balanced'),
            availablePowerModes: const [
              PowerMode('balanced'),
              PowerMode('custom'),
              PowerMode('balanced-performance'),
              PowerMode('max-power'),
            ],
            onPowerSupply: onAc,
            isPowerApplying: false,
            batteryConservationSupported: false,
            batteryConservationEnabled: null,
            rapidChargingSupported: false,
            rapidChargingEnabled: null,
            isBatteryApplying: false,
          ),
          onOpen: () {},
          onQuit: () {},
          onSelectPowerMode: (_) {},
        );
        final children = items.first.children;
        final expectBlocked = onAc == false;
        for (final idx in [1, 2, 3]) {
          expect(children[idx].enabled, !expectBlocked);
          expect(
            children[idx].label.endsWith('(AC required)'),
            expectBlocked,
          );
        }
      }
    });

    test('disables controls while their Bloc is applying a change', () {
      final items = buildTrayMenuItems(
        snapshot: const TrayQuickActionsSnapshot(
          currentPowerMode: PowerMode('balanced'),
          availablePowerModes: [PowerMode('low-power'), PowerMode('balanced')],
          onPowerSupply: true,
          isPowerApplying: true,
          batteryConservationSupported: true,
          batteryConservationEnabled: false,
          rapidChargingSupported: true,
          rapidChargingEnabled: false,
          isBatteryApplying: true,
        ),
        onOpen: () {},
        onQuit: () {},
        onSelectPowerMode: (_) {},
        onSetBatteryConservation: (_) {},
        onSetRapidCharging: (_) {},
      );

      expect(items[0].enabled, isTrue);
      expect(items[0].children.every((child) => !child.enabled), isTrue);
      expect(items[1].enabled, isFalse);
      expect(items[2].enabled, isFalse);
    });
  });

  group('TrayQuickActionsBridge', () {
    test('loads confirmed state while hidden without polling and nudges dashboard on write', () async {
      final powerRepo = FakePowerRepository();
      final batteryRepo = FakeBatteryRepository();
      final dashboardRepo = FakeDashboardRepository();
      final container = ProviderContainer(
        overrides: [
          powerRepositoryProvider.overrideWithValue(powerRepo),
          batteryRepositoryProvider.overrideWithValue(batteryRepo),
          dashboardRepositoryProvider.overrideWithValue(dashboardRepo),
          powerBlocProvider.overrideWith(
            (ref) => PowerBloc(
              repository: powerRepo,
              polling: ref.watch(windowPollingProvider),
              pollInterval: const Duration(milliseconds: 20),
            ),
          ),
          batteryBlocProvider.overrideWith(
            (ref) => BatteryBloc(
              repository: batteryRepo,
              polling: ref.watch(windowPollingProvider),
              pollInterval: const Duration(milliseconds: 20),
            ),
          ),
          dashboardBlocProvider.overrideWith(
            (ref) => DashboardBloc(
              repository: dashboardRepo,
              polling: ref.watch(windowPollingProvider),
            ),
          ),
        ],
      );
      addTearDown(container.dispose);

      container.read(windowVisibleProvider.notifier).setVisible(false);
      final snapshots = <TrayQuickActionsSnapshot>[];
      final failures = <AppSection>[];
      final bridge = TrayQuickActionsBridge(
        container: container,
        onSnapshotChanged: (snapshot) async => snapshots.add(snapshot),
        onActionFailed: (section) async => failures.add(section),
      );
      addTearDown(bridge.dispose);

      bridge.start();
      await _pumpEventQueue();
      expect(powerRepo.loadCount, 1);
      expect(batteryRepo.loadCount, 1);
      expect(snapshots.last.currentPowerMode, const PowerMode('balanced'));
      expect(snapshots.last.batteryConservationEnabled, isFalse);

      // Hidden window must not run periodic polling timers.
      await Future<void>.delayed(const Duration(milliseconds: 60));
      expect(powerRepo.loadCount, 1);
      expect(batteryRepo.loadCount, 1);

      // Make dashboard visible and mounted so the success path nudges it.
      container.read(windowVisibleProvider.notifier).setVisible(true);
      final dashboardSub = container.listen(dashboardBlocProvider, (_, _) {});
      addTearDown(dashboardSub.close);
      await _pumpEventQueue();
      final dashboardLoadsBefore = dashboardRepo.loadCount;

      bridge.selectPowerMode(const PowerMode('low-power'));
      await _pumpEventQueue();
      expect(powerRepo.requestedModes, [const PowerMode('low-power')]);
      expect(snapshots.last.currentPowerMode, const PowerMode('low-power'));
      expect(dashboardRepo.loadCount, greaterThan(dashboardLoadsBefore));

      bridge.setBatteryConservation(true);
      await _pumpEventQueue();
      expect(batteryRepo.conservationRequests, [true]);
      expect(snapshots.last.batteryConservationEnabled, isTrue);

      bridge.setRapidCharging(true);
      await _pumpEventQueue();
      expect(batteryRepo.rapidRequests, [true]);
      expect(snapshots.last.rapidChargingEnabled, isTrue);
      expect(snapshots.last.batteryConservationEnabled, isFalse);
      expect(failures, isEmpty);
    });

    test('opens the relevant page on write failure, not on read failure', () async {
      final powerRepo = FakePowerRepository()
        ..loadError = const AppFailure('temporary read failure');
      final batteryRepo = FakeBatteryRepository();
      final container = ProviderContainer(
        overrides: [
          powerRepositoryProvider.overrideWithValue(powerRepo),
          batteryRepositoryProvider.overrideWithValue(batteryRepo),
        ],
      );
      addTearDown(container.dispose);

      container.read(windowVisibleProvider.notifier).setVisible(false);
      final failures = <AppSection>[];
      final bridge = TrayQuickActionsBridge(
        container: container,
        onSnapshotChanged: (_) async {},
        onActionFailed: (section) async => failures.add(section),
      );
      addTearDown(bridge.dispose);

      bridge.start();
      await _pumpEventQueue();
      expect(failures, isEmpty);

      powerRepo
        ..loadError = null
        ..setModeError = const AppFailure('permission denied');
      await bridge.refreshBeforeShow(0);
      expect(failures, isEmpty);

      bridge.selectPowerMode(const PowerMode('performance'));
      await _pumpEventQueue();
      expect(failures, [AppSection.power]);

      batteryRepo.setConservationError = const AppFailure('write failed');
      bridge.setBatteryConservation(true);
      await _pumpEventQueue();
      expect(failures, [AppSection.power, AppSection.battery]);
    });

    test('refreshBeforeShow detects external changes and handles timeout', () async {
      final powerRepo = FakePowerRepository();
      final batteryRepo = FakeBatteryRepository();
      final container = ProviderContainer(
        overrides: [
          powerRepositoryProvider.overrideWithValue(powerRepo),
          batteryRepositoryProvider.overrideWithValue(batteryRepo),
        ],
      );
      addTearDown(container.dispose);

      container.read(windowVisibleProvider.notifier).setVisible(false);
      final snapshots = <TrayQuickActionsSnapshot>[];
      final bridge = TrayQuickActionsBridge(
        container: container,
        onSnapshotChanged: (snapshot) async => snapshots.add(snapshot),
        onActionFailed: (_) async {},
        refreshTimeout: const Duration(milliseconds: 50),
      );
      addTearDown(bridge.dispose);

      bridge.start();
      await _pumpEventQueue();

      // Unrelated submenu does not trigger a refresh.
      final loadsBefore = powerRepo.loadCount;
      expect(await bridge.refreshBeforeShow(TrayQuickActionIds.open), isFalse);
      expect(powerRepo.loadCount, loadsBefore);

      // No external change returns false.
      expect(await bridge.refreshBeforeShow(0), isFalse);

      // External Fn+Q change returns true and updates the snapshot.
      powerRepo.snapshot = const PowerSnapshot(
        currentMode: PowerMode('performance'),
        availableModes: [PowerMode('balanced'), PowerMode('performance')],
        powerLimits: [],
        cpuOverclockEnabled: null,
        gpuOverclockEnabled: null,
        onPowerSupply: true,
      );
      expect(
        await bridge.refreshBeforeShow(TrayQuickActionIds.powerModeMenu),
        isTrue,
      );
      expect(snapshots.last.currentPowerMode, const PowerMode('performance'));

      // Timeout completes cleanly without throwing.
      final stuck = Completer<PowerSnapshot>();
      powerRepo.onLoad = () => stuck.future;
      expect(await bridge.refreshBeforeShow(0), isFalse);
      stuck.complete(powerRepo.snapshot);
      await _pumpEventQueue();
    });

    test('dispose stops callbacks for later state changes', () async {
      final powerRepo = FakePowerRepository();
      final batteryRepo = FakeBatteryRepository();
      final container = ProviderContainer(
        overrides: [
          powerRepositoryProvider.overrideWithValue(powerRepo),
          batteryRepositoryProvider.overrideWithValue(batteryRepo),
        ],
      );
      addTearDown(container.dispose);

      container.read(windowVisibleProvider.notifier).setVisible(false);
      final snapshots = <TrayQuickActionsSnapshot>[];
      final bridge = TrayQuickActionsBridge(
        container: container,
        onSnapshotChanged: (snapshot) async => snapshots.add(snapshot),
        onActionFailed: (_) async {},
      );

      bridge.start();
      await _pumpEventQueue();
      final countBeforeDispose = snapshots.length;

      bridge.dispose();
      powerRepo.snapshot = const PowerSnapshot(
        currentMode: PowerMode('performance'),
        availableModes: [PowerMode('balanced'), PowerMode('performance')],
        powerLimits: [],
        cpuOverclockEnabled: null,
        gpuOverclockEnabled: null,
        onPowerSupply: true,
      );
      bridge.selectPowerMode(const PowerMode('performance'));
      expect(await bridge.refreshBeforeShow(0), isFalse);
      await _pumpEventQueue();
      expect(snapshots.length, countBeforeDispose);
    });

    test('refreshes immediately when platformProfileChanges fires', () async {
      final sysfs = LegionSysfsService();
      addTearDown(sysfs.close);
      final powerRepo = FakePowerRepository();
      final batteryRepo = FakeBatteryRepository();
      final container = ProviderContainer(
        overrides: [
          legionSysfsServiceProvider.overrideWithValue(sysfs),
          powerRepositoryProvider.overrideWithValue(powerRepo),
          batteryRepositoryProvider.overrideWithValue(batteryRepo),
        ],
      );
      addTearDown(container.dispose);

      container.read(windowVisibleProvider.notifier).setVisible(false);
      final snapshots = <TrayQuickActionsSnapshot>[];
      final bridge = TrayQuickActionsBridge(
        container: container,
        onSnapshotChanged: (snapshot) async => snapshots.add(snapshot),
        onActionFailed: (_) async {},
      );
      addTearDown(bridge.dispose);

      bridge.start();
      await _pumpEventQueue();
      expect(snapshots.last.currentPowerMode, const PowerMode('balanced'));

      powerRepo.snapshot = const PowerSnapshot(
        currentMode: PowerMode('low-power'),
        availableModes: [PowerMode('low-power'), PowerMode('balanced')],
        powerLimits: [],
        cpuOverclockEnabled: null,
        gpuOverclockEnabled: null,
        onPowerSupply: false,
      );
      sysfs.invalidateProfileReadings();
      await _pumpEventQueue();
      expect(snapshots.last.currentPowerMode, const PowerMode('low-power'));
      expect(snapshots.last.onPowerSupply, isFalse);
    });

    test('refreshBeforeShow awaits async onSnapshotChanged before returning', () async {
      final powerRepo = FakePowerRepository();
      final batteryRepo = FakeBatteryRepository();
      final container = ProviderContainer(
        overrides: [
          powerRepositoryProvider.overrideWithValue(powerRepo),
          batteryRepositoryProvider.overrideWithValue(batteryRepo),
        ],
      );
      addTearDown(container.dispose);

      container.read(windowVisibleProvider.notifier).setVisible(false);
      var emitCompleted = false;
      final gate = Completer<void>();
      final bridge = TrayQuickActionsBridge(
        container: container,
        onSnapshotChanged: (snapshot) async {
          if (snapshot.currentPowerMode == const PowerMode('performance')) {
            await gate.future;
            emitCompleted = true;
          }
        },
        onActionFailed: (_) async {},
      );
      addTearDown(bridge.dispose);

      bridge.start();
      await _pumpEventQueue();

      powerRepo.snapshot = const PowerSnapshot(
        currentMode: PowerMode('performance'),
        availableModes: [PowerMode('balanced'), PowerMode('performance')],
        powerLimits: [],
        cpuOverclockEnabled: null,
        gpuOverclockEnabled: null,
        onPowerSupply: true,
      );

      var refreshReturned = false;
      final refreshing = bridge.refreshBeforeShow(0).then((changed) {
        refreshReturned = true;
        return changed;
      });
      await _pumpEventQueue();
      expect(refreshReturned, isFalse);
      expect(emitCompleted, isFalse);

      gate.complete();
      expect(await refreshing, isTrue);
      expect(emitCompleted, isTrue);
    });
  });
}
