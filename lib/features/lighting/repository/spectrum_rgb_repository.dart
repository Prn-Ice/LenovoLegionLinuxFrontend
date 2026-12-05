import 'dart:ui' show Color;

import '../models/keyboard_layout.dart';
import '../models/spectrum_keyboard_profile.dart';
import '../services/spectrum_hid_service.dart';
import '../services/spectrum_protocol.dart';

/// Maps a 0–100 brightness percentage to the device's 0–9 range.
int spectrumBrightnessLevel(int percent) =>
    kSpectrumC987Profile.calibration.brightnessLevel(percent);

/// Builds raw [SpectrumLed]s from per-LED [colors] aligned to [ledNames]
/// without Direct-mode power capping. Used for firmware `Static` (`0xCB`/`0x0B`)
/// profiles.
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

/// Builds Direct-mode [SpectrumLed]s from per-LED [colors] aligned to
/// [ledNames], capping per-LED RGB sums to [SpectrumCalibration.maxLedSum].
List<SpectrumLed> spectrumLedsFor(
  List<String> ledNames,
  List<Color> colors, {
  required SpectrumKeyboardProfile profile,
}) {
  final calibration = profile.calibration;
  final result = <SpectrumLed>[];
  final count = ledNames.length < colors.length
      ? ledNames.length
      : colors.length;
  for (var i = 0; i < count; i++) {
    final value = profile.ledValues[ledNames[i]];
    if (value == null) continue;
    final color = colors[i];
    final (r, g, b) = capPowerRgb(
      (color.r * 255.0).round(),
      (color.g * 255.0).round(),
      (color.b * 255.0).round(),
      maxLedSum: calibration.maxLedSum,
    );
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

  SpectrumKeyboardProfile? get keyboardProfile => _service.keyboardProfile;

  /// True when the Spectrum keyboard's hidraw node is present.
  bool get isAvailable =>
      keyboardProfile != null && _service.findHidrawPath() != null;

  /// Writes static per-key [colors] to the firmware `Static` (`0x0B`) profile
  /// when they fit in one `0xCB` report; falls back to Direct mode (`0xA1`)
  /// when the layout has too many color groups.
  bool paintStatic(List<String> ledNames, List<Color> colors) {
    final profile = keyboardProfile;
    if (profile == null) return false;
    final rawLeds = spectrumRawLedsFor(ledNames, colors, profile: profile);
    if (rawLeds.isEmpty) return false;
    final groups = spectrumStaticGroups(rawLeds);
    if (spectrumProfilePacket(profile: 1, groups: groups) != null) {
      return _service.sendProfileGroups(groups);
    }
    return paintDirect(ledNames, colors);
  }

  /// Streams one Direct-mode (`0xA1`) frame with per-LED power capping.
  bool paintDirect(List<String> ledNames, List<Color> colors) {
    final profile = keyboardProfile;
    if (profile == null) return false;
    final leds = spectrumLedsFor(ledNames, colors, profile: profile);
    if (leds.isEmpty) return false;
    return _service.sendDirectFrame(leds);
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
    return _service.sendProfileGroups([group]);
  }

  int? readBrightnessLevel() => _service.readBrightnessLevel();

  int? readBrightnessPercent() {
    final profile = keyboardProfile;
    if (profile == null) return null;
    final level = readBrightnessLevel();
    return level == null ? null : profile.calibration.brightnessPercent(level);
  }

  bool setBrightnessLevel(int level) => _service.setBrightness(level);

  /// Sets brightness as a 0–100 percentage (`0–9` on `048d:c987`).
  bool setBrightness(int percent) {
    final profile = keyboardProfile;
    if (profile == null) return false;
    return setBrightnessLevel(profile.calibration.brightnessLevel(percent));
  }

  /// Exits Direct mode back to the controller's hardware profile when active.
  bool restoreHardwareMode() =>
      !_service.isDirectModeActive || _service.restoreHardwareMode();

  void dispose() => _service.close();
}
