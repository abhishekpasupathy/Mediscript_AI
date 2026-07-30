import 'dart:typed_data';

void triggerFileDownload(Uint8List bytes, String filename, String mimeType) {
  throw UnsupportedError('File download is only available on web.');
}
