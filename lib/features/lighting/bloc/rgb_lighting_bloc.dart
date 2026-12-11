import 'dart:async';
import 'dart:ui' show Color;

import 'package:riverbloc/riverbloc.dart';
import 'package:bloc_concurrency/bloc_concurrency.dart';

import '../../../core/models/app_failure.dart';
import '../models/rgb_lighting_device.dart';
import '../models/rgb_lighting_snapshot.dart';
import '../repository/rgb_lighting_repository.dart';
import '../repository/rgb_lighting_store.dart';
import '../services/spectrum_effects.dart';
import '../services/desktop_idle_monitor.dart';
import '../repository/keyboard_brightness_schedule_store.dart';
import '../repository/keyboard_idle_store.dart';
import '../services/spectrum_effect_engine.dart';
import 'rgb_lighting_event.dart';
import 'rgb_lighting_state.dart';

enum _IdleRestore { hardwareLevel, brightness, painting }

/// Owns keyboard edits, saved profiles, and queued backend writes.
class RgbLightingBloc extends Bloc<RgbLightingEvent, RgbLightingState> {
  RgbLightingBloc({
    required this._repository,
    this._store,
    this._effectEngine,
    this._idleMonitor,
    this._idleStore,
    this._brightnessScheduleStore,
    DateTime Function()? now,
    this.brightnessScheduleInterval = const Duration(minutes: 1),
  }) : _now = now ?? DateTime.now,
       super(
         RgbLightingState(
           idleEnabled: _idleStore?.enabled ?? false,
           idleTimeout: _idleStore?.timeout ?? KeyboardIdleTimeout.oneMinute,
           brightnessScheduleEnabled:
               _brightnessScheduleStore?.enabled ?? false,
         ),
       ) {
    // Startup, manual edits and mode-triggered profiles share one write queue.
    on<RgbLightingEvent>(_handleEvent, transformer: sequential());
  }

  Future<void> _handleEvent(
    RgbLightingEvent event,
    Emitter<RgbLightingState> emit,
  ) async {
    if (_closing || _quitting) {
      if (event is RgbLightingQuitting) event.done.complete();
      return;
    }
    try {
      switch (event) {
        case RgbLightingQuitting():
          _stopBrightnessScheduleTimer();
          await _idleMonitor?.stop();
          await _restoreFromIdle(emit);
          _pauseAnimation();
          if (state.nativeAvailable &&
              state.effects.isNotEmpty &&
              state.hasPainting &&
              state.device != null &&
              !state.idleOff) {
            try {
              await _repository.applyLighting(
                state.device!,
                RgbLightingSnapshot(
                  keyColors: state.keyColors,
                  selectedColor: state.selectedColor,
                  modeColor: state.activeMode == 'Direct'
                      ? null
                      : state.modeColor,
                  brightness: state.brightness,
                  activeMode: state.activeMode,
                  effects: const [],
                ),
              );
            } catch (_) {
              // Best-effort restore before window teardown.
            }
          }
          _quitting = true;
          event.done.complete();
        case RgbIdleSettingChanged():
          await _idleMonitor?.stop();
          await _restoreFromIdle(emit);
          await _idleStore?.save(event.enabled, event.timeout);
          emit(
            state.copyWith(
              idleEnabled: event.enabled,
              idleTimeout: event.timeout,
            ),
          );
          await _startIdleWatch();
          return;
        case RgbDesktopIdleChanged():
          if (_idleMonitor?.isIdle == true && state.idleEnabled) {
            await _turnOffForIdle(emit);
          } else {
            await _restoreFromIdle(emit);
          }
          return;
        case RgbErrorDismissed():
          if (identical(state.errorMessage, event.error)) {
            emit(state.copyWith(errorDismissed: true));
          }
          return;
        case RgbAnimationFailed():
          _pauseAnimation();
          emit(
            state.copyWith(
              errorMessage: AppFailure(
                'Keyboard animation stopped. Check the keyboard connection in Lighting, then apply the profile again.',
                details: '${event.error}',
              ),
            ),
          );
        case RgbLightingStarted() || RgbLightingRefreshRequested():
          await _idleMonitor?.stop();
          await _restoreFromIdle(emit);
          await _onStarted(emit);
          if (_closing) return;
          final idleAvailable = await _idleMonitor?.available ?? false;
          if (_closing) return;
          emit(state.copyWith(idleMonitorAvailable: idleAvailable));
          await _startIdleWatch();
        case RgbModeSelected():
          await _onModeSelected(event, emit);
        case RgbColorSelected():
          await _onColorSelected(event, emit);
        case RgbBrightnessChanged():
          await _onBrightnessChanged(event, emit);
        case RgbBrightnessScheduleChanged():
          await _onBrightnessScheduleChanged(event, emit);
        case RgbBrightnessScheduleTicked():
          await _onBrightnessScheduleTicked(emit);
        case RgbKeyPainted():
          await _onKeyPainted(event, emit);
        case RgbKeyErased():
          await _onKeyErased(event, emit);
        case RgbKeyPicked():
          await _onKeyPicked(event, emit);
        case RgbRegionFilled():
          await _onRegionFilled(event, emit);
        case RgbAllKeysFilled():
          await _onAllKeysFilled(event, emit);
        case RgbEffectAssigned():
          await _onEffectAssigned(event, emit);
        case RgbEffectsCleared():
          await _onEffectsCleared(event, emit);
        case RgbScopeEffectCleared():
          await _onScopeEffectCleared(event, emit);
        case RgbProfileSaved():
          await _onProfileSaved(event, emit);
        case RgbProfileLoaded():
          await _onProfileLoaded(event, emit);
        case RgbProfileDeleted():
          await _onProfileDeleted(event, emit);
      }
    } catch (error, trace) {
      if (event is RgbLightingQuitting) event.done.completeError(error, trace);
      if (_closing) return;
      _pauseAnimation();
      emit(
        state.copyWith(
          isApplying: false,
          isLoading: false,
          errorMessage: error,
        ),
      );
    }
  }

