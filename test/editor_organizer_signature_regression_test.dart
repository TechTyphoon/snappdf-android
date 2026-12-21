import 'dart:typed_data';
import 'dart:ui';

import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:snappdf/features/editor/editor_model.dart';
import 'package:snappdf/features/organize/organizer_model.dart';
import 'package:snappdf/features/signature/signature_processing.dart';

void main() {
  group('organizer output geometry', () {
    test('rotating a cropped page keeps the physical crop and undo restores prior state', () {
      final margins = [0.1, 0.2, 0.3, 0.05];
      final m = OrganizerModel(2)..setCrop({0}, margins);
      expect(m.pages.first.visibleSize(100, 200).$1, closeTo(60, 0.001));
      expect(m.pages.first.visibleSize(100, 200).$2, closeTo(150, 0.001));
      margins[0] = 0.9; // Editing the input list cannot modify committed state.
      m.rotate({0}, 90);
      expect(m.pages.first.crop, [0.05, 0.1, 0.2, 0.3]);
      final (w, h) = m.pages.first.visibleSize(100, 200);
      expect(w, closeTo(150, 0.001));
      expect(h, closeTo(60, 0.001));
      m.undo();
      expect(m.pages.first.crop, [0.1, 0.2, 0.3, 0.05]);
      m.redo();
      expect(m.pages.first.rotate, 90);
      m.rotate({0}, -90);
      expect(m.pages.first.crop, [0.1, 0.2, 0.3, 0.05]);
      expect(m.pages[1].crop, isNull);
    });

    test('rotated blank page dimensions swap, invalid crop is rejected', () {
      final m = OrganizerModel(1)..insertBlank(1, 300, 400);
      final id = m.pages.last.id;
      m.rotate({id}, 90);
      expect(m.pages.last.visibleSize(300, 400), (400.0, 300.0));
      expect(() => m.setCrop({0}, [0.5, 0, 0.5, 0]), throwsArgumentError);
      expect(() => m.setCrop({0}, [0, double.nan, 0, 0]), throwsArgumentError);
      expect(m.pages.first.crop, isNull);
    });

    test('stale page ids do not create spurious history', () {
      final m = OrganizerModel(1);
      m.rotate({2}, 90);
      m.delete({2});
      m.duplicate({2});
      m.setCrop({2}, [0.1, 0, 0, 0]);
      expect(m.canUndo, isFalse);
      expect(m.isModified, isFalse);
    });
  });

  test('redaction stays on visible page after move and resize', () {
    const page = Size(100, 200);
    expect(fitRectOnPage(const Rect.fromLTWH(-30, 190, 40, 30), page), const Rect.fromLTWH(0, 170, 40, 30));
    expect(
      fitRectOnPage(resizeFromCorner(const Rect.fromLTWH(10, 20, 40, 50), const Offset(200, 300)), page),
      const Rect.fromLTWH(0, 0, 100, 200),
    );
  });

  test('blank signature is rejected rather than exported as valid empty PNG', () async {
    final blank = img.Image(width: 64, height: 64);
    img.fill(blank, color: img.ColorRgb8(255, 255, 255));
    expect(hasVisibleInk(cleanSignatureImage(blank, const SignatureCleanup())), isFalse);
    await expectLater(
      cleanSignature(Uint8List.fromList(img.encodePng(blank)), const SignatureCleanup()),
      throwsException,
    );
    img.fillRect(blank, x1: 10, y1: 20, x2: 45, y2: 24, color: img.ColorRgb8(0, 0, 0));
    final bytes = await cleanSignature(Uint8List.fromList(img.encodePng(blank)), const SignatureCleanup());
    final cleaned = img.decodePng(bytes)!;
    expect(hasVisibleInk(cleaned), isTrue);
    expect(cleaned.getPixel(0, 0).a, 0);
  });
}
