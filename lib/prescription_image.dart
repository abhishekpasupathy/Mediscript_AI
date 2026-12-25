import 'dart:math';
import 'dart:typed_data';

import 'package:image/image.dart' as img;

enum ImageQualityWarning {
  lowResolution('Low resolution. Move closer or upload a larger image.'),
  lowContrast('Low contrast. Use even lighting and avoid glare or shadows.'),
  possibleBlur(
    'The image may be blurry. Hold the camera steady and tap to focus.',
  ),
  marksAtEdge(
    'Marks touch the image edge. Check that the full prescription is visible.',
  );

  const ImageQualityWarning(this.message);
  final String message;
}

typedef PreparedPrescriptionImage = ({
  Uint8List bytes,
  List<ImageQualityWarning> warnings,
});
typedef ImageCrop = ({double left, double top, double right, double bottom});
typedef PrescriptionImageEdit = ({int degrees, ImageCrop? crop});
typedef PrescriptionEditorPreview = ({Uint8List bytes, int width, int height});

const PrescriptionImageEdit originalPrescriptionImage = (
  degrees: 0,
  crop: null,
);

PreparedPrescriptionImage preparePrescriptionImage(Uint8List bytes) {
  final image = _decodeUpright(bytes);
  if (image == null) return (bytes: bytes, warnings: const []);
  return _prepareUpload(image, originalBytes: bytes);
}

img.Image? _decodeUpright(Uint8List bytes) {
  final decoded = img.decodeImage(bytes);
  if (decoded == null) return null;
  final orientation = decoded.exif.imageIfd.orientation;
  return orientation == null || orientation == 1
      ? decoded
      : img.bakeOrientation(decoded);
}

PreparedPrescriptionImage _prepareUpload(
  img.Image image, {
  Uint8List? originalBytes,
}) {
  final warnings = assessImageQuality(image);
  const uploadMaxSide = 1500;
  final resized = max(image.width, image.height) > uploadMaxSide
      ? _resizeLongestSide(image, uploadMaxSide)
      : image;
  return (
    bytes: identical(resized, image) && originalBytes != null
        ? originalBytes
        : img.encodeJpg(resized, quality: 92),
    warnings: warnings,
  );
}

PreparedPrescriptionImage applyPrescriptionImageEdit(
  ({Uint8List bytes, PrescriptionImageEdit edit}) request,
) {
  if (request.edit == originalPrescriptionImage) {
    return preparePrescriptionImage(request.bytes);
  }
  final source = _decodeUpright(request.bytes);
  if (source == null) throw const FormatException('Cannot edit this image.');
  var image = _rotate(source, request.edit.degrees);
  if (request.edit.crop case final crop?) {
    if (![
          crop.left,
          crop.top,
          crop.right,
          crop.bottom,
        ].every((edge) => edge.isFinite && edge >= 0 && edge <= 1) ||
        crop.left >= crop.right ||
        crop.top >= crop.bottom) {
      throw const FormatException('Invalid crop selection.');
    }
    final left = (image.width * crop.left).floor();
    final top = (image.height * crop.top).floor();
    image = img.copyCrop(
      image,
      x: left,
      y: top,
      width: (image.width * crop.right).ceil() - left,
      height: (image.height * crop.bottom).ceil() - top,
    );
  }
  image.exif = img.ExifData();
  return _prepareUpload(image);
}

PrescriptionEditorPreview createPrescriptionEditorPreview(Uint8List bytes) {
  final image = _decodeUpright(bytes);
  if (image == null) throw const FormatException('Cannot edit this image.');
  final preview = max(image.width, image.height) > 800
      ? _resizeLongestSide(image, 800)
      : image;
  return _editorPreview(preview);
}

PrescriptionEditorPreview rotatePrescriptionEditorPreview(
  ({Uint8List bytes, int degrees}) request,
) {
  final image = img.decodePng(request.bytes);
  if (image == null) throw const FormatException('Cannot open image preview.');
  return _editorPreview(_rotate(image, request.degrees));
}

PrescriptionEditorPreview _editorPreview(img.Image image) =>
    (bytes: img.encodePng(image), width: image.width, height: image.height);

