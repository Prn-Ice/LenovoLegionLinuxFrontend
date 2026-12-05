import 'dart:ui';

import 'package:flutter_test/flutter_test.dart';
import 'package:legion_frontend/features/lighting/models/spectrum_keyboard_profile.dart';
import 'package:legion_frontend/features/lighting/repository/spectrum_rgb_repository.dart';
import 'package:legion_frontend/features/lighting/services/spectrum_hid_service.dart';
import 'package:legion_frontend/features/lighting/services/spectrum_protocol.dart';

class _FakeService extends SpectrumHidService {
  _FakeService({super.productId});

  String? path = '/dev/hidraw0';
  List<SpectrumLed>? lastFrame;
  List<SpectrumEffectGroup>? lastGroups;
  int? lastBrightness;
  int? hardwareBrightnessLevel = 9;
  int frameCount = 0;
  int profileWriteCount = 0;
  int restoreCount = 0;
  bool acceptFrame = true;
  bool acceptProfile = true;

  @override
  String? findHidrawPath() => path;

  @override
  int? readBrightnessLevel() => hardwareBrightnessLevel;

  @override
  bool sendProfileGroups(List<SpectrumEffectGroup> groups) {
    profileWriteCount++;
    if (!acceptProfile) return false;
    lastGroups = groups;
    return true;
  }

  @override
  bool sendDirectFrame(List<SpectrumLed> leds) {
    frameCount++;
    if (!acceptFrame) return false;
    lastFrame = leds;
    return true;
  }

  @override
  bool setBrightness(int brightness) {
    lastBrightness = brightness;
    hardwareBrightnessLevel = brightness;
    return true;
  }

  @override
  bool restoreHardwareMode() {
    restoreCount++;
    return true;
  }
}

