import 'dart:async';

import 'package:equatable/equatable.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show ProviderListenable;

import '../../../core/providers/system_services_provider.dart';
import '../../battery/bloc/battery_event.dart';
import '../../battery/bloc/battery_state.dart';
import '../../battery/providers/battery_provider.dart';
import '../../dashboard/bloc/dashboard_event.dart';
import '../../dashboard/providers/dashboard_provider.dart';
import '../../navigation/models/app_section.dart';
import '../../power/bloc/power_event.dart';
import '../../power/bloc/power_state.dart';
import '../../power/models/power_mode.dart';
import '../../power/providers/power_provider.dart';
import 'tray_menu.dart';

/// Confirmed hardware state rendered in the desktop tray menu.
class TrayQuickActionsSnapshot extends Equatable {
  const TrayQuickActionsSnapshot({
    required this.currentPowerMode,
    required this.availablePowerModes,
    required this.onPowerSupply,
    required this.isPowerApplying,
    required this.batteryConservationSupported,
    required this.batteryConservationEnabled,
    required this.rapidChargingSupported,
    required this.rapidChargingEnabled,
    required this.isBatteryApplying,
  });

  const TrayQuickActionsSnapshot.empty()
    : currentPowerMode = null,
      availablePowerModes = const [],
      onPowerSupply = null,
      isPowerApplying = false,
      batteryConservationSupported = false,
      batteryConservationEnabled = null,
      rapidChargingSupported = false,
      rapidChargingEnabled = null,
      isBatteryApplying = false;

  factory TrayQuickActionsSnapshot.fromStates({
    required PowerState power,
    required BatteryState battery,
  }) => TrayQuickActionsSnapshot(
    currentPowerMode: power.currentMode,
    availablePowerModes: List.unmodifiable(power.availableModes),
    onPowerSupply: power.onPowerSupply,
    isPowerApplying: power.isApplying,
    batteryConservationSupported: battery.batteryConservationSupported,
    batteryConservationEnabled: battery.batteryConservationEnabled,
    rapidChargingSupported: battery.rapidChargingSupported,
    rapidChargingEnabled: battery.rapidChargingEnabled,
    isBatteryApplying: battery.isApplying,
  );

  final PowerMode? currentPowerMode;
  final List<PowerMode> availablePowerModes;
  final bool? onPowerSupply;
  final bool isPowerApplying;
  final bool batteryConservationSupported;
  final bool? batteryConservationEnabled;
  final bool rapidChargingSupported;
  final bool? rapidChargingEnabled;
  final bool isBatteryApplying;

  @override
  List<Object?> get props => [
    currentPowerMode,
    availablePowerModes,
    onPowerSupply,
    isPowerApplying,
    batteryConservationSupported,
    batteryConservationEnabled,
    rapidChargingSupported,
    rapidChargingEnabled,
    isBatteryApplying,
  ];
}

abstract final class TrayQuickActionIds {
  static const open = 1;
  static const quit = 2;
  static const powerModeMenu = 10;
  static const batteryConservation = 20;
  static const rapidCharging = 21;
  static const separator = 30;
  static const powerModeBase = 100;
}

/// Builds the tray menu from confirmed [snapshot] values. Quick actions are
/// omitted when the app has no matching hardware choices or controls.
List<TrayMenuItem> buildTrayMenuItems({
  required TrayQuickActionsSnapshot snapshot,
  required VoidCallback onOpen,
  required VoidCallback onQuit,
  void Function(PowerMode mode)? onSelectPowerMode,
  void Function(bool enabled)? onSetBatteryConservation,
  void Function(bool enabled)? onSetRapidCharging,
}) {
  final quickItems = <TrayMenuItem>[];

  if (snapshot.availablePowerModes.isNotEmpty) {
    final modeItems = <TrayMenuItem>[];
    for (var i = 0; i < snapshot.availablePowerModes.length; i++) {
      final mode = snapshot.availablePowerModes[i];
      final acBlocked = mode.isVendorMode && snapshot.onPowerSupply == false;
      final isCurrent = snapshot.currentPowerMode == mode;
      modeItems.add(
        TrayMenuItem(
          id: TrayQuickActionIds.powerModeBase + i,
          label: acBlocked ? '${mode.label} (AC required)' : mode.label,
          enabled:
              !snapshot.isPowerApplying &&
              !acBlocked &&
              onSelectPowerMode != null,
          toggleType: TrayMenuToggleType.radio,
          checked: snapshot.currentPowerMode == null ? null : isCurrent,
          onActivate: isCurrent ? null : () => onSelectPowerMode?.call(mode),
        ),
      );
    }
    quickItems.add(
      TrayMenuItem(
        id: TrayQuickActionIds.powerModeMenu,
        label: 'Power mode',
        enabled: true,
        children: modeItems,
      ),
    );
  }

  if (snapshot.batteryConservationSupported) {
    final current = snapshot.batteryConservationEnabled;
    quickItems.add(
      TrayMenuItem(
        id: TrayQuickActionIds.batteryConservation,
        label: 'Battery conservation',
        enabled:
            !snapshot.isBatteryApplying &&
            current != null &&
            onSetBatteryConservation != null,
        toggleType: TrayMenuToggleType.checkmark,
        checked: current,
        onActivate: current == null
            ? null
            : () => onSetBatteryConservation?.call(!current),
      ),
    );
  }

  if (snapshot.rapidChargingSupported) {
    final current = snapshot.rapidChargingEnabled;
    quickItems.add(
      TrayMenuItem(
        id: TrayQuickActionIds.rapidCharging,
        label: 'Rapid charging',
        enabled:
            !snapshot.isBatteryApplying &&
            current != null &&
            onSetRapidCharging != null,
        toggleType: TrayMenuToggleType.checkmark,
        checked: current,
        onActivate: current == null
            ? null
            : () => onSetRapidCharging?.call(!current),
      ),
    );
  }

  return [
    ...quickItems,
    if (quickItems.isNotEmpty)
      const TrayMenuItem.separator(id: TrayQuickActionIds.separator),
    TrayMenuItem(
      id: TrayQuickActionIds.open,
      label: 'Open',
      enabled: true,
      onActivate: onOpen,
    ),
    TrayMenuItem(
      id: TrayQuickActionIds.quit,
      label: 'Quit',
      enabled: true,
      onActivate: onQuit,
    ),
  ];
}

