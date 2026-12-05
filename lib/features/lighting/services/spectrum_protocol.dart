// SPDX-License-Identifier: GPL-2.0-or-later
// Adapted from OpenRGB's LenovoUSBController_Gen7_8.cpp and .h.
// Modified for Legion Linux Frontend: Gen 7/8 Dart packet encoder port
// on 2026-06-22; local power limiting, white balance, and protocol updates
// through 2026-08-29; attribution added 2026-11-04.
// See THIRD_PARTY_NOTICES.md for pinned sources and LICENSE for terms.

import 'dart:typed_data';

/// Wire format for the Lenovo Legion "Spectrum" per-key keyboard, **Gen 7/8**
/// (ITE 8258, e.g. `048d:c987`). Ported from OpenRGB's
/// `LenovoUSBController_Gen7_8` with protocol additions from
/// `LenovoLegionToolkit`. Pure byte-packing so unit tests run without a device.
///
/// Every feature report is 960 bytes with report id `0x07` and a `0xC0, 0x03`
/// header after the opcode. Static per-key colors and built-in animations write
/// effect groups to the active profile (`0xCB`), where the controller calibrates
/// white balance, brightness curves, and LED power. Real-time software frames
/// enable Direct mode (`0xD0`), configure a `0x0D` profile, and stream `0xA1`
/// packets of `[ledValue(LE16), R, G, B]` blocks.

const int kSpectrumPacketSize = 960;

/// Maximum per-LED channel sum (R + G + B) that Direct (`0xA1`) mode lights on
/// `048d:c987`. Above this limit the firmware turns the LED off, so raw white
/// (765) appears dark; hardware checks found 720 lights while 762 drops out.
/// Applies to Direct frames only—firmware `Static` (`0xCB`/`0x0B`) limits LED
/// power on the controller.
const int kSpectrumMaxLedSum = 720;

/// Scales an LED's [r], [g], and [b] proportionally when their sum exceeds
/// [maxLedSum] so Direct (`0xA1`) frames stay lit without shifting hue.
(int, int, int) capPowerRgb(
  int r,
  int g,
  int b, {
  int maxLedSum = kSpectrumMaxLedSum,
}) {
  final sum = r + g + b;
  if (sum <= maxLedSum || sum == 0) return (r, g, b);
  final scale = maxLedSum / sum;
  return ((r * scale).round(), (g * scale).round(), (b * scale).round());
}

/// Default green multiplier for Direct (`0xA1`) frames on `048d:c987`.
///
/// The panel's green LEDs emit more light than red and blue at equal duty
/// cycles, so raw equal RGB reads green in Direct mode. Scaling green to this
/// fraction keeps white, yellow, and cyan neutral at full brightness (hardware
/// measurement: `(255, 225, 255)`). Applies to Direct frames only; firmware
/// `Static` (`0xCB`/`0x0B`) calibrates white on the controller.
const double kSpectrumGreenGain = 0.88;

/// Applies Direct-mode white balance by scaling green with [greenGain].
/// Red, blue, and green-free colors pass through unchanged.
(int, int, int) whiteBalanceRgb(
  int r,
  int g,
  int b, {
  double greenGain = kSpectrumGreenGain,
}) => (r, (g * greenGain).round(), b);

const int _reportId = 0x07;
const int _directMode = 0xA1;
const int _setDirectMode = 0xD0;
const int _setProfile = 0xCB;
const int _getBrightness = 0xCD;
const int _setBrightness = 0xCE;
const int _getActiveProfile = 0xCA;

/// Firmware effect opcodes for Gen 7/8 Spectrum profiles (`0xCB`).
enum SpectrumHardwareEffect {
  screwRainbow(0x01, 'Screw Rainbow'),
  rainbowWave(0x02, 'Rainbow Wave'),
  colorChange(0x03, 'Color Change'),
  colorPulse(0x04, 'Color Pulse'),
  colorWave(0x05, 'Color Wave'),
  smooth(0x06, 'Smooth'),
  rain(0x07, 'Rain'),
  ripple(0x08, 'Ripple'),
  staticColor(0x0B, 'Static'),
  typeLighting(0x0C, 'Type Lighting'),
  direct(0x0D, 'Direct');

  const SpectrumHardwareEffect(this.code, this.modeName);

  final int code;
  final String modeName;

  /// Ripple and Type Lighting respond to key presses and exclude chassis zones.
  bool get keyboardKeysOnly => this == ripple || this == typeLighting;

  /// Whether this firmware effect accepts a custom color list.
  bool get supportsColorList =>
      this != screwRainbow && this != rainbowWave && this != direct;
}

/// Whole-keyboard firmware animations exposed on native Spectrum keyboards.
const List<String> kSpectrumFirmwareEffectModes = [
  'Rainbow Wave',
  'Color Pulse',
  'Color Wave',
  'Smooth',
  'Ripple',
  'Rain',
  'Color Change',
  'Type Lighting',
];