  final RgbLightingRepository _repository;
  final RgbLightingStore? _store;
  final SpectrumEffectEngine? _effectEngine;
  final DesktopIdleMonitor? _idleMonitor;
  final KeyboardIdleStore? _idleStore;
  final KeyboardBrightnessScheduleStore? _brightnessScheduleStore;
  final DateTime Function() _now;
  final Duration brightnessScheduleInterval;
  bool _closing = false;
  bool _quitting = false;
  int? _previousHardwareLevel;
  _IdleRestore _idleRestore = _IdleRestore.painting;
  Timer? _brightnessScheduleTimer;
  KeyboardBrightnessPeriod? _lastScheduledPeriod;

  void _stopBrightnessScheduleTimer() {
    _brightnessScheduleTimer?.cancel();
    _brightnessScheduleTimer = null;
  }

  void _startBrightnessScheduleTimer() {
    _stopBrightnessScheduleTimer();
    if (!state.brightnessScheduleEnabled ||
        _closing ||
        _quitting ||
        state.device == null) {
      return;
    }
    _brightnessScheduleTimer = Timer.periodic(brightnessScheduleInterval, (_) {
      if (!_closing && !_quitting) add(const RgbBrightnessScheduleTicked());
    });
  }

  Future<void> _startIdleWatch() async {
    final monitor = _idleMonitor;
    if (monitor == null ||
        monitor.isWatching ||
        !state.idleEnabled ||
        state.idleUnavailableReason != null ||
        _closing) {
      return;
    }
    await monitor.watch(Duration(seconds: state.idleTimeout.seconds), () {
      if (!_closing && !_quitting) add(const RgbDesktopIdleChanged());
    });
  }

  Future<void> _turnOffForIdle(Emitter<RgbLightingState> emit) async {
    if (state.idleOff || state.idleUnavailableReason != null) return;
    _previousHardwareLevel = _repository.readBrightnessBeforeIdle();
    _idleRestore = _previousHardwareLevel == null
        ? _IdleRestore.painting
        : _IdleRestore.hardwareLevel;
    _pauseAnimation();
    emit(state.copyWith(idleOff: true));
    try {
      await _repository.turnOff(state.device!);
    } catch (_) {
      await _restoreFromIdle(emit);
      rethrow;
    }
  }

