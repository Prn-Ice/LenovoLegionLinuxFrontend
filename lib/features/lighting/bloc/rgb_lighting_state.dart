import 'dart:ui' show Color;

import 'package:equatable/equatable.dart';

import '../../../core/models/app_failure.dart';
import '../repository/keyboard_brightness_schedule_store.dart';
import '../repository/keyboard_idle_store.dart';
import '../models/keyboard_layout.dart';
import '../models/rgb_lighting_device.dart';
import '../services/spectrum_effects.dart';

/// Per-key RGB lighting state, driven by native Spectrum HID when available and
/// otherwise by OpenRGB. Separate from the coarse sysfs backlight state.
class RgbLightingState extends Equatable {
  const RgbLightingState({
    this.available = false,
    this.idleMonitorAvailable = false,
    this.idleEnabled = false,
    this.idleTimeout = KeyboardIdleTimeout.oneMinute,
    this.hasPainting = false,
    this.idleOff = false,
    this.device,
    this.activeMode,
    this.brightness = 100,
    this.brightnessScheduleEnabled = false,
    this.brightnessSchedulePeriod,
    this.brightnessScheduleManualOverride = false,
    this.modeColor,
    this.selectedColor = const Color(0xFFD6409F),
    this.keyColors = const [],
    this.isLoading = false,
    this.isApplying = false,
    this.errorMessage,
    this.errorDismissed = false,
    this.nativeAvailable = false,
    this.keyboardLayout = kLegionAnsiLayout,
    this.nativeAvailabilityError,
    this.directColors = const [],
    this.effects = const [],
    this.profileNames = const [],
  });

  static const _unset = Object();

  /// Whether either backend exposes a controllable RGB device.
  final bool available;
  final bool idleMonitorAvailable;
  final bool idleEnabled;
  final KeyboardIdleTimeout idleTimeout;
  final bool hasPainting;
  final bool idleOff;

  String? get idleUnavailableReason {
    if (!idleMonitorAvailable) {
      return 'This desktop does not report idle activity to Legion.';
    }
    if (!available || device?.type.toLowerCase() != 'keyboard') {
      return 'Connect a supported RGB keyboard to use idle lighting.';
    }
    if (!nativeAvailable && !(device?.modes.contains('Direct') ?? false)) {
      return 'This OpenRGB keyboard needs Direct mode to turn off when idle.';
    }
    if (!nativeAvailable && !hasPainting) {
      return 'Apply a color or profile so Legion can restore it after activity.';
    }
    return null;
  }

  /// The keyboard device, or null when unavailable.
  final RgbLightingDevice? device;

  /// The currently applied effect/mode (e.g. `Static`, `Direct`).
  final String? activeMode;

  /// Brightness 0–100; defaults to full.
  final int brightness;

  final bool brightnessScheduleEnabled;
  final KeyboardBrightnessPeriod? brightnessSchedulePeriod;
  final bool brightnessScheduleManualOverride;

  /// The color used to paint keys / tint color-modes.
  final Color selectedColor;

  /// Tint last applied to the active firmware mode.
  final Color? modeColor;

  /// Per-LED colors, indexed like [RgbLightingDevice.leds] (the Direct buffer).
  final List<Color> keyColors;

  final bool isLoading;
  final bool isApplying;
  final AppFailure? errorMessage;

  /// Hides the dialog message while the failure still keeps animations stopped.
  final bool errorDismissed;

  AppFailure? get visibleErrorMessage => errorDismissed ? null : errorMessage;

  /// Whether the native (real-time, hidraw) Spectrum path is available — when
  /// true, per-key writes go direct instead of via the OpenRGB CLI.
  final bool nativeAvailable;

  /// Key positions from the keyboard's profile. OpenRGB uses the app's existing
  /// approximate Legion layout.
  final KeyboardLayout keyboardLayout;

  /// A probe failure is distinct from a missing native device. This lets the
  /// UI avoid suggesting OpenRGB when the native backend needs attention.
  final String? nativeAvailabilityError;

