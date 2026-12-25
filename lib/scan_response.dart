import 'dart:convert';

class ScanApiError implements Exception {
  const ScanApiError(this.message);

  final String message;
}

class AdverseEventLookup {
  const AdverseEventLookup._(
    this.payload,
    this.summary,
    this.limitation,
    this.matchLines,
  );

  final Map<String, dynamic> payload;
  final String summary;
  final String limitation;
  final List<String> matchLines;

  static AdverseEventLookup? read(Object? value) {
    if (value is! Map<String, dynamic>) return null;
    final summary = value['summary'];
    final limitation = value['limitation'];
    final matches = value['matches'];
    if (summary is! String || limitation is! String || matches is! List) {
      return null;
    }

    final lines = <String>[];
    for (final match in matches) {
      if (match is! Map<String, dynamic>) return null;
      final drugs = match['drugs'];
      final count = match['count'];
      if (drugs is! List ||
          drugs.length != 2 ||
          drugs.any((drug) => drug is! String) ||
          count is! int ||
          count < 1) {
        return null;
      }
      final noun = count == 1 ? 'report' : 'reports';
      lines.add('${drugs.join(' + ')}: $count matching $noun');
    }
    return AdverseEventLookup._(value, summary, limitation, lines);
  }
}

class ScanResponse {
  const ScanResponse({
    required this.medicines,
    this.adverseEventLookup,
    this.ocrConfidence,
    this.voiceBase64,
    this.voiceStatus,
    this.translationStatus,
    this.voiceLanguage,
  });

  final List<Map<String, dynamic>> medicines;
  final AdverseEventLookup? adverseEventLookup;
  final num? ocrConfidence;
  final String? voiceBase64;
  final String? voiceStatus;
  final String? translationStatus;
  final String? voiceLanguage;

  String? get translationNotice => switch (translationStatus) {
    'unavailable' =>
      'Translation unavailable for some directions. Original wording is shown where needed.',
    'source_preserved' => 'Some directions are shown as written.',
    _ => null,
  };

  String? get voiceNotice {
    if (medicines.isEmpty) return null;
    if (voiceBase64 != null) {
      return translationNotice != null && voiceLanguage == 'english'
          ? 'Voice summary uses the original wording.'
          : null;
    }
    if (voiceStatus == 'no_verified_directions') {
      return 'No verified directions are available for voice playback.';
    }
    return 'Voice summary unavailable.';
  }

  factory ScanResponse.fromHttp(int status, List<int> bytes) {
    Object? data;
    try {
      data = jsonDecode(utf8.decode(bytes));
    } on FormatException {
      if (status == 200) rethrow;
    }

    if (status != 200 || (data is Map && data.containsKey('error'))) {
      final error = data is Map ? data['error'] : null;
      throw ScanApiError(
        error is String && error.trim().isNotEmpty
            ? error
            : 'Prescription scan failed (HTTP $status).',
      );
    }
    if (data is! Map<String, dynamic>) {
      throw const FormatException('Expected a scan response object.');
    }
    final confidence = data['ocr_confidence'];
    final audio = data['voice_base64'];
    final voiceStatus = data['voice_status'];
    final translationStatus = data['translation_status'];
    final voiceLanguage = data['voice_language'];
    if ((confidence != null && confidence is! num) ||
        (audio != null && audio is! String) ||
        (voiceStatus != null && voiceStatus is! String) ||
        (translationStatus != null && translationStatus is! String) ||
        (voiceLanguage != null && voiceLanguage is! String)) {
      throw const FormatException('Invalid scan metadata.');
    }
    return ScanResponse(
      medicines: _readObjects(data['medicines']),
      adverseEventLookup: AdverseEventLookup.read(data['adverse_event_lookup']),
      ocrConfidence: confidence as num?,
      voiceBase64: audio as String?,
      voiceStatus: voiceStatus as String?,
      translationStatus: translationStatus as String?,
      voiceLanguage: voiceLanguage as String?,
    );
  }

  static List<Map<String, dynamic>> _readObjects(Object? value) {
    if (value is! List || value.any((item) => item is! Map<String, dynamic>)) {
      throw const FormatException('Invalid scan result list.');
    }
    return List<Map<String, dynamic>>.from(value);
  }
}
