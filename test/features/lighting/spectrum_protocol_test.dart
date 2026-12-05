import 'package:flutter_test/flutter_test.dart';
import 'package:legion_frontend/features/lighting/services/spectrum_protocol.dart';

void main() {
  group('capPowerRgb', () {
    test('passes colors under the per-LED power budget through unchanged', () {
      expect(capPowerRgb(255, 0, 0), (255, 0, 0)); // red
      expect(capPowerRgb(255, 0, 255), (255, 0, 255)); // magenta
      expect(capPowerRgb(160, 160, 160), (160, 160, 160)); // grey
      expect(capPowerRgb(0, 0, 0), (0, 0, 0));
    });

    test('scales near-white down to a displayable white, preserving hue', () {
      final (r, g, b) = capPowerRgb(255, 255, 255);
      expect(r + g + b, lessThanOrEqualTo(kSpectrumMaxLedSum));
      expect(r, g);
      expect(g, b); // stays neutral
      expect(r, greaterThan(220)); // still a bright white
    });
  });

  group('whiteBalanceRgb', () {
    test('pulls green down (the panel green is brighter), leaves red/blue', () {
      final (r, g, b) = whiteBalanceRgb(255, 255, 255);
      expect([r, b], [255, 255]); // red/blue untouched
      expect(g, lessThan(255)); // green reduced so equal RGB reads neutral
      expect(g, greaterThan(200)); // ~0.88x, not drastic
    });

    test('leaves a green-free color unchanged', () {
      expect(whiteBalanceRgb(255, 0, 128), (255, 0, 128));
    });

    test('accepts a measured brightness-specific green gain', () {
      expect(whiteBalanceRgb(255, 255, 255, greenGain: 0.94), (255, 240, 255));
    });
  });

  test('all packets are 960 bytes', () {
    expect(spectrumDirectModePacket(enable: true).length, kSpectrumPacketSize);
    expect(spectrumBrightnessPacket(6).length, kSpectrumPacketSize);
    expect(spectrumDirectFramePacket(const []).length, kSpectrumPacketSize);
  });

  group('spectrumDirectModePacket', () {
    test('enable / disable header with profile', () {
      expect(spectrumDirectModePacket(enable: true, profile: 2).sublist(0, 6), [
        0x07,
        0xD0,
        0xC0,
        0x03,
        0x01,
        2,
      ]);
      expect(
        spectrumDirectModePacket(enable: false, profile: 2).sublist(0, 6),
        [0x07, 0xD0, 0xC0, 0x03, 0x02, 2],
      );
    });
  });

  test('spectrumDirectProfilePacket configures Direct mode and LED ids', () {
    final packet = spectrumDirectProfilePacket(
      profile: 2,
      leds: const [SpectrumLed(0x1234, 0, 0, 0), SpectrumLed(0x0056, 0, 0, 0)],
    );
    expect(packet.sublist(0, 7), [0x07, 0xCB, 30, 0x03, 2, 1, 1]);
    expect(packet.sublist(7, 21), [
      0x01,
      0x06,
      0x01,
      0x0D,
      0x02,
      0x00,
      0x03,
      0x00,
      0x04,
      0x00,
      0x05,
      0x02,
      0x06,
      0x00,
    ]);
    expect(packet.sublist(21, 26), [0x01, 0x00, 0x00, 0x00, 2]);
    expect(packet.sublist(26, 30), [0x34, 0x12, 0x56, 0x00]);
  });

  group('spectrumStaticGroups and spectrumStaticProfilePacket', () {
    test('groups non-off LEDs by color in order and omits off LEDs', () {
      final groups = spectrumStaticGroups(const [
        SpectrumLed(0x0001, 150, 8, 0),
        SpectrumLed(0x0002, 0, 0, 0),
        SpectrumLed(0x0003, 255, 255, 255),
        SpectrumLed(0x0004, 150, 8, 0),
      ]);

      expect(groups, hasLength(2));
      expect(groups[0].effect, SpectrumHardwareEffect.staticColor);
      expect(groups[0].colorMode, SpectrumColorMode.colorList);
      expect(groups[0].colors, [const SpectrumColor(150, 8, 0)]);
      expect(groups[0].ledNumbers, [0x0001, 0x0004]);
      expect(groups[1].colors, [const SpectrumColor(255, 255, 255)]);
      expect(groups[1].ledNumbers, [0x0003]);
    });

    test('encodes exact raw Static bytes for two-color red and white layout', () {
      final packet = spectrumStaticProfilePacket(
        profile: 2,
        leds: const [
          SpectrumLed(0x0001, 150, 8, 0),
          SpectrumLed(0x0002, 255, 255, 255),
          SpectrumLed(0x0003, 0, 0, 0),
        ],
      )!;

      expect(packet.length, kSpectrumPacketSize);
      // 7-byte header + 2 groups * (14 header + 4 colors + 3 ledIds) = 49 bytes.
      expect(packet.sublist(0, 7), [0x07, 0xCB, 49, 0x03, 2, 0x01, 0x01]);
      // Group 1: Static (0x0B), ColorList (0x02), dark red, LED 1.
      expect(packet.sublist(7, 28), [
        1,
        0x06,
        0x01,
        0x0B,
        0x02,
        0x00,
        0x03,
        0x00,
        0x04,
        0x00,
        0x05,
        0x02,
        0x06,
        0x00,
        1,
        150,
        8,
        0,
        1,
        0x01,
        0x00,
      ]);
      // Group 2: raw white (255, 255, 255) without green cut, LED 2.
      expect(packet.sublist(28, 49), [
        2,
        0x06,
        0x01,
        0x0B,
        0x02,
        0x00,
        0x03,
        0x00,
        0x04,
        0x00,
        0x05,
        0x02,
        0x06,
        0x00,
        1,
        255,
        255,
        255,
        1,
        0x02,
        0x00,
      ]);
    });

    test('encodes all-off layout as an empty group list', () {
      final packet = spectrumStaticProfilePacket(
        profile: 1,
        leds: const [SpectrumLed(1, 0, 0, 0)],
      )!;
      expect(packet.sublist(0, 8), [0x07, 0xCB, 7, 0x03, 1, 0x01, 0x01, 0]);
    });

    test('returns null when color groups exceed a single 960-byte report', () {
      final leds = [
        for (var i = 1; i <= 50; i++) SpectrumLed(i, i, 255 - i, 100),
      ];
      expect(spectrumStaticProfilePacket(profile: 1, leds: leds), isNull);
    });
  });

  group('spectrumFirmwareEffectGroup and spectrumProfilePacket', () {
    test('configures Rainbow Wave with LeftToRight direction and no color', () {
      final group = spectrumFirmwareEffectGroup(
        SpectrumHardwareEffect.rainbowWave,
        ledNumbers: const [1, 2],
        color: const SpectrumColor(255, 0, 0),
      );
      expect(group.colorMode, SpectrumColorMode.none);
      expect(group.colors, isEmpty);
      expect(group.direction, SpectrumDirection.leftToRight);
      expect(group.speed, 2);

      final packet = spectrumProfilePacket(profile: 1, groups: [group])!;
      expect(packet.sublist(0, 7), [0x07, 0xCB, 27, 0x03, 1, 0x01, 0x01]);
      expect(packet.sublist(7, 27), [
        1,
        0x06,
        0x01,
        0x02,
        0x02,
        2,
        0x03,
        0x00,
        0x04,
        0x04,
        0x05,
        0x00,
        0x06,
        0x00,
        0,
        2,
        0x01,
        0x00,
        0x02,
        0x00,
      ]);
    });

    test('uses custom color when provided and random color when off/null', () {
      final custom = spectrumFirmwareEffectGroup(
        SpectrumHardwareEffect.colorPulse,
        ledNumbers: const [1],
        color: const SpectrumColor(10, 20, 30),
      );
      expect(custom.colorMode, SpectrumColorMode.colorList);
      expect(custom.colors, [const SpectrumColor(10, 20, 30)]);

      final random = spectrumFirmwareEffectGroup(
        SpectrumHardwareEffect.colorPulse,
        ledNumbers: const [1],
        color: const SpectrumColor(0, 0, 0),
      );
      expect(random.colorMode, SpectrumColorMode.random);
      expect(random.colors, isEmpty);
    });

    test('marks Ripple and Type Lighting as keyboard-keys-only', () {
      expect(SpectrumHardwareEffect.ripple.keyboardKeysOnly, isTrue);
      expect(SpectrumHardwareEffect.typeLighting.keyboardKeysOnly, isTrue);
      expect(SpectrumHardwareEffect.rainbowWave.keyboardKeysOnly, isFalse);
      expect(
        spectrumHardwareEffectFromMode('Color Wave'),
        SpectrumHardwareEffect.colorWave,
      );
      expect(spectrumHardwareEffectFromMode('Unknown'), isNull);
    });
  });

  test('spectrumBrightnessPacket', () {
    expect(spectrumBrightnessPacket(6).sublist(0, 5), [
      0x07,
      0xCE,
      0xC0,
      0x03,
      6,
    ]);
  });

  group('spectrumDirectFramePacket', () {
    test('writes the header then LED blocks (value LE + RGB)', () {
      final packet = spectrumDirectFramePacket([
        const SpectrumLed(0x1234, 0xAA, 0xBB, 0xCC),
        const SpectrumLed(0x0056, 1, 2, 3),
      ]);
      expect(packet.sublist(0, 4), [0x07, 0xA1, 0xC0, 0x03]);
      expect(packet.sublist(4, 9), [0x34, 0x12, 0xAA, 0xBB, 0xCC]);
      expect(packet.sublist(9, 14), [0x56, 0x00, 1, 2, 3]);
    });

    test('fits all 113 keys in a single packet', () {
      final leds = [for (var i = 1; i <= 113; i++) SpectrumLed(i, 0, 0, 0)];
      final packet = spectrumDirectFramePacket(leds);
      expect(packet.length, kSpectrumPacketSize);
      // 4-byte header + 113*5 = 569 bytes; the 113th block's value-lo == 113.
      expect(packet[4 + 112 * 5], 113);
    });
  });

  group('hidioc ioctl numbers', () {
    test('set / get feature for a 960-byte report', () {
      expect(hidiocSetFeature(960), 0xC3C04806);
      expect(hidiocGetFeature(960), 0xC3C04807);
    });
  });
}
