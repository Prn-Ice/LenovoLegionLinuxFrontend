import 'dart:ui' show Color;

import '../models/keyboard_layout.dart';
import '../models/spectrum_keyboard_profile.dart';
import '../services/spectrum_hid_service.dart';
import '../services/spectrum_protocol.dart';

/// Maps a 0–100 brightness percentage to the device's 0–9 range.
int spectrumBrightnessLevel(int percent) =>
    kSpectrumC987Profile.calibration.brightnessLevel(percent);

/// Dim output needs slightly more green than full brightness to stay neutral in
/// Direct (`0xA1`) mode. Hardware measurements found 0.94 neutral at levels
/// 0–3 and 0.88 at level 9.
double spectrumGreenGainForBrightness(int percent) =>
    kSpectrumC987Profile.calibration.greenGainForBrightness(percent);

/// Builds raw [SpectrumLed]s from per-LED [colors] aligned to [ledNames]
/// without Direct-mode white balance or power capping. Used for firmware
/// `Static` (`0xCB`/`0x0B`) profiles.
List<SpectrumLed> spectrumRawLedsFor(
  List<String> ledNames,
  List<Color> colors, {
  required SpectrumKeyboardProfile profile,
}) {
  final result = <SpectrumLed>[];
  final count = ledNames.length < colors.length
      ? ledNames.length
      : colors.length;
  for (var i = 0; i < count; i++) {
    final value = profile.ledValues[ledNames[i]];
    if (value == null) continue;
    final color = colors[i];
    result.add(
      SpectrumLed(
        value,
        (color.r * 255.0).round(),
        (color.g * 255.0).round(),
        (color.b * 255.0).round(),
      ),
    );
  }
  return result;
}

/// Builds calibrated Direct-mode [SpectrumLed]s from per-LED [colors] aligned
/// to [ledNames] (`RgbLightingDevice.leds` order). Unknown names are skipped.
List<SpectrumLed> spectrumLedsFor(
  List<String> ledNames,
  List<Color> colors, {
  required SpectrumKeyboardProfile profile,
  int brightness = 100,
  int? brightnessLevel,
}) {
  final calibration = profile.calibration;
  final greenGain = brightnessLevel != null
      ? calibration.greenGainForLevel(brightnessLevel)
      : calibration.greenGainForBrightness(brightness);
  final result = <SpectrumLed>[];
  final count = ledNames.length < colors.length
      ? ledNames.length
      : colors.length;
  for (var i = 0; i < count; i++) {
    final value = profile.ledValues[ledNames[i]];
    if (value == null) continue;
    final color = colors[i];
    final (wr, wg, wb) = whiteBalanceRgb(
      (color.r * 255.0).round(),
      (color.g * 255.0).round(),
      (color.b * 255.0).round(),
      greenGain: greenGain,
    );
    final (r, g, b) = capPowerRgb(wr, wg, wb, maxLedSum: calibration.maxLedSum);
    result.add(SpectrumLed(value, r, g, b));
  }
  return result;
}

/// Controls Legion Spectrum keyboards over native HID (`hidraw`). Static
/// layouts and built-in animations run on the controller's calibrated firmware
/// profile (`0xCB`); software animations stream Direct frames (`0xA1`). The
/// caller keeps OpenRGB from claiming the device simultaneously.
class SpectrumRgbRepository {
  SpectrumRgbRepository({SpectrumHidService? service})
    : _service = service ?? SpectrumHidService();

  final SpectrumHidService _service;
  int _brightness = 100;
  int? _hardwareBrightnessLevel;
  bool _usingDirect = false;
  ({List<String> ledNames, List<Color> colors})? _lastDirectFrame;

  SpectrumKeyboardProfile? get keyboardProfile => _service.keyboardProfile;

  /// True when the Spectrum keyboard's hidraw node is present.
  bool get isAvailable =>
      keyboardProfile != null && _service.findHidrawPath() != null;

