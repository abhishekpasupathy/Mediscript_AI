// ignore_for_file: avoid_web_libraries_in_flutter, deprecated_member_use

import 'dart:convert';
import 'dart:html' as html;
import 'dart:typed_data';

void triggerFileDownload(Uint8List bytes, String filename, String mimeType) {
  final base64 = base64Encode(bytes);
  final anchor = html.AnchorElement(href: 'data:$mimeType;base64,$base64')
    ..download = filename
    ..style.display = 'none';

  html.document.body?.append(anchor);
  anchor.click();
  anchor.remove();
}