/// Looks up the [SpectrumHardwareEffect] for a UI [mode] name, or null if none.
SpectrumHardwareEffect? spectrumHardwareEffectFromMode(String mode) {
  for (final effect in SpectrumHardwareEffect.values) {
    if (effect.modeName == mode) return effect;
  }
  return null;
}

enum SpectrumColorMode {
  none(0x00),
  random(0x01),
  colorList(0x02);

  const SpectrumColorMode(this.code);
  final int code;
}

enum SpectrumDirection {
  none(0x00),
  bottomToTop(0x01),
  topToBottom(0x02),
  rightToLeft(0x03),
  leftToRight(0x04);

  const SpectrumDirection(this.code);
  final int code;
}

enum SpectrumSpin {
  none(0x00),
  clockwise(0x01),
  counterClockwise(0x02);

  const SpectrumSpin(this.code);
  final int code;
}

/// An 8-bit RGB triple used in Spectrum profile packets.
class SpectrumColor {
  const SpectrumColor(int r, int g, int b)
    : r = r & 0xFF,
      g = g & 0xFF,
      b = b & 0xFF;

  final int r;
  final int g;
  final int b;

  bool get isOff => r == 0 && g == 0 && b == 0;

  @override
  bool operator ==(Object other) =>
      other is SpectrumColor && r == other.r && g == other.g && b == other.b;

  @override
  int get hashCode => Object.hash(r, g, b);
}

/// One effect group inside a Spectrum `0xCB` profile packet.
class SpectrumEffectGroup {
  const SpectrumEffectGroup({
    required this.effect,
    this.speed = 0,
    this.spin = SpectrumSpin.none,
    this.direction = SpectrumDirection.none,
    this.colorMode = SpectrumColorMode.none,
    this.colors = const [],
    required this.ledNumbers,
  });

  final SpectrumHardwareEffect effect;
  final int speed;
  final SpectrumSpin spin;
  final SpectrumDirection direction;
  final SpectrumColorMode colorMode;
  final List<SpectrumColor> colors;
  final List<int> ledNumbers;
}

/// One LED's hardware [number] (uint16) and RGB bytes for a Direct frame.
class SpectrumLed {
  const SpectrumLed(this.number, this.r, this.g, this.b);

  final int number;
  final int r;
  final int g;
  final int b;
}

Uint8List _packet(List<int> head) {
  final buffer = Uint8List(kSpectrumPacketSize);
  buffer.setRange(0, head.length, head);
  return buffer;
}

/// Builds a `0xD0` report that enables or disables Direct mode on [profile].
Uint8List spectrumDirectModePacket({required bool enable, int profile = 1}) =>
    _packet([
      _reportId,
      _setDirectMode,
      0xC0,
      0x03,
      enable ? 0x01 : 0x02,
      profile & 0xFF,
    ]);

/// Encodes [groups] into a single 960-byte Gen 7/8 `0xCB` profile packet.
/// Returns null if the groups exceed one packet or any byte-sized count limit.
Uint8List? spectrumProfilePacket({
  required int profile,
  required List<SpectrumEffectGroup> groups,
}) {
  if (groups.length > 255) return null;
  final buffer = _packet([
    _reportId,
    _setProfile,
    0xC0,
    0x03,
    profile & 0xFF,
    0x01,
    0x01,
  ]);
  var offset = 7;
  for (var i = 0; i < groups.length; i++) {
    final group = groups[i];
    if (group.colors.length > 255 || group.ledNumbers.length > 255) {
      return null;
    }
    final groupBytes =
        16 + group.colors.length * 3 + group.ledNumbers.length * 2;
    if (offset + groupBytes > kSpectrumPacketSize) return null;

    buffer[offset++] = i + 1;
    buffer[offset++] = 0x06;
    buffer[offset++] = 0x01;
    buffer[offset++] = group.effect.code;
    buffer[offset++] = 0x02;
    buffer[offset++] = group.speed & 0xFF;
    buffer[offset++] = 0x03;
    buffer[offset++] = group.spin.code;
    buffer[offset++] = 0x04;
    buffer[offset++] = group.direction.code;
    buffer[offset++] = 0x05;
    buffer[offset++] = group.colorMode.code;
    buffer[offset++] = 0x06;
    buffer[offset++] = 0x00;

    buffer[offset++] = group.colors.length;
    for (final color in group.colors) {
      buffer[offset++] = color.r;
      buffer[offset++] = color.g;
      buffer[offset++] = color.b;
    }

    buffer[offset++] = group.ledNumbers.length;
    for (final number in group.ledNumbers) {
      buffer[offset++] = number & 0xFF;
      buffer[offset++] = (number >> 8) & 0xFF;
    }
  }
  buffer[2] = offset & 0xFF;
  return buffer;
}

