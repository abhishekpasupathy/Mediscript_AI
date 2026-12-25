import 'package:flutter/services.dart';

const _reportExport = MethodChannel('mediscript/report_export');

Future<bool> triggerFileDownload(
  Uint8List bytes,
  String filename,
  String mimeType,
) async {
  return await _reportExport.invokeMethod<bool>('save', {
        'bytes': bytes,
        'filename': filename,
        'mimeType': mimeType,
      }) ??
      false;
}