  Future<void> _restoreFromIdle(Emitter<RgbLightingState> emit) async {
    if (!state.idleOff) return;
    switch (_idleRestore) {
      case _IdleRestore.hardwareLevel:
        _repository.setBrightnessLevel(_previousHardwareLevel!);
      case _IdleRestore.brightness:
        await _repository.setBrightness(
          state.device!,
          state.brightness,
          mode: state.activeMode,
        );
      case _IdleRestore.painting:
        await _repository.applyLighting(
          state.device!,
          _snapshotOf(state),
          restoreBrightness: true,
        );
    }
    _previousHardwareLevel = null;
    emit(state.copyWith(idleOff: false, errorMessage: null));
    _updateAnimation();
  }

  Future<void> prepareToQuit() {
    final done = Completer<void>();
    add(RgbLightingQuitting(done));
    return done.future;
  }

  static const Color _off = Color(0xFF000000);

  void _pauseAnimation() {
    _effectEngine?.configure(base: const [], leds: const [], effects: const []);
  }

  void _updateAnimation() {
    _effectEngine?.configure(
      base: state.keyColors,
      leds: state.device?.leds ?? const [],
      effects:
          state.nativeAvailable &&
              state.activeMode == 'Direct' &&
              !state.idleOff &&
              state.errorMessage == null
          ? state.effects
          : const [],
      onError: (error) {
        if (!_closing && !_quitting) add(RgbAnimationFailed(error));
      },
    );
  }

  RgbLightingSnapshot _snapshotOf(RgbLightingState s) => RgbLightingSnapshot(
    keyColors: s.keyColors,
    selectedColor: s.selectedColor,
    modeColor: s.activeMode == 'Direct' ? null : s.modeColor,
    brightness: s.brightness,
    activeMode: s.activeMode,
    effects: s.effects,
  );

  Future<void> _onStarted(Emitter<RgbLightingState> emit) async {
    _stopBrightnessScheduleTimer();
    _pauseAnimation();
    emit(
      state.copyWith(
        isLoading: true,
        errorMessage: null,
        profileNames: _store?.profileNames() ?? const [],
      ),
    );
    final found = await _repository.discover();
    if (_closing) return;
    final device = found.device;
    final profile = _repository.spectrumProfile;
    final discovered = state.copyWith(
      device: device,
      available: device != null,
      nativeAvailable: profile != null,
      nativeAvailabilityError: found.spectrumError,
      keyboardLayout: found.layout,
      hasPainting: false,
    );
    if (device == null) {
      emit(discovered.copyWith(isLoading: false));
      return;
    }
    emit(discovered);
    final saved = _store?.load();
    final snapshot = saved?.keyColors.length == device.ledCount ? saved : null;
    final savedBrightness =
        snapshot?.brightness ?? (saved == null ? _store?.brightness : null);
    final schedulePeriod = state.brightnessScheduleEnabled
        ? KeyboardBrightnessPeriod.forTime(_now())
        : null;
    if (schedulePeriod != null) {
      _lastScheduledPeriod = schedulePeriod;
    } else {
      _lastScheduledPeriod = null;
    }
    final effectiveBrightness =
        schedulePeriod?.brightnessPercent ?? savedBrightness;
    final initialSnapshot = snapshot != null && effectiveBrightness != null
        ? RgbLightingSnapshot(
            keyColors: snapshot.keyColors,
            selectedColor: snapshot.selectedColor,
            modeColor: snapshot.modeColor,
            brightness: effectiveBrightness,
            activeMode: snapshot.activeMode,
            effects: snapshot.effects,
          )
        : snapshot;
    if (initialSnapshot != null) {
      _validateProfile(device, initialSnapshot);
      await _repository.applyLighting(
        device,
        initialSnapshot,
        restoreBrightness: true,
      );
    } else if (effectiveBrightness != null) {
      await _repository.setBrightness(
        device,
        effectiveBrightness,
        mode: device.activeMode,
      );
    }
    if (schedulePeriod != null) {
      await _store?.saveBrightness(schedulePeriod.brightnessPercent);
    }
    final brightness =
        effectiveBrightness ?? _repository.readInitialBrightnessPercent();
    if (_closing) return;
    emit(
      discovered.copyWith(
        isLoading: false,
        hasPainting: initialSnapshot != null,
        activeMode: initialSnapshot?.activeMode ?? device.activeMode,
        selectedColor: _store?.brushColor ?? initialSnapshot?.selectedColor,
        modeColor: initialSnapshot?.modeColor ?? initialSnapshot?.selectedColor,
        directColors: const [],
        brightness: brightness,
        brightnessSchedulePeriod: schedulePeriod,
        brightnessScheduleManualOverride: false,
        keyColors:
            initialSnapshot?.keyColors ?? List.filled(device.ledCount, _off),
        effects: initialSnapshot?.effects ?? const [],
      ),
    );
    _updateAnimation();
    _startBrightnessScheduleTimer();
  }