  /// The per-key Direct buffer saved when switching to a non-Direct mode, so
  /// returning to Direct restores the painting instead of a flat fill.
  final List<Color> directColors;

  /// Active software animated effects, each bound to a region of LEDs.
  final List<SpectrumRegionEffect> effects;

  /// Saved profile names in creation order.
  final List<String> profileNames;

  RgbLightingState copyWith({
    bool? available,
    bool? idleMonitorAvailable,
    bool? idleEnabled,
    KeyboardIdleTimeout? idleTimeout,
    bool? hasPainting,
    bool? idleOff,
    Object? device = _unset,
    Object? activeMode = _unset,
    int? brightness,
    bool? brightnessScheduleEnabled,
    Object? brightnessSchedulePeriod = _unset,
    bool? brightnessScheduleManualOverride,
    Color? selectedColor,
    Color? modeColor,
    List<Color>? keyColors,
    bool? isLoading,
    bool? isApplying,
    Object? errorMessage = _unset,
    bool? errorDismissed,
    bool? nativeAvailable,
    KeyboardLayout? keyboardLayout,
    Object? nativeAvailabilityError = _unset,
    List<Color>? directColors,
    List<SpectrumRegionEffect>? effects,
    List<String>? profileNames,
  }) {
    return RgbLightingState(
      available: available ?? this.available,
      idleMonitorAvailable: idleMonitorAvailable ?? this.idleMonitorAvailable,
      idleEnabled: idleEnabled ?? this.idleEnabled,
      idleTimeout: idleTimeout ?? this.idleTimeout,
      hasPainting: hasPainting ?? this.hasPainting,
      idleOff: idleOff ?? this.idleOff,
      device: device == _unset ? this.device : device as RgbLightingDevice?,
      activeMode: activeMode == _unset
          ? this.activeMode
          : activeMode as String?,
      brightness: brightness ?? this.brightness,
      brightnessScheduleEnabled:
          brightnessScheduleEnabled ?? this.brightnessScheduleEnabled,
      brightnessSchedulePeriod: brightnessSchedulePeriod == _unset
          ? this.brightnessSchedulePeriod
          : brightnessSchedulePeriod as KeyboardBrightnessPeriod?,
      brightnessScheduleManualOverride:
          brightnessScheduleManualOverride ??
          this.brightnessScheduleManualOverride,
      selectedColor: selectedColor ?? this.selectedColor,
      modeColor: modeColor ?? this.modeColor,
      keyColors: keyColors ?? this.keyColors,
      isLoading: isLoading ?? this.isLoading,
      isApplying: isApplying ?? this.isApplying,
      errorMessage: errorMessage == _unset
          ? this.errorMessage
          : AppFailure.optional(errorMessage),
      errorDismissed:
          errorDismissed ??
          (errorMessage == _unset ? this.errorDismissed : false),
      nativeAvailable: nativeAvailable ?? this.nativeAvailable,
      keyboardLayout: keyboardLayout ?? this.keyboardLayout,
      nativeAvailabilityError: nativeAvailabilityError == _unset
          ? this.nativeAvailabilityError
          : nativeAvailabilityError as String?,
      directColors: directColors ?? this.directColors,
      effects: effects ?? this.effects,
      profileNames: profileNames ?? this.profileNames,
    );
  }

  @override
  List<Object?> get props => [
    available,
    idleMonitorAvailable,
    idleEnabled,
    idleTimeout,
    hasPainting,
    idleOff,
    device,
    activeMode,
    brightness,
    brightnessScheduleEnabled,
    brightnessSchedulePeriod,
    brightnessScheduleManualOverride,
    selectedColor,
    modeColor,
    keyColors,
    isLoading,
    isApplying,
    errorMessage,
    errorDismissed,
    nativeAvailable,
    keyboardLayout,
    nativeAvailabilityError,
    directColors,
    effects,
    profileNames,
  ];
}
