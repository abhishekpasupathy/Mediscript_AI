import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mediscriptai_app/ocr_evidence_panel.dart';

void main() {
  testWidgets('shows both OCR readings when the review panel expands', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: OcrEvidencePanel(
            evidence: {
              'selected_text': 'Example 50 mg',
              'alternate_text': 'Example 50 ng',
              'crop_jpeg_base64': '!',
            },
            retryCrop: (_) async => null,
          ),
        ),
      ),
    );
    expect(find.text('Example 50 ng'), findsNothing);
    await tester.tap(find.text('Review OCR evidence'));
    await tester.pumpAndSettle();
    expect(find.text('Selected OCR reading'), findsOneWidget);
    expect(find.text('Example 50 mg'), findsOneWidget);
    expect(find.text('Alternate OCR reading'), findsOneWidget);
    expect(find.text('Example 50 ng'), findsOneWidget);
    expect(find.textContaining('Source crop unavailable'), findsOneWidget);
  });

  testWidgets('targeted retry adds a third unverified reading', (tester) async {
    int requests = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: OcrEvidencePanel(
            evidence: const {
              'selected_text': 'Example 50 mg',
              'alternate_text': 'Example 50 ng',
              'crop_jpeg_base64':
                  'iVBORw0KGgoAAAANSUhEUgAAAAgAAAAECAIAAAA8r+mnAAAAFElEQVR4nGP8//8/AzbAhFWULAkAJt0DBd183KAAAAAASUVORK5CYII=',
            },
            retryCrop: (crop) async {
              requests++;
              expect(crop, isNotEmpty);
              return 'Example 50 ng';
            },
          ),
        ),
      ),
    );
    await tester.tap(find.text('Review OCR evidence'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Retry this line'));
    await tester.pumpAndSettle();
    expect(requests, 1);
    expect(find.text('Targeted OCR reading'), findsOneWidget);
    expect(find.text('Matches the alternate reading.'), findsOneWidget);
    expect(find.text('Example 50 ng'), findsNWidgets(2));
  });
}
