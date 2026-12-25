import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:mediscriptai_app/prescription_image.dart';

img.Image _page({
  int width = 1000,
  int height = 800,
  int foreground = 15,
  int background = 245,
}) {
  final page = img.Image(width: width, height: height);
  img.fill(page, color: img.ColorRgb8(background, background, background));
  const left = 40;
  for (var y = 60; y < height - 60; y += 45) {
    for (var x = left; x < width - 60; x += 28) {
      img.fillRect(
        page,
        x1: x,
        y1: y,
        x2: x + 13,
        y2: y + 19,
        color: img.ColorRgb8(foreground, foreground, foreground),
      );
    }
  }
  return page;
}

void main() {
  test('a sharp and well-contrasted image gets no warnings', () {
    expect(assessImageQuality(_page()), isEmpty);
  });

  test('resolution is checked on the submitted image', () {
    final bytes = img.encodePng(_page(width: 364, height: 500));
    final prepared = preparePrescriptionImage(bytes);
    expect(prepared.bytes, same(bytes));
    expect(prepared.warnings, contains(ImageQualityWarning.lowResolution));
  });

  test('faint strokes are flagged for low contrast', () {
    final warnings = assessImageQuality(_page(foreground: 220));
    expect(warnings, [ImageQualityWarning.lowContrast]);
  });

  test('blurred strokes with enough contrast are flagged for blur', () {
    final blurred = img.gaussianBlur(_page(), radius: 13);
    expect(
      assessImageQuality(blurred),
      contains(ImageQualityWarning.possibleBlur),
    );
  });

  test('separate dark marks at the edge produce a framing warning', () {
    final page = _page();
    for (final x in [50, 80, 110, 140]) {
      img.fillRect(
        page,
        x1: x,
        y1: 0,
        x2: x + 13,
        y2: 19,
        color: img.ColorRgb8(15, 15, 15),
      );
    }
    expect(assessImageQuality(page), contains(ImageQualityWarning.marksAtEdge));
  });

  test('large images keep their aspect ratio when prepared for upload', () {
    final prepared = preparePrescriptionImage(
      img.encodePng(_page(width: 1000, height: 2000)),
    );
    final result = img.decodeJpg(prepared.bytes)!;
    expect(result.width, 750);
    expect(result.height, 1500);
    expect(prepared.warnings, isEmpty);
  });

  test('crop bounds select the intended part of the original image', () {
    final page = img.Image(width: 800, height: 1000);
    img.fill(page, color: img.ColorRgb8(255, 255, 255));
    img.fillRect(
      page,
      x1: 200,
      y1: 250,
      x2: 599,
      y2: 749,
      color: img.ColorRgb8(30, 60, 120),
    );
    final bytes = img.encodePng(page);
    final result = applyPrescriptionImageEdit((
      bytes: bytes,
      edit: (
        degrees: 0,
        crop: (left: 0.25, top: 0.25, right: 0.75, bottom: 0.75),
      ),
    ));
    final cropped = img.decodeJpg(result.bytes)!;
    expect((cropped.width, cropped.height), (400, 500));
    expect(cropped.getPixel(200, 250).r, closeTo(30, 4));
    expect(
      applyPrescriptionImageEdit((
        bytes: bytes,
        edit: originalPrescriptionImage,
      )).bytes,
      same(bytes),
    );
  });

  test(
    'quarter-turn precedes cropping and preview uses the same orientation',
    () {
      final page = img.Image(width: 600, height: 400);
      img.fill(page, color: img.ColorRgb8(255, 255, 255));
      img.fillRect(
        page,
        x1: 0,
        y1: 0,
        x2: 299,
        y2: 399,
        color: img.ColorRgb8(0, 0, 0),
      );
      final bytes = img.encodePng(page);
      final preview = createPrescriptionEditorPreview(bytes);
      final rotatedPreview = rotatePrescriptionEditorPreview((
        bytes: preview.bytes,
        degrees: 90,
      ));
      expect((rotatedPreview.width, rotatedPreview.height), (400, 600));
      final result = applyPrescriptionImageEdit((
        bytes: bytes,
        edit: (degrees: 90, crop: (left: 0, top: 0, right: 1, bottom: 0.5)),
      ));
      final cropped = img.decodeJpg(result.bytes)!;
      expect((cropped.width, cropped.height), (400, 300));
      expect(cropped.getPixel(200, 150).luminance, lessThan(15));
    },
  );

  test('straightening fills rotation margins with white', () {
    final result = applyPrescriptionImageEdit((
      bytes: img.encodePng(_page()),
      edit: (degrees: 8, crop: null),
    ));
    final straightened = img.decodeJpg(result.bytes)!;
    expect(straightened.width, greaterThan(1000));
    expect(straightened.getPixel(0, 0).luminance, greaterThan(240));
  });
}
