import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:mediscriptai_app/scan_response.dart';

void main() {
  test('reads the scan data and preserves a valid empty list', () {
    final response = ScanResponse.fromHttp(
      200,
      utf8.encode('{"medicines":[],"ocr_confidence":92.0}'),
    );
    expect(response.medicines, isEmpty);
    expect(response.ocrConfidence, 92.0);
  });

  test('reports the server message for a rejected model result', () {
    expect(
      () => ScanResponse.fromHttp(
        502,
        utf8.encode('{"error":"The analysis result was invalid."}'),
      ),
      throwsA(
        isA<ScanApiError>().having(
          (error) => error.message,
          'message',
          'The analysis result was invalid.',
        ),
      ),
    );
  });

  test('keeps the fractional OCR score and reports missing voice', () {
    final response = ScanResponse.fromHttp(
      200,
      utf8.encode(
        '{"medicines":[{"name":"Example"}],"ocr_confidence":99.5,'
        '"voice_status":"unavailable"}',
      ),
    );
    expect(response.ocrConfidence, 99.5);
    expect(response.voiceNotice, 'Voice summary unavailable.');
  });

  test('reports source wording and the English voice fallback', () {
    final response = ScanResponse.fromHttp(
      200,
      utf8.encode(
        '{"medicines":[{"name":"Example"}],"voice_base64":"YQ==",'
        '"translation_status":"source_preserved","voice_language":"english"}',
      ),
    );
    expect(response.translationNotice, 'Some directions are shown as written.');
    expect(response.voiceNotice, 'Voice summary uses the original wording.');
  });

  test('reports the HTTP status for a non-JSON upstream error', () {
    expect(
      () => ScanResponse.fromHttp(503, utf8.encode('<html>Error</html>')),
      throwsA(
        isA<ScanApiError>().having(
          (error) => error.message,
          'message',
          contains('HTTP 503'),
        ),
      ),
    );
  });

  test('rejects missing result lists even on HTTP 200', () {
    expect(
      () => ScanResponse.fromHttp(200, utf8.encode('{}')),
      throwsFormatException,
    );
  });

  test('keeps incomplete lookup coverage alongside matching reports', () {
    final response = ScanResponse.fromHttp(
      200,
      utf8.encode(
        jsonEncode({
          'medicines': [
            {'name': 'Example A'},
            {'name': 'Example B'},
          ],
          'adverse_event_lookup': {
            'status': 'partial',
            'total_pairs': 3,
            'checked_pairs': 1,
            'summary':
                'openFDA lookup incomplete. Searched 1 of 3 medicine pairs.',
            'limitation': 'Counts do not establish an interaction.',
            'matches': [
              {
                'drugs': ['Example A', 'Example B'],
                'count': 2,
              },
            ],
          },
        }),
      ),
    );
    final lookup = response.adverseEventLookup!;
    expect(lookup.summary, startsWith('openFDA lookup incomplete.'));
    expect(lookup.matchLines, ['Example A + Example B: 2 matching reports']);
    expect(lookup.payload['checked_pairs'], 1);
  });

  test('legacy and malformed lookup data do not imply completed coverage', () {
    for (final lookup in [
      null,
      {'summary': 'All combinations checked'},
    ]) {
      final response = ScanResponse.fromHttp(
        200,
        utf8.encode(
          jsonEncode({
            'medicines': [
              {'name': 'Example'},
            ],
            'interactions': [
              {'severity': 'severe'},
            ],
            'adverse_event_lookup': lookup,
          }),
        ),
      );
      expect(response.medicines, hasLength(1));
      expect(response.adverseEventLookup, isNull);
    }
  });
}