void main() {
  group('spectrumBrightnessLevel', () {
    test('maps 0–100% onto 0–9', () {
      expect(spectrumBrightnessLevel(0), 0);
      expect(spectrumBrightnessLevel(100), 9);
      expect(spectrumBrightnessLevel(50), 5); // 4.5 -> 5
    });
  });

  group('spectrumGreenGainForBrightness', () {
    test('uses measured dim and full-brightness gains', () {
      expect(spectrumGreenGainForBrightness(33), closeTo(0.94, 0.001));
      expect(
        spectrumGreenGainForBrightness(100),
        closeTo(kSpectrumGreenGain, 0.001),
      );
    });

    test('interpolates between measured brightness levels', () {
      expect(spectrumGreenGainForBrightness(67), closeTo(0.91, 0.001));
    });
  });

  group('spectrumLedsFor', () {
    test('uses the supplied mapping and calibration, not c987 defaults', () {
      final fixtureProfile = SpectrumKeyboardProfile(
        vendorId: 0,
        productId: 0,
        protocol: SpectrumProtocol.gen7And8,
        ledValues: const {'Fixture key': 0x1234},
        layout: kSpectrumC987Profile.layout,
        calibration: const SpectrumCalibration(
          maxLedSum: 300,
          dimGreenGain: 1,
          fullGreenGain: 1,
          dimBrightnessLevel: 3,
          maxBrightnessLevel: 9,
        ),
      );
      final leds = spectrumLedsFor(
        const ['Fixture key', 'Key: Escape'],
        const [Color(0xFFFFFFFF), Color(0xFFFFFFFF)],
        profile: fixtureProfile,
      );
      expect(leds, hasLength(1));
      expect(leds.single.number, 0x1234);
      expect([leds.single.r, leds.single.g, leds.single.b], [100, 100, 100]);
    });

    test('maps known names + RGB and skips unknown', () {
      final leds = spectrumLedsFor(
        const ['Key: Escape', 'Bogus'],
        const [Color(0xFFFF0000), Color(0xFFFFFFFF)],
        profile: kSpectrumC987Profile,
      );
      expect(leds.length, 1);
      expect(leds.single.number, 0x01);
      expect([leds.single.r, leds.single.g, leds.single.b], [255, 0, 0]);
    });

    test('caps + white-balances full white so it lights neutral', () {
      final led = spectrumLedsFor(
        const ['Key: Escape'],
        const [Color(0xFFFFFFFF)],
        profile: kSpectrumC987Profile,
      ).single;
      expect(led.r + led.g + led.b, lessThanOrEqualTo(720)); // lit (power cap)
      expect([led.r, led.g, led.b], everyElement(greaterThan(150))); // all on
      expect(led.g, lessThan(led.r)); // green pulled down (white balance)
    });
  });

  group('SpectrumRgbRepository', () {
    test('unknown IDs cannot inherit the c987 mapping or calibration', () {
      final fake = _FakeService(productId: 0xC988);
      final repo = SpectrumRgbRepository(service: fake);
      expect(repo.keyboardProfile, isNull);
      expect(repo.isAvailable, isFalse);
      expect(
        repo.paintStatic(const ['Key: Escape'], const [Color(0xFFFFFFFF)]),
        isFalse,
      );
      expect(
        repo.paintDirect(const ['Key: Escape'], const [Color(0xFFFFFFFF)]),
        isFalse,
      );
      expect(
        repo.applyFirmwareEffect(
          SpectrumHardwareEffect.rainbowWave,
          ledNames: const ['Key: Escape'],
        ),
        isFalse,
      );
      expect(repo.setBrightness(50), isFalse);
      expect(fake.frameCount, 0);
      expect(fake.profileWriteCount, 0);
      expect(fake.lastBrightness, isNull);
    });

    test(
      'paintStatic sends raw firmware Static groups and brightness changes skip Direct repaints',
      () {
        final fake = _FakeService();
        final repo = SpectrumRgbRepository(service: fake);
        expect(
          repo.paintStatic(
            const ['Key: Escape', 'Key: F1', 'Neon group 10'],
            const [Color(0xFFFFFFFF), Color(0xFF960800), Color(0xFFFFFFFF)],
          ),
          isTrue,
        );
        expect(fake.profileWriteCount, 1);
        expect(fake.frameCount, 0);
        expect(fake.lastGroups, hasLength(2));
        expect(fake.lastGroups![0].effect, SpectrumHardwareEffect.staticColor);
        expect(fake.lastGroups![0].colors, [const SpectrumColor(255, 255, 255)]);
        expect(fake.lastGroups![0].ledNumbers, [0x01, 0xFE]);
        expect(fake.lastGroups![1].colors, [const SpectrumColor(150, 8, 0)]);
        expect(fake.lastGroups![1].ledNumbers, [0x02]);

        expect(repo.setBrightness(33), isTrue);
        expect(fake.lastBrightness, 3);
        expect(fake.frameCount, 0);
        expect(fake.profileWriteCount, 1);
      },
    );

    test(
      'paintStatic falls back to calibrated Direct mode when groups exceed one 0xCB report',
      () {
        final fake = _FakeService();
        final repo = SpectrumRgbRepository(service: fake);
        final ledNames = kSpectrumC987Profile.ledValues.keys.take(50).toList();
        final colors = [
          for (var i = 0; i < 50; i++) Color.fromARGB(255, i + 1, 200 - i, 90),
        ];

        expect(repo.paintStatic(ledNames, colors), isTrue);
        expect(fake.profileWriteCount, 0);
        expect(fake.frameCount, 1);

        expect(repo.setBrightness(33), isTrue);
        expect(fake.lastBrightness, 3);
        expect(fake.frameCount, 2);
      },
    );

    test(
      'paintDirect syncs hardware brightness before calibrating Direct frames',
      () {
        final fake = _FakeService()..hardwareBrightnessLevel = 3;
        final repo = SpectrumRgbRepository(service: fake);
        expect(
          repo.paintDirect(
            const ['Key: Escape', 'Neon group 10'],
            const [Color(0xFFFFFFFF), Color(0xFF00FF00)],
          ),
          isTrue,
        );
        expect(spectrumDirectFramePacket(fake.lastFrame!).take(14), [
          7,
          0xA1,
          0xC0,
          3,
          1,
          0,
          245,
          230,
          245,
          0xFE,
          0,
          0,
          240,
          0,
        ]);

        expect(repo.setBrightness(100), isTrue);
        expect(spectrumDirectFramePacket(fake.lastFrame!).take(14), [
          7,
          0xA1,
          0xC0,
          3,
          1,
          0,
          250,
          220,
          250,
          0xFE,
          0,
          0,
          224,
          0,
        ]);
      },
    );

    test('applyFirmwareEffect excludes neon LEDs for key-only effects', () {
      final fake = _FakeService();
      final repo = SpectrumRgbRepository(service: fake);
      const leds = ['Key: Escape', 'Neon group 1'];

      expect(
        repo.applyFirmwareEffect(
          SpectrumHardwareEffect.ripple,
          ledNames: leds,
          color: const Color(0xFF112233),
        ),
        isTrue,
      );
      expect(fake.lastGroups!.single.ledNumbers, [0x01]);
      expect(fake.lastGroups!.single.colors, [const SpectrumColor(0x11, 0x22, 0x33)]);

      expect(
        repo.applyFirmwareEffect(
          SpectrumHardwareEffect.rainbowWave,
          ledNames: leds,
        ),
        isTrue,
      );
      expect(fake.lastGroups!.single.ledNumbers, [0x01, 0xF5]);
      expect(fake.lastGroups!.single.colorMode, SpectrumColorMode.none);
    });

    test('isAvailable reflects hidraw presence', () {
      final fake = _FakeService();
      final repo = SpectrumRgbRepository(service: fake);
      expect(repo.isAvailable, isTrue);
      fake.path = null;
      expect(repo.isAvailable, isFalse);
    });

    test('paintDirect converts colors and sends a calibrated frame', () {
      final fake = _FakeService();
      final ok = SpectrumRgbRepository(service: fake)
          .paintDirect(const ['Key: Escape'], const [Color(0xFF00FF00)]);
      expect(ok, isTrue);
      expect(fake.lastFrame!.single.number, 0x01);
      expect(fake.lastFrame!.single.g, greaterThan(200));
    });

    test('setBrightness maps the percentage to a device level', () {
      final fake = _FakeService();
      SpectrumRgbRepository(service: fake).setBrightness(100);
      expect(fake.lastBrightness, 9);
    });

    test('changing brightness reuses the last accepted Direct painting after a failed edit', () {
      final fake = _FakeService();
      final repo = SpectrumRgbRepository(service: fake);
      const keys = ['Key: Escape'];
      expect(repo.paintDirect(keys, const [Color(0xffff0000)]), isTrue);
      fake.acceptFrame = false;
      expect(repo.paintDirect(keys, const [Color(0xff0000ff)]), isFalse);
      fake.acceptFrame = true;
      expect(repo.setBrightness(33), isTrue);
      expect(fake.lastFrame!.single.r, greaterThan(0));
      expect(fake.lastFrame!.single.b, 0);
    });

    test(
      'brightness changes repaint the last Direct frame with the adjusted gain',
      () {
        final fake = _FakeService();
        final repo = SpectrumRgbRepository(service: fake);
        repo.paintDirect(const ['Key: Escape'], const [Color(0xFFFFFFFF)]);
        final fullBrightnessGreen = fake.lastFrame!.single.g;

        expect(repo.setBrightness(33), isTrue);

        expect(fake.lastBrightness, 3);
        expect(fake.frameCount, 2);
        expect(fake.lastFrame!.single.g, greaterThan(fullBrightnessGreen));
      },
    );
  });
}