  Future<void> _onModeSelected(
    RgbModeSelected event,
    Emitter<RgbLightingState> emit,
  ) async {
    final device = state.device;
    if (device == null) return;
    final mode = event.mode;

    // Remember the Direct painting before leaving it, so Direct can restore it.
    final savedDirect = state.activeMode == 'Direct'
        ? List<Color>.of(state.keyColors)
        : state.directColors;

    final colors = switch (mode) {
      'Direct' when state.directColors.length == device.ledCount =>
        state.directColors,
      'Static' => List<Color>.filled(device.ledCount, state.selectedColor),
      _ => state.keyColors,
    };
    await _applyPainting(
      emit,
      state.copyWith(
        activeMode: mode,
        modeColor: state.selectedColor,
        keyColors: colors,
        directColors: savedDirect,
      ),
    );
  }

  Future<void> _onColorSelected(
    RgbColorSelected event,
    Emitter<RgbLightingState> emit,
  ) async {
    final device = state.device;
    if (state.activeMode == 'Static' && device != null) {
      await _applyPainting(
        emit,
        state.copyWith(
          selectedColor: event.color,
          modeColor: event.color,
          keyColors: List.filled(device.ledCount, event.color),
        ),
      );
      return;
    }
    await _selectBrush(emit, event.color);
  }

  Future<void> _selectBrush(Emitter<RgbLightingState> emit, Color color) async {
    emit(state.copyWith(selectedColor: color));
    await _store?.saveBrush(color);
  }

  Future<void> _onBrightnessChanged(
    RgbBrightnessChanged event,
    Emitter<RgbLightingState> emit,
  ) async {
    final period = state.brightnessSchedulePeriod;
    final manualOverride =
        state.brightnessScheduleEnabled &&
        period != null &&
        event.brightness != period.brightnessPercent;
    await _applyBrightness(
      emit,
      event.brightness,
      manualOverride: manualOverride,
    );
  }

  Future<void> _onBrightnessScheduleChanged(
    RgbBrightnessScheduleChanged event,
    Emitter<RgbLightingState> emit,
  ) async {
    await _brightnessScheduleStore?.save(event.enabled);
    if (_closing) return;
    if (!event.enabled) {
      _stopBrightnessScheduleTimer();
      _lastScheduledPeriod = null;
      emit(
        state.copyWith(
          brightnessScheduleEnabled: false,
          brightnessSchedulePeriod: null,
          brightnessScheduleManualOverride: false,
        ),
      );
      return;
    }
    final period = KeyboardBrightnessPeriod.forTime(_now());
    _lastScheduledPeriod = period;
    emit(
      state.copyWith(
        brightnessScheduleEnabled: true,
        brightnessSchedulePeriod: period,
        brightnessScheduleManualOverride: false,
      ),
    );
    if (state.device != null) {
      await _applyBrightness(
        emit,
        period.brightnessPercent,
        manualOverride: false,
        period: period,
      );
      _startBrightnessScheduleTimer();
    }
  }

  Future<void> _onBrightnessScheduleTicked(
    Emitter<RgbLightingState> emit,
  ) async {
    if (!state.brightnessScheduleEnabled || state.device == null) return;
    final period = KeyboardBrightnessPeriod.forTime(_now());
    if (period == _lastScheduledPeriod) return;
    _lastScheduledPeriod = period;
    await _applyBrightness(
      emit,
      period.brightnessPercent,
      manualOverride: false,
      period: period,
    );
  }

