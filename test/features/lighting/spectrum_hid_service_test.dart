import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:legion_frontend/features/lighting/services/spectrum_hid_service.dart';
import 'package:legion_frontend/features/lighting/services/spectrum_protocol.dart';

import '../../support/recording_spectrum_hid_io.dart';

void main() {
  test('discovers the supported device and records protocol reports', () async {
    final root = await Directory.systemTemp.createTemp('spectrum_hid_test_');
    addTearDown(() => root.delete(recursive: true));
    final hidraw = Directory('${root.path}/hidraw0/device');
    await hidraw.create(recursive: true);
    await File('${hidraw.path}/uevent')
        .writeAsString('HID_ID=0003:0000048D:0000C987\n');
    final io = RecordingSpectrumHidIo();
    final service = SpectrumHidService(
      sysfsHidrawRoot: root.path,
      devRoot: '${root.path}/dev',
      io: io,
    );

    expect(service.inspectHidraw().outcome.name, 'supported');
    expect(service.open(), isTrue);
    expect(
      service.sendDirectFrame(const [SpectrumLed(0x1234, 0x11, 0x22, 0x33)]),
      isTrue,
    );
    service.close();

    expect(io.closeCount, 1);
    expect(io.reports, hasLength(5));
    expect(io.reports[0].sublist(0, 4), [7, 0xca, 0xc0, 3]);
    expect(io.reports[1].sublist(0, 4), [7, 0xca, 0xc0, 3]);
    expect(io.reports[2].sublist(0, 6), [7, 0xd0, 0xc0, 3, 1, 2]);
    expect(io.reports[3].sublist(0, 6), [7, 0xcb, 28, 3, 2, 1]);
    expect(io.reports[4].sublist(0, 4), [7, 0xa1, 0xc0, 3]);
    expect(io.reports[4].sublist(4, 9), [0x34, 0x12, 0x11, 0x22, 0x33]);
  });

  test(
    'sendDirectFrame returns false when a feature report is rejected',
    () async {
      final root = await Directory.systemTemp.createTemp('spectrum_hid_test_');
      addTearDown(() => root.delete(recursive: true));
      final hidraw = Directory('${root.path}/hidraw0/device');
      await hidraw.create(recursive: true);
      await File('${hidraw.path}/uevent')
          .writeAsString('HID_ID=0003:0000048D:0000C987\n');
      final service = SpectrumHidService(
        sysfsHidrawRoot: root.path,
        devRoot: '${root.path}/dev',
        io: RecordingSpectrumHidIo(ioctlResult: -1),
      );
      addTearDown(service.close);

    expect(service.sendDirectFrame(const [SpectrumLed(1, 1, 2, 3)]), isFalse);
  });

  test(
    'sendProfileGroups writes 0xCB and cleanly transitions between Direct and firmware modes',
    () async {
      final root = await Directory.systemTemp.createTemp('spectrum_hid_test_');
      addTearDown(() => root.delete(recursive: true));
      final hidraw = Directory('${root.path}/hidraw0/device');
      await hidraw.create(recursive: true);
      await File('${hidraw.path}/uevent')
          .writeAsString('HID_ID=0003:0000048D:0000C987\n');
      final io = RecordingSpectrumHidIo();
      final service = SpectrumHidService(
        sysfsHidrawRoot: root.path,
        devRoot: '${root.path}/dev',
        io: io,
      );
      addTearDown(service.close);

      final staticGroups = spectrumStaticGroups(const [
        SpectrumLed(0x0001, 255, 255, 255),
      ]);
      expect(service.sendProfileGroups(staticGroups), isTrue);
      expect(service.isDirectModeActive, isFalse);
      // 0xCA get active profile (set+get), then 0xCB static profile.
      expect(io.reports[2].sublist(0, 7), [0x07, 0xCB, 28, 0x03, 2, 1, 1]);

      // Enter Direct mode: 0xCA, 0xD0 enable, 0xCB (0x0D), 0xA1 frame.
      expect(
        service.sendDirectFrame(const [SpectrumLed(0x0001, 250, 220, 250)]),
        isTrue,
      );
      expect(service.isDirectModeActive, isTrue);

      // Return to firmware groups: 0xCA, 0xD0 disable (0x02), then 0xCB.
      final beforeBack = io.reports.length;
      expect(service.sendProfileGroups(staticGroups), isTrue);
      expect(service.isDirectModeActive, isFalse);
      final transitionReports = io.reports.sublist(beforeBack);
      expect(transitionReports[2].sublist(0, 6), [
        0x07,
        0xD0,
        0xC0,
        0x03,
        0x02,
        2,
      ]);
      expect(transitionReports[3].sublist(0, 2), [0x07, 0xCB]);

      // Re-entering Direct mode re-asserts 0xD0 enable + 0xCB (0x0D) + 0xA1.
      final beforeReenter = io.reports.length;
      expect(
        service.sendDirectFrame(const [SpectrumLed(0x0001, 250, 220, 250)]),
        isTrue,
      );
      final reenterReports = io.reports.sublist(beforeReenter);
      expect(reenterReports[2].sublist(0, 6), [0x07, 0xD0, 0xC0, 0x03, 1, 2]);
      expect(reenterReports[3].sublist(0, 2), [0x07, 0xCB]);
      expect(reenterReports[4].sublist(0, 2), [0x07, 0xA1]);
    },
  );

  test('sendProfileGroups rejects oversized packets and ioctl errors', () async {
    final root = await Directory.systemTemp.createTemp('spectrum_hid_test_');
    addTearDown(() => root.delete(recursive: true));
    final hidraw = Directory('${root.path}/hidraw0/device');
    await hidraw.create(recursive: true);
    await File('${hidraw.path}/uevent')
        .writeAsString('HID_ID=0003:0000048D:0000C987\n');

    final okIo = RecordingSpectrumHidIo();
    final okService = SpectrumHidService(
      sysfsHidrawRoot: root.path,
      devRoot: '${root.path}/dev',
      io: okIo,
    );
    addTearDown(okService.close);
    final tooManyGroups = spectrumStaticGroups([
      for (var i = 1; i <= 50; i++) SpectrumLed(i, i, 255 - i, 100),
    ]);
    expect(okService.sendProfileGroups(tooManyGroups), isFalse);
    expect(okIo.reports.where((r) => r[1] == 0xCB), isEmpty);

    final failingService = SpectrumHidService(
      sysfsHidrawRoot: root.path,
      devRoot: '${root.path}/dev',
      io: RecordingSpectrumHidIo(ioctlResult: -1),
    );
    addTearDown(failingService.close);
    expect(
      failingService.sendProfileGroups(
        spectrumStaticGroups(const [SpectrumLed(1, 255, 255, 255)]),
      ),
      isFalse,
    );
  });
}