  /// Writes static per-key [colors] to the firmware `Static` (`0x0B`) profile
  /// when they fit in one `0xCB` report; falls back to calibrated Direct mode
  /// (`0xA1`) when the layout has too many color groups.
  bool paintStatic(List<String> ledNames, List<Color> colors) {
    final profile = keyboardProfile;
    if (profile == null) return false;
    final rawLeds = spectrumRawLedsFor(ledNames, colors, profile: profile);
    if (rawLeds.isEmpty) return false;
    final groups = spectrumStaticGroups(rawLeds);
    if (spectrumProfilePacket(profile: 1, groups: groups) != null) {
      if (!_service.sendProfileGroups(groups)) return false;
      _lastDirectFrame = null;
      _usingDirect = false;
      return true;
    }
    return paintDirect(ledNames, colors);
  }

  /// Streams one Direct-mode (`0xA1`) frame calibrated to the keyboard's
  /// hardware brightness level.
  bool paintDirect(List<String> ledNames, List<Color> colors) {
    final profile = keyboardProfile;
    if (profile == null) return false;
    if (!_usingDirect || _hardwareBrightnessLevel == null) {
      _hardwareBrightnessLevel =
          _service.readBrightnessLevel() ?? _hardwareBrightnessLevel;
    }
    final level =
        _hardwareBrightnessLevel ??
        profile.calibration.brightnessLevel(_brightness);
    final leds = spectrumLedsFor(
      ledNames,
      colors,
      profile: profile,
      brightnessLevel: level,
    );
    if (leds.isEmpty) return false;
    if (!_service.sendDirectFrame(leds)) return false;
    _lastDirectFrame = (ledNames: List.of(ledNames), colors: List.of(colors));
    _usingDirect = true;
    return true;
  }

  /// Applies a built-in whole-keyboard firmware [effect] over `0xCB`.
  bool applyFirmwareEffect(
    SpectrumHardwareEffect effect, {
    required List<String> ledNames,
    Color? color,
  }) {
    final profile = keyboardProfile;
    if (profile == null) return false;
    final ledNumbers = <int>[];
    for (final name in ledNames) {
      if (effect.keyboardKeysOnly && kNeonLeds.contains(name)) continue;
      final value = profile.ledValues[name];
      if (value != null) ledNumbers.add(value);
    }
    if (ledNumbers.isEmpty) return false;
    final spectrumColor = color == null
        ? null
        : SpectrumColor(
            (color.r * 255.0).round(),
            (color.g * 255.0).round(),
            (color.b * 255.0).round(),
          );
    final group = spectrumFirmwareEffectGroup(
      effect,
      ledNumbers: ledNumbers,
      color: spectrumColor,
    );
    if (!_service.sendProfileGroups([group])) return false;
    _lastDirectFrame = null;
    _usingDirect = false;
    return true;
  }

  int? readBrightnessLevel() {
    final level = _service.readBrightnessLevel();
    if (level != null) _hardwareBrightnessLevel = level;
    return level;
  }

  int? readBrightnessPercent() {
    final profile = keyboardProfile;
    if (profile == null) return null;
    final level = readBrightnessLevel();
    return level == null ? null : profile.calibration.brightnessPercent(level);
  }

  bool setBrightnessLevel(int level) {
    if (!_service.setBrightness(level)) return false;
    _hardwareBrightnessLevel = level;
    return true;
  }

  /// Sets brightness as a 0–100 percentage. Repaints only when Direct mode is
  /// active so firmware modes keep running without interruption.
  bool setBrightness(int percent) {
    final profile = keyboardProfile;
    if (profile == null) return false;
    final brightness = percent.clamp(0, 100);
    final level = profile.calibration.brightnessLevel(brightness);
    if (!setBrightnessLevel(level)) return false;
    _brightness = brightness;
    final frame = _lastDirectFrame;
    return !_usingDirect ||
        frame == null ||
        paintDirect(frame.ledNames, frame.colors);
  }

  /// Exits Direct mode back to the controller's hardware profile when active.
  bool restoreHardwareMode() {
    if (!_service.isDirectModeActive && !_usingDirect) return true;
    final ok = _service.restoreHardwareMode();
    if (ok) {
      _usingDirect = false;
      _lastDirectFrame = null;
    }
    return ok;
  }

  void dispose() => _service.close();
}