  Future<void> _applyBrightness(
    Emitter<RgbLightingState> emit,
    int brightness, {
    required bool manualOverride,
    KeyboardBrightnessPeriod? period,
  }) async {
    final device = state.device;
    if (device == null) return;
    if (state.idleOff) {
      if (_idleRestore == _IdleRestore.hardwareLevel) {
        _idleRestore = _IdleRestore.brightness;
      }
    } else {
      _pauseAnimation();
      emit(state.copyWith(isApplying: true, errorMessage: null));
      await _repository.setBrightness(
        device,
        brightness,
        mode: state.activeMode,
      );
    }
    if (_closing) return;
    emit(
      state.copyWith(
        brightness: brightness,
        brightnessScheduleManualOverride: manualOverride,
        brightnessSchedulePeriod: period ?? state.brightnessSchedulePeriod,
        isApplying: false,
        errorMessage: null,
      ),
    );
    await _store?.saveBrightness(brightness);
    if (!_closing) _updateAnimation();
  }

  Future<void> _onKeyPainted(
    RgbKeyPainted event,
    Emitter<RgbLightingState> emit,
  ) async {
    final colors = _withLed(event.ledIndex, state.selectedColor);
    if (colors == null) return;
    await _applyPainting(
      emit,
      state.copyWith(activeMode: 'Direct', keyColors: colors),
    );
  }

  Future<void> _onKeyErased(
    RgbKeyErased event,
    Emitter<RgbLightingState> emit,
  ) async {
    final colors = _withLed(event.ledIndex, _off);
    if (colors == null) return;
    await _applyPainting(
      emit,
      state.copyWith(activeMode: 'Direct', keyColors: colors),
    );
  }

  Future<void> _onKeyPicked(
    RgbKeyPicked event,
    Emitter<RgbLightingState> emit,
  ) async {
    final index = event.ledIndex;
    if (index < 0 || index >= state.keyColors.length) return;
    final color = state.keyColors[index];
    if (color == _off) return; // nothing to pick from an unlit key
    await _selectBrush(emit, color);
  }

  Future<void> _onRegionFilled(
    RgbRegionFilled event,
    Emitter<RgbLightingState> emit,
  ) async {
    final device = state.device;
    if (device == null) return;
    final colors = [...state.keyColors];
    for (final index in event.ledIndices) {
      if (index >= 0 && index < colors.length) {
        colors[index] = state.selectedColor;
      }
    }
    await _applyPainting(
      emit,
      state.copyWith(activeMode: 'Direct', keyColors: colors),
    );
  }

  Future<void> _onAllKeysFilled(
    RgbAllKeysFilled event,
    Emitter<RgbLightingState> emit,
  ) async {
    final device = state.device;
    if (device == null) return;
    final colors = List<Color>.filled(device.ledCount, event.color);
    await _applyPainting(
      emit,
      state.copyWith(
        activeMode: 'Direct',
        keyColors: colors,
        selectedColor: event.color,
      ),
    );
  }

  Future<void> _onEffectAssigned(
    RgbEffectAssigned event,
    Emitter<RgbLightingState> emit,
  ) async {
    final updated = [
      for (final effect in state.effects)
        if (effect.label != event.scope) effect,
      SpectrumRegionEffect(
        ledIndices: event.ledIndices,
        effect: event.effect,
        color: state.selectedColor,
        label: event.scope,
      ),
    ];
    await _applyPainting(
      emit,
      state.copyWith(effects: updated, activeMode: 'Direct'),
    );
  }

  Future<void> _onEffectsCleared(
    RgbEffectsCleared event,
    Emitter<RgbLightingState> emit,
  ) async {
    await _applyPainting(
      emit,
      state.copyWith(effects: const [], activeMode: 'Direct'),
    );
  }

  Future<void> _onScopeEffectCleared(
    RgbScopeEffectCleared event,
    Emitter<RgbLightingState> emit,
  ) async {
    final remaining = [
      for (final effect in state.effects)
        if (effect.label != event.scope) effect,
    ];
    if (remaining.length == state.effects.length) return;
    await _applyPainting(
      emit,
      state.copyWith(effects: remaining, activeMode: 'Direct'),
    );
  }

  Future<void> _onProfileSaved(
    RgbProfileSaved event,
    Emitter<RgbLightingState> emit,
  ) async {
    final name = event.name.trim();
    if (name.isEmpty) return;
    if (!state.hasPainting) {
      throw StateError(
        'Apply a color or effect before saving a keyboard profile.',
      );
    }
    await _store?.saveProfile(name, _snapshotOf(state));
    if (_closing) return;
    if (!state.profileNames.contains(name)) {
      emit(state.copyWith(profileNames: [...state.profileNames, name]));
    }
  }

