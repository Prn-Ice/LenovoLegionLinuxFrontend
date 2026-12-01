import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:legion_frontend/features/boot_logo/models/boot_logo_image.dart';
import 'package:legion_frontend/features/boot_logo/models/boot_logo_status.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  // Each fixture contains a 3 × 2 pixel image.
  const images = {
    'png': 'iVBORw0KGgoAAAANSUhEUgAAAAMAAAACCAIAAAASFvFNAAAAC0lEQVR42mNgwAQAABQAAe5aaQkAAAAASUVORK5CYII=',
    'bmp': 'Qk1OAAAAAAAAADYAAAAoAAAAAwAAAAIAAAABABgAAAAAABgAAADEDgAAxA4AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA',
    'jpeg': '/9j/4AAQSkZJRgABAQAAAQABAAD/2wBDAAgGBgcGBQgHBwcJCQgKDBQNDAsLDBkSEw8UHRofHh0aHBwgJC4nICIsIxwcKDcpLDAxNDQ0Hyc5PTgyPC4zNDL/2wBDAQkJCQwLDBgNDRgyIRwhMjIyMjIyMjIyMjIyMjIyMjIyMjIyMjIyMjIyMjIyMjIyMjIyMjIyMjIyMjIyMjIyMjL/wAARCAACAAMDASIAAhEBAxEB/8QAFQABAQAAAAAAAAAAAAAAAAAAAAj/xAAUEAEAAAAAAAAAAAAAAAAAAAAA/8QAFAEBAAAAAAAAAAAAAAAAAAAAAP/EABQRAQAAAAAAAAAAAAAAAAAAAAD/2gAMAwEAAhEDEQA/AJ/AB//Z',
  };
  for (final entry in images.entries) {
    test(
      'reads ${entry.key} dimensions and preserves the upload bytes',
      () async {
        final bytes = base64Decode(entry.value);
        final logo = await BootLogoImage.decode('logo.${entry.key}', bytes);
        expect((logo.width, logo.height), (3, 2));
        expect(logo.bytes, same(bytes));
        const status = BootLogoStatus(
          isCustomEnabled: false,
          requiredWidth: 0,
          requiredHeight: 2,
        );
        expect(logo.dimensionError(status), isNull);
        expect(
          logo.dimensionError(
            const BootLogoStatus(
              isCustomEnabled: false,
              requiredWidth: 8,
              requiredHeight: 4,
            ),
          ),
          contains('3×2'),
        );
      },
    );

    test('rejects truncated ${entry.key} data', () async {
      final bytes = base64Decode(entry.value);
      await expectLater(
        BootLogoImage.decode('logo.${entry.key}', bytes.sublist(0, 8)),
        throwsFormatException,
      );
    });
  }

  test('rejects a JPEG renamed to PNG', () async {
    await expectLater(
      BootLogoImage.decode('logo.png', base64Decode(images['jpeg']!)),
      throwsFormatException,
    );
  });
}
