import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:snappdf/core/files/file_kind.dart';
import 'package:snappdf/features/image/engine/image_engine.dart';
import 'package:snappdf/features/image/engine/image_format.dart';
import 'package:snappdf/features/image/engine/image_metadata.dart';
import 'package:snappdf/features/image/image_tools.dart';
import 'package:snappdf/features/passport/passport_screen.dart';
import 'package:snappdf/features/smartfix/smart_fix_plan.dart';

void main() {
  test('nonfinite and unrepresentable file-size limits are rejected', () {
    for (final text in ['NaN', 'Infinity', '-Infinity', '0', '-1', '1e100', '0.00001']) {
      expect(SizeLimitField.bytes(text, false), isNull, reason: text);
    }
    expect(SizeLimitField.bytes('1,5', true), 1572864);
  });

  test('single-axis, percent and stretch resize enforce allocation limit', () {
    final image = img.Image(width: 400, height: 200);
    final src = img.encodePng(image);
    for (final spec in [
      const ResizeSpec(width: 100000, allowUpscale: true),
      const ResizeSpec(height: 100000, mode: ResizeMode.stretch),
      const ResizeSpec(percent: 1000000),
      const ResizeSpec(percent: double.infinity),
      const ResizeSpec(percent: -1),
    ]) {
      expect(() => processImageSync(src, ImageSpec(resize: spec)), throwsA(isA<ImageEngineException>()));
    }
  });

  test('fill crops before resizing even at extreme aspect ratio', () {
    final image = img.Image(width: 4000, height: 4);
    img.fill(image, color: img.ColorRgb8(0, 0, 255));
    img.fillRect(image, x1: 1990, x2: 2010, y1: 0, y2: 3, color: img.ColorRgb8(255, 0, 0));
    final result = processImageSync(
      img.encodePng(image),
      const ImageSpec(
        format: ImgFormat.png,
        resize: ResizeSpec(width: 200, height: 200, mode: ResizeMode.fill),
      ),
    );
    final output = img.decodePng(result.bytes)!;
    expect((output.width, output.height), (200, 200));
    expect(output.getPixel(100, 100).r, 255);
  });

  test('transparent PNG retains alpha when size cannot be met at fixed dimensions', () {
    final image = img.Image(width: 80, height: 80, numChannels: 4);
    for (var y = 0; y < 80; y++) {
      for (var x = 0; x < 80; x++) {
        image.setPixelRgba(x, y, (x * 71) % 256, (x * y * 71) % 256, (y * 71) % 256, (x * 3) % 256);
      }
    }
    final result = processImageSync(
      img.encodePng(image),
      const ImageSpec(
        format: ImgFormat.png,
        targetBytes: 20,
        resize: ResizeSpec(width: 80, height: 80, mode: ResizeMode.stretch),
      ),
    );
    expect(result.targetMet, isFalse);
    final output = img.decodePng(result.bytes)!;
    expect(output.getPixel(0, 0).a, 0);
    expect(output.getPixel(20, 20).a, 60);
    expect((output.width, output.height), (80, 80));
  });

  test('re-encoded images do not retain private EXIF and text metadata', () {
    final image = img.Image(width: 16, height: 8);
    img.fill(image, color: img.ColorRgb8(10, 20, 30));
    image.exif.imageIfd['Make'] = img.IfdValueAscii('Test only');
    image.exif.gpsIfd[2] = img.IfdValueRational(17, 1);
    final jpeg = img.encodeJpg(image);
    expect(inspectMetadata(jpeg).hasGps, isTrue);
    for (final format in ImgFormat.values) {
      final result = processImageSync(jpeg, ImageSpec(format: format));
      final output = inspectMetadata(result.bytes);
      expect(output.hasGps, isFalse);
      expect(output.tags.containsKey('Make'), isFalse);
      expect(ImgFormat.sniff(result.bytes), format);
    }
  });

  test('engine rejects negative size limit', () {
    expect(
      () => processImageSync(Uint8List(0), const ImageSpec(targetBytes: -1)),
      throwsA(isA<ImageEngineException>()),
    );
  });

  test('smart plan rejects impossible single-axis dimension', () {
    final errors = validateFixRequest(const FixRequest(inputKind: FileKind.image, width: 50000001));
    expect(errors, contains('The requested dimensions are too large.'));
  });

  test('physical photo presets use nearest pixel at target dpi and fit actual sheet', () {
    final (w, h) = photoPresets.first.pixels(300);
    expect((w, h), (413, 531));
    final photo = img.Image(width: w, height: h);
    final sheet = composeSheet(photo, 1800, 1200, gap: 24);
    expect((sheet.sheet.width, sheet.sheet.height), (1800, 1200));
    expect(sheet.placed, 8);
  });
}