img.Image _rotate(img.Image image, int degrees) {
  if (degrees % 360 == 0) return image;
  // Generated margins should match paper instead of producing dark OCR edges.
  image.backgroundColor = img.ColorRgb8(255, 255, 255);
  return img.copyRotate(
    image,
    angle: degrees,
    interpolation: img.Interpolation.linear,
  );
}

List<ImageQualityWarning> assessImageQuality(img.Image image) {
  final warnings = <ImageQualityWarning>[];
  final longest = max(image.width, image.height);
  if (longest < 800 || min(image.width, image.height) < 450) {
    warnings.add(ImageQualityWarning.lowResolution);
  }

  const sampleMaxSide = 400;
  final sample = longest > sampleMaxSide
      ? _resizeLongestSide(image, sampleMaxSide)
      : image;
  final width = sample.width;
  final height = sample.height;
  final luminance = Uint8List(width * height);
  final histogram = List<int>.filled(256, 0);

  var index = 0;
  for (final pixel in sample) {
    // Composite transparent pixels over white, as in a document preview.
    final gray =
        (255 * (1 - pixel.aNormalized) +
                pixel.aNormalized * pixel.luminanceNormalized * 255)
            .round()
            .clamp(0, 255);
    luminance[index++] = gray;
    histogram[gray]++;
  }

  // Trim both tails so a handful of dark or bright pixels cannot mask poor contrast.
  final darkTone = _percentile(histogram, luminance.length, 1);
  final contrast = _percentile(histogram, luminance.length, 99) - darkTone;
  if (contrast < 45) {
    warnings.add(ImageQualityWarning.lowContrast);
    return warnings;
  }

  // Compare strong edges to weaker edges. Ignore flat pixels in the assessment.
  final weakThreshold = max(10, (contrast * 0.06).round());
  final strongThreshold = max(30, (contrast * 0.20).round());
  var edges = 0;
  var strongEdges = 0;
  for (var y = 0; y < height - 1; y++) {
    for (var x = 0; x < width - 1; x++) {
      final position = y * width + x;
      final edge = max(
        (luminance[position] - luminance[position + 1]).abs(),
        (luminance[position] - luminance[position + width]).abs(),
      );
      if (edge >= weakThreshold) edges++;
      if (edge >= strongThreshold) strongEdges++;
    }
  }
  if (edges >= max(20, luminance.length ~/ 500) && strongEdges * 4 < edges) {
    warnings.add(ImageQualityWarning.possibleBlur);
  }
  final darkThreshold = darkTone + (contrast * 0.30).round();
  if (_hasEdgeMarks(luminance, 0, 1, width, darkThreshold) ||
      _hasEdgeMarks(luminance, (height - 1) * width, 1, width, darkThreshold) ||
      _hasEdgeMarks(luminance, 0, width, height, darkThreshold) ||
      _hasEdgeMarks(luminance, width - 1, width, height, darkThreshold)) {
    warnings.add(ImageQualityWarning.marksAtEdge);
  }
  return warnings;
}

bool _hasEdgeMarks(
  Uint8List pixels,
  int start,
  int step,
  int length,
  int threshold,
) {
  var darkPixels = 0;
  var runs = 0;
  var inRun = false;
  for (var index = 0; index < length; index++) {
    final isDark = pixels[start + index * step] <= threshold;
    if (isDark) {
      darkPixels++;
      if (!inRun) runs++;
    }
    inRun = isDark;
  }
  // Repeated marks are useful; a solid border or a single shadow is ambiguous.
  return runs >= 3 && darkPixels * 50 >= length && darkPixels * 5 <= length * 2;
}

img.Image _resizeLongestSide(img.Image image, int size) {
  final scale = size / max(image.width, image.height);
  return img.copyResize(
    image,
    width: max(1, (image.width * scale).round()),
    height: max(1, (image.height * scale).round()),
    interpolation: img.Interpolation.average,
  );
}

int _percentile(List<int> histogram, int pixels, int percentile) {
  final target = (pixels * percentile / 100).ceil();
  var seen = 0;
  for (var tone = 0; tone < histogram.length; tone++) {
    seen += histogram[tone];
    if (seen >= target) return tone;
  }
  return 255;
}
