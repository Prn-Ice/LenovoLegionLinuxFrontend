import 'dart:typed_data';
import 'dart:ui' as ui;

import 'boot_logo_status.dart';

class BootLogoImage {
  const BootLogoImage(this.bytes, this.width, this.height);

  final Uint8List bytes;
  final int width;
  final int height;

  static Future<BootLogoImage> decode(String path, Uint8List bytes) async {
    final extension = path.split('.').last.toLowerCase();
    final header = bytes.take(8).toList();
    final validFormat = switch (extension) {
      'png' => _startsWith(header, [137, 80, 78, 71, 13, 10, 26, 10]),
      'jpg' || 'jpeg' => _startsWith(header, [255, 216, 255]),
      'bmp' => _startsWith(header, [66, 77]),
      _ => false,
    };
    if (!validFormat) {
      throw const FormatException(
        'Choose a PNG, JPEG, or BMP image with a matching filename extension.',
      );
    }

    final buffer = await ui.ImmutableBuffer.fromUint8List(bytes);
    try {
      final descriptor = await ui.ImageDescriptor.encoded(buffer);
      try {
        final codec = await descriptor.instantiateCodec(
          targetWidth: 1,
          targetHeight: 1,
        );
        try {
          final frame = await codec.getNextFrame();
          frame.image.dispose();
          return BootLogoImage(bytes, descriptor.width, descriptor.height);
        } finally {
          codec.dispose();
        }
      } finally {
        descriptor.dispose();
      }
    } catch (_) {
      throw const FormatException(
        'Could not decode the image. Choose another file.',
      );
    } finally {
      buffer.dispose();
    }
  }

  static bool _startsWith(List<int> bytes, List<int> signature) {
    if (bytes.length < signature.length) return false;
    for (var i = 0; i < signature.length; i++) {
      if (bytes[i] != signature[i]) return false;
    }
    return true;
  }

  String? dimensionError(BootLogoStatus? status) {
    if (status == null) return null;
    if ((status.requiredWidth > 0 && width != status.requiredWidth) ||
        (status.requiredHeight > 0 && height != status.requiredHeight)) {
      final w = status.requiredWidth > 0
          ? '${status.requiredWidth}'
          : 'any width';
      final h = status.requiredHeight > 0
          ? '${status.requiredHeight}'
          : 'any height';
      return 'Selected image: $width×$height. Choose an image matching $w × $h.';
    }
    return null;
  }
}
