// ignore_for_file: avoid_web_libraries_in_flutter, deprecated_member_use

import 'dart:html' as html;
import 'dart:typed_data';

Future<bool> triggerFileDownload(
  Uint8List bytes,
  String filename,
  String mimeType,
) async {
  final body = html.document.body;
  if (body == null) return false;
  final url = html.Url.createObjectUrlFromBlob(html.Blob([bytes], mimeType));
  final anchor = html.AnchorElement(href: url)
    ..download = filename
    ..style.display = 'none';

  body.append(anchor);
  try {
    anchor.click();
  } finally {
    anchor.remove();
    // The browser resolves the download asynchronously.
    Future<void>.delayed(const Duration(seconds: 1), () {
      html.Url.revokeObjectUrl(url);
    });
  }
  return true;
}