/// Connects [powerBlocProvider] and [batteryBlocProvider] to the desktop tray.
/// Keeping these listeners alive lets the menu reflect confirmed state and
/// refresh on `AboutToShow`; their `windowPollingProvider` timers stay paused
/// while the window is hidden.
class TrayQuickActionsBridge {
  TrayQuickActionsBridge({
    required this._container,
    required this._onSnapshotChanged,
    required this._onActionFailed,
    this._refreshTimeout = const Duration(milliseconds: 1200),
  });

  final ProviderContainer _container;
  final Future<void> Function(TrayQuickActionsSnapshot snapshot)
  _onSnapshotChanged;
  final Future<void> Function(AppSection section) _onActionFailed;
  final Duration _refreshTimeout;

  ProviderSubscription<PowerState>? _powerSubscription;
  ProviderSubscription<BatteryState>? _batterySubscription;
  StreamSubscription<void>? _profileSubscription;
  TrayQuickActionsSnapshot _lastSnapshot =
      const TrayQuickActionsSnapshot.empty();
  Future<void> _updateChain = Future<void>.value();
  bool _pendingPowerAction = false;
  bool _pendingBatteryAction = false;
  bool _started = false;
  bool _disposed = false;

  void start() {
    if (_started || _disposed) return;
    _started = true;

    _powerSubscription = _container.listen<PowerState>(
      powerBlocProvider,
      (_, next) => _handlePowerChanged(next),
    );
    _batterySubscription = _container.listen<BatteryState>(
      batteryBlocProvider,
      (_, next) => _handleBatteryChanged(next),
    );
    _profileSubscription = _container
        .read(legionSysfsServiceProvider)
        .platformProfileChanges
        .listen((_) => _handleProfileChanged());

    final power = _container.read(powerBlocProvider);
    final battery = _container.read(batteryBlocProvider);
    unawaited(
      _publishSnapshot(
        TrayQuickActionsSnapshot.fromStates(power: power, battery: battery),
      ),
    );

    if (!power.hasLoaded && !power.isLoading && !power.isApplying) {
      _container.read(powerBlocProvider.bloc).add(const PowerRefreshRequested());
    }
    if (!battery.hasLoaded && !battery.isLoading && !battery.isApplying) {
      _container
          .read(batteryBlocProvider.bloc)
          .add(const BatteryRefreshRequested());
    }
  }

  void selectPowerMode(PowerMode mode) {
    if (_disposed || !_started) return;
    final state = _container.read(powerBlocProvider);
    if (state.isApplying || state.currentMode == mode) return;
    _pendingPowerAction = true;
    _container.read(powerBlocProvider.bloc).add(PowerModeSetRequested(mode));
  }

  void setBatteryConservation(bool enabled) {
    if (_disposed || !_started) return;
    final state = _container.read(batteryBlocProvider);
    if (!state.batteryConservationSupported ||
        state.isApplying ||
        state.batteryConservationEnabled == enabled) {
      return;
    }
    _pendingBatteryAction = true;
    _container
        .read(batteryBlocProvider.bloc)
        .add(BatteryConservationSetRequested(enabled));
  }