/// Groups non-off [leds] by RGB color for firmware `Static` (`0x0B`) profiles.
/// Off LEDs are omitted because unlisted LEDs stay dark on the controller.
List<SpectrumEffectGroup> spectrumStaticGroups(List<SpectrumLed> leds) {
  final byColor = <SpectrumColor, List<int>>{};
  for (final led in leds) {
    final color = SpectrumColor(led.r, led.g, led.b);
    if (color.isOff) continue;
    (byColor[color] ??= []).add(led.number);
  }
  return [
    for (final entry in byColor.entries)
      SpectrumEffectGroup(
        effect: SpectrumHardwareEffect.staticColor,
        colorMode: SpectrumColorMode.colorList,
        colors: [entry.key],
        ledNumbers: entry.value,
      ),
  ];
}

/// Encodes per-LED static colors into one `0xCB` profile packet, or returns
/// null if the layout has too many color groups to fit in one report.
Uint8List? spectrumStaticProfilePacket({
  required int profile,
  required List<SpectrumLed> leds,
}) => spectrumProfilePacket(
  profile: profile,
  groups: spectrumStaticGroups(leds),
);

/// Builds a whole-keyboard firmware effect group for [effect] over [ledNumbers].
SpectrumEffectGroup spectrumFirmwareEffectGroup(
  SpectrumHardwareEffect effect, {
  required List<int> ledNumbers,
  SpectrumColor? color,
}) {
  final direction =
      (effect == SpectrumHardwareEffect.rainbowWave ||
          effect == SpectrumHardwareEffect.colorWave)
      ? SpectrumDirection.leftToRight
      : SpectrumDirection.none;
  final spin = effect == SpectrumHardwareEffect.screwRainbow
      ? SpectrumSpin.clockwise
      : SpectrumSpin.none;
  final SpectrumColorMode colorMode;
  final List<SpectrumColor> colors;
  if (!effect.supportsColorList) {
    colorMode = SpectrumColorMode.none;
    colors = const [];
  } else if (color == null || color.isOff) {
    colorMode = SpectrumColorMode.random;
    colors = const [];
  } else {
    colorMode = SpectrumColorMode.colorList;
    colors = [color];
  }
  return SpectrumEffectGroup(
    effect: effect,
    speed: 2,
    spin: spin,
    direction: direction,
    colorMode: colorMode,
    colors: colors,
    ledNumbers: ledNumbers,
  );
}

/// Configures [profile] for Direct mode (`0x0D`) and assigns [leds] to its
/// single group. Send once before streaming Direct (`0xA1`) frames.
Uint8List spectrumDirectProfilePacket({
  required int profile,
  required List<SpectrumLed> leds,
}) => spectrumProfilePacket(
  profile: profile,
  groups: [
    SpectrumEffectGroup(
      effect: SpectrumHardwareEffect.direct,
      colorMode: SpectrumColorMode.colorList,
      colors: const [SpectrumColor(0, 0, 0)],
      ledNumbers: [for (final led in leds) led.number],
    ),
  ],
)!;

/// Builds a `0xCE` report to set keyboard brightness (`0–9` on `048d:c987`).
Uint8List spectrumBrightnessPacket(int brightness) =>
    _packet([_reportId, _setBrightness, 0xC0, 0x03, brightness & 0xFF]);

/// Builds a `0xCD` report to query keyboard brightness.
Uint8List spectrumGetBrightnessPacket() =>
    _packet([_reportId, _getBrightness, 0xC0, 0x03]);

/// Builds a `0xCA` report to query the active hardware profile id (byte 4 of the
/// `HIDIOCGFEATURE` response).
Uint8List spectrumGetActiveProfilePacket() =>
    _packet([_reportId, _getActiveProfile, 0xC0, 0x03]);

/// Builds a `0xA1` Direct frame of `[valueLo, valueHi, R, G, B]` blocks,
/// zero-padded (`0x0000` terminates the frame).
Uint8List spectrumDirectFramePacket(List<SpectrumLed> leds) {
  final buffer = Uint8List(kSpectrumPacketSize);
  buffer[0] = _reportId;
  buffer[1] = _directMode;
  buffer[2] = 0xC0;
  buffer[3] = 0x03;
  var offset = 4;
  for (final led in leds) {
    if (offset + 5 > kSpectrumPacketSize) break;
    buffer[offset++] = led.number & 0xFF;
    buffer[offset++] = (led.number >> 8) & 0xFF;
    buffer[offset++] = led.r & 0xFF;
    buffer[offset++] = led.g & 0xFF;
    buffer[offset++] = led.b & 0xFF;
  }
  return buffer;
}

/// The Linux `HIDIOCSFEATURE(length)` ioctl request — send a feature report:
/// `_IOC(_IOC_READ|_IOC_WRITE, 'H', 0x06, length)`.
int hidiocSetFeature(int length) =>
    (3 << 30) | (0x48 << 8) | 0x06 | (length << 16);

/// The Linux `HIDIOCGFEATURE(length)` ioctl request — get a feature report:
/// `_IOC(_IOC_READ|_IOC_WRITE, 'H', 0x07, length)`.
int hidiocGetFeature(int length) =>
    (3 << 30) | (0x48 << 8) | 0x07 | (length << 16);