  Future<void> _onProfileLoaded(
    RgbProfileLoaded event,
    Emitter<RgbLightingState> emit,
  ) async {
    try {
      final device = state.device;
      final snapshot = _store?.loadProfile(event.name);
      if (snapshot == null) {
        throw StateError(
          'Saved profile "${event.name}" no longer exists. Choose another profile in Automation or save it again in Lighting.',
        );
      }
      if (device == null || !state.available) {
        throw StateError(
          'No RGB keyboard is available. Open Lighting and reconnect the keyboard backend, then retry.',
        );
      }
      _validateProfile(device, snapshot);
      final effectiveBrightness = state.brightnessScheduleEnabled
          ? state.brightness
          : snapshot.brightness;
      await _applyPainting(
        emit,
        state.copyWith(
          keyColors: snapshot.keyColors,
          directColors: snapshot.keyColors,
          selectedColor: snapshot.selectedColor,
          modeColor: snapshot.modeColor ?? snapshot.selectedColor,
          brightness: effectiveBrightness,
          activeMode: snapshot.activeMode ?? 'Direct',
          effects: snapshot.effects,
        ),
        restoreBrightness: true,
      );
    } catch (error) {
      if (_closing) return;
      _pauseAnimation();
      emit(
        state.copyWith(
          isApplying: false,
          errorMessage: AppFailure.from(
            error,
            message:
                'Could not apply keyboard profile "${event.name}". The keyboard may be partly updated. Check the profile in Lighting, then retry from Automation.',
          ),
        ),
      );
    }
  }

  void _validateProfile(
    RgbLightingDevice device,
    RgbLightingSnapshot snapshot,
  ) {
    if (snapshot.keyColors.length != device.ledCount) {
      throw StateError(
        'This profile was saved for a different keyboard. Save a new profile in Lighting.',
      );
    }
    final mode = snapshot.activeMode ?? 'Direct';
    if (!device.modes.contains(mode)) {
      throw StateError(
        'The keyboard backend does not support the saved "$mode" effect.',
      );
    }
    if (mode == 'Direct' &&
        snapshot.effects.isNotEmpty &&
        (_repository.spectrumProfile == null || _effectEngine == null)) {
      throw StateError(
        'This profile needs the native Spectrum animation backend.',
      );
    }
  }

  Future<void> _onProfileDeleted(
    RgbProfileDeleted event,
    Emitter<RgbLightingState> emit,
  ) async {
    await _store?.deleteProfile(event.name);
    if (_closing) return;
    emit(
      state.copyWith(
        profileNames: state.profileNames
            .where((name) => name != event.name)
            .toList(),
      ),
    );
  }

  /// A copy of the key buffer with [ledIndex] set to [color], or null if the
  /// device is missing or the index is out of range.
  List<Color>? _withLed(int ledIndex, Color color) {
    if (state.device == null) return null;
    if (ledIndex < 0 || ledIndex >= state.keyColors.length) return null;
    final colors = [...state.keyColors];
    colors[ledIndex] = color;
    return colors;
  }

  Future<void> _applyPainting(
    Emitter<RgbLightingState> emit,
    RgbLightingState next, {
    bool restoreBrightness = false,
  }) async {
    final device = state.device;
    if (device == null) return;
    final snapshot = _snapshotOf(next);
    if (state.idleOff) {
      _idleRestore = _IdleRestore.painting;
    } else {
      _pauseAnimation();
      emit(state.copyWith(isApplying: true, errorMessage: null));
      await _repository.applyLighting(
        device,
        snapshot,
        restoreBrightness: restoreBrightness,
      );
    }
    if (_closing) return;
    emit(
      next.copyWith(hasPainting: true, isApplying: false, errorMessage: null),
    );
    _updateAnimation();
    await _store?.save(snapshot);
    await _startIdleWatch();
  }

  @override
  Future<void> close() async {
    _stopBrightnessScheduleTimer();
    if (!_quitting && (_idleMonitor?.isWatching == true || state.idleOff)) {
      await prepareToQuit();
    }
    _closing = true;
    _pauseAnimation();
    return super.close();
  }
}
