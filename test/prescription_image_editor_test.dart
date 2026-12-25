import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:mediscriptai_app/prescription_image.dart';
import 'package:mediscriptai_app/prescription_image_editor.dart';

void main() {
  testWidgets('dragging submits the selected crop in image coordinates', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(430, 600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final bytes = img.encodePng(img.Image(width: 200, height: 400));
    final result = Completer<PrescriptionImageEdit?>();
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () async {
                result.complete(
                  await showDialog<PrescriptionImageEdit>(
                    context: context,
                    builder: (_) => PrescriptionImageEditor(
                      originalBytes: bytes,
                      initialEdit: originalPrescriptionImage,
                    ),
                  ),
                );
              },
              child: const Text('Open editor'),
            ),
          ),
        ),
      ),
    );
    final area = find.byKey(const ValueKey('prescription crop area'));
    await tester.runAsync(() async {
      await tester.tap(find.text('Open editor'));
      for (
        var attempt = 0;
        attempt < 100 && area.evaluate().isEmpty;
        attempt++
      ) {
        await tester.pump(const Duration(milliseconds: 16));
        await Future<void>.delayed(const Duration(milliseconds: 10));
      }
    });
    await tester.pumpAndSettle();
    final bounds = tester.getRect(area);
    await tester.dragFrom(
      bounds.topLeft + Offset(bounds.width / 4, bounds.height / 4),
      Offset(bounds.width / 2, bounds.height / 2),
    );
    await tester.pump();
    final apply = find.widgetWithText(FilledButton, 'Apply to scan');
    await tester.ensureVisible(apply);
    await tester.pumpAndSettle();
    expect(tester.widget<FilledButton>(apply).onPressed, isNotNull);
    final edit = await tester.runAsync(() async {
      await tester.tap(apply);
      await tester.pumpAndSettle();
      return result.future.timeout(const Duration(seconds: 2));
    });
    expect(edit?.degrees, 0);
    expect(edit?.crop?.left, closeTo(0.25, 0.02));
    expect(edit?.crop?.right, closeTo(0.75, 0.02));
    expect(edit?.crop?.top, closeTo(0.25, 0.02));
    expect(edit?.crop?.bottom, closeTo(0.75, 0.02));
  });
}