  void setRapidCharging(bool enabled) {
    if (_disposed || !_started) return;
    final state = _container.read(batteryBlocProvider);
    if (!state.rapidChargingSupported ||
        state.isApplying ||
        state.rapidChargingEnabled == enabled) {
      return;
    }
    _pendingBatteryAction = true;
    _container
        .read(batteryBlocProvider.bloc)
        .add(RapidChargingSetRequested(enabled));
  }

  /// Refreshes power and battery state when the desktop opens the root menu or
  /// the Power mode submenu. Returns true if the menu snapshot changed.
  Future<bool> refreshBeforeShow(int menuId) async {
    if (_disposed || !_started) return false;
    if (menuId != 0 && menuId != TrayQuickActionIds.powerModeMenu) {
      return false;
    }

    final before = _lastSnapshot;
    final power = _container.read(powerBlocProvider);
    final battery = _container.read(batteryBlocProvider);

    final waits = <Future<void>>[];
    if (!power.isApplying) {
      final initialLoading = power.isLoading;
      if (!initialLoading) {
        _container
            .read(powerBlocProvider.bloc)
            .add(const PowerRefreshRequested());
      }
      waits.add(
        _waitForRefresh(
          provider: powerBlocProvider,
          initialLoading: initialLoading,
          isLoading: (state) => state.isLoading,
        ),
      );
    }
    if (!battery.isApplying) {
      final initialLoading = battery.isLoading;
      if (!initialLoading) {
        _container
            .read(batteryBlocProvider.bloc)
            .add(const BatteryRefreshRequested());
      }
      waits.add(
        _waitForRefresh(
          provider: batteryBlocProvider,
          initialLoading: initialLoading,
          isLoading: (state) => state.isLoading,
        ),
      );
    }

    if (waits.isNotEmpty) {
      await Future.wait(waits).timeout(_refreshTimeout, onTimeout: () => []);
    }
    if (_disposed) return false;

    final after = TrayQuickActionsSnapshot.fromStates(
      power: _container.read(powerBlocProvider),
      battery: _container.read(batteryBlocProvider),
    );
    await _publishSnapshot(after);
    return after != before;
  }

  Future<void> _waitForRefresh<T>({
    required ProviderListenable<T> provider,
    required bool initialLoading,
    required bool Function(T state) isLoading,
  }) async {
    final completer = Completer<void>();
    var sawLoading = initialLoading;
    final subscription = _container.listen<T>(provider, (_, next) {
      if (completer.isCompleted) return;
      if (isLoading(next)) {
        sawLoading = true;
      } else if (sawLoading) {
        completer.complete();
      }
    });
    try {
      await completer.future.timeout(_refreshTimeout, onTimeout: () {});
    } finally {
      subscription.close();
    }
  }

  void _handleProfileChanged() {
    if (_disposed || !_started) return;
    final power = _container.read(powerBlocProvider);
    if (!power.isLoading && !power.isApplying) {
      _container.read(powerBlocProvider.bloc).add(const PowerRefreshRequested());
    }
  }

  void _handlePowerChanged(PowerState next) {
    if (_disposed) return;
    if (_pendingPowerAction && !next.isApplying) {
      _pendingPowerAction = false;
      if (next.errorMessage != null) {
        unawaited(_onActionFailed(AppSection.power));
      } else if (_container.read(dashboardBlocProvider.exists)) {
        _container.read(dashboardBlocProvider.bloc).add(const DashboardTicked());
      }
    }
    unawaited(
      _publishSnapshot(
        TrayQuickActionsSnapshot.fromStates(
          power: next,
          battery: _container.read(batteryBlocProvider),
        ),
      ),
    );
  }

  void _handleBatteryChanged(BatteryState next) {
    if (_disposed) return;
    if (_pendingBatteryAction && !next.isApplying) {
      _pendingBatteryAction = false;
      if (next.errorMessage != null) {
        unawaited(_onActionFailed(AppSection.battery));
      }
    }
    unawaited(
      _publishSnapshot(
        TrayQuickActionsSnapshot.fromStates(
          power: _container.read(powerBlocProvider),
          battery: next,
        ),
      ),
    );
  }

  Future<void> _publishSnapshot(TrayQuickActionsSnapshot snapshot) {
    if (_disposed || snapshot == _lastSnapshot) return _updateChain;
    _lastSnapshot = snapshot;
    _updateChain = _updateChain
        .then(
          (_) => _disposed
              ? Future<void>.value()
              : _onSnapshotChanged(snapshot),
        )
        .catchError((Object _) {});
    return _updateChain;
  }

  void dispose() {
    if (_disposed) return;
    _disposed = true;
    _powerSubscription?.close();
    _batterySubscription?.close();
    unawaited(_profileSubscription?.cancel());
    _powerSubscription = null;
    _batterySubscription = null;
    _profileSubscription = null;
  }
}
