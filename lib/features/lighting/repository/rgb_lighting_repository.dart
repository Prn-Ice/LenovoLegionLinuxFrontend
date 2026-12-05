import 'dart:ui' show Color;

import '../models/keyboard_layout.dart';
import '../models/rgb_lighting_device.dart';
import '../models/rgb_lighting_snapshot.dart';
import '../models/spectrum_keyboard_profile.dart';
import '../services/openrgb_cli_service.dart';
import '../services/spectrum_protocol.dart';
import 'spectrum_rgb_repository.dart';

/// Selects a keyboard backend and reports a failed hardware write to the caller.
class RgbLightingRepository {
  RgbLightingRepository({
    required this._openRgb,
    this._spectrum,
    this._readProductName,
  });

  final OpenRgbCliService _openRgb;
  final SpectrumRgbRepository? _spectrum;
  final Future<String?> Function()? _readProductName;
  SpectrumRgbRepository? _activeSpectrum;

  SpectrumKeyboardProfile? get spectrumProfile =>
      _activeSpectrum?.keyboardProfile;

  Future<
    ({RgbLightingDevice? device, String? spectrumError, KeyboardLayout layout})
  >
  discover() async {
    String? spectrumError;
    SpectrumRgbRepository? spectrum;
    try {
      if (_spectrum?.isAvailable == true) spectrum = _spectrum;
    } catch (error) {
      spectrumError = '$error';
    }
    RgbLightingDevice? device;
    try {
      device = await _openRgb.loadKeyboard();
    } catch (_) {
      if (spectrum == null) rethrow;
    }
    _activeSpectrum = spectrum;
    final profile = spectrum?.keyboardProfile;
    final builtInKeyboard =
        (device == null && profile != null) ||
        device?.name == 'Lenovo Legion 7S Gen 8';
    if (profile != null && device == null) {
      device = RgbLightingDevice(
        index: 0,
        name: 'Legion Keyboard',
        type: 'Keyboard',
        modes: const ['Direct', 'Static', ...kSpectrumFirmwareEffectModes],
        activeMode: 'Direct',
        leds: profile.ledValues.keys.toList(),
      );
    }
    // The Slim 7 16APH8 (82Y4) has keyboard LEDs only. Its controller map
    // includes ten chassis addresses shared with other Legion models.
    final keysOnly =
        builtInKeyboard && await _readProductName?.call() == '82Y4';
    final layout = profile?.layout ?? kLegionAnsiLayout;
    return (
      device: device,
      spectrumError: spectrumError,
      layout: layout.withAvailableNeonLeds(
        keysOnly ? const [] : device?.leds ?? const [],
      ),
    );
  }

  Future<void> applyLighting(
    RgbLightingDevice device,
    RgbLightingSnapshot lighting, {
    bool restoreBrightness = false,
  }) async {
    final mode = lighting.activeMode ?? 'Direct';
    final spectrum = _activeSpectrum;
    if (spectrum != null && (mode == 'Direct' || mode == 'Static')) {
      final accepted = lighting.effects.isEmpty
          ? spectrum.paintStatic(device.leds, lighting.keyColors)
          : spectrum.paintDirect(device.leds, lighting.keyColors);
      if (!accepted) {
        throw StateError('The keyboard did not accept its colors.');
      }
      if (restoreBrightness) {
        await setBrightness(device, lighting.brightness, mode: mode);
      }
    } else if (spectrum != null) {
      final hardwareEffect = spectrumHardwareEffectFromMode(mode);
      if (hardwareEffect != null) {
        if (!spectrum.applyFirmwareEffect(
          hardwareEffect,
          ledNames: device.leds,
          color: lighting.modeColor ?? lighting.selectedColor,
        )) {
          throw StateError('The keyboard did not accept the lighting effect.');
        }
        if (restoreBrightness) {
          await setBrightness(device, lighting.brightness, mode: mode);
        }
      } else {
        if (restoreBrightness && !spectrum.setBrightness(lighting.brightness)) {
          throw StateError('The keyboard did not accept its brightness.');
        }
        await _openRgb.applyMode(
          device,
          mode,
          color: lighting.modeColor ?? lighting.selectedColor,
          brightness: lighting.brightness,
        );
      }
    } else if (mode == 'Direct') {
      await _openRgb.applyDirect(
        device,
        lighting.keyColors,
        brightness: lighting.brightness,
      );
    } else {
      await _openRgb.applyMode(
        device,
        mode,
        color: lighting.modeColor ?? lighting.selectedColor,
        brightness: lighting.brightness,
      );
    }
  }

  Future<void> setBrightness(
    RgbLightingDevice device,
    int percent, {
    required String? mode,
  }) async {
    final spectrum = _activeSpectrum;
    if (spectrum == null) {
      await _openRgb.setBrightness(device, percent);
      return;
    }
    if (!spectrum.setBrightness(percent)) {
      throw StateError('The keyboard did not accept its brightness.');
    }
  }

  int? readInitialBrightnessPercent() =>
      _activeSpectrum?.readBrightnessPercent();

  /// Spectrum can dim and restore the exact hardware level without repainting.
  int? readBrightnessBeforeIdle() {
    final spectrum = _activeSpectrum;
    if (spectrum == null) return null;
    final level = spectrum.readBrightnessLevel();
    if (level == null) {
      throw StateError(
        'Could not read keyboard brightness. Check the keyboard connection in Lighting.',
      );
    }
    return level;
  }

  Future<void> turnOff(RgbLightingDevice device) async {
    if (_activeSpectrum != null) {
      setBrightnessLevel(0);
    } else {
      await _openRgb.applyDirect(
        device,
        List.filled(device.ledCount, const Color(0xff000000)),
      );
    }
  }

  void setBrightnessLevel(int level) {
    if (_activeSpectrum?.setBrightnessLevel(level) != true) {
      throw StateError(
        'The keyboard did not accept its brightness. Check the keyboard connection and retry.',
      );
    }
  }
}
