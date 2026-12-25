import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/material.dart';

class OcrEvidencePanel extends StatefulWidget {
  const OcrEvidencePanel({
    super.key,
    required this.evidence,
    required this.retryCrop,
  });

  final Map<String, dynamic>? evidence;
  final Future<String?> Function(Uint8List) retryCrop;

  @override
  State<OcrEvidencePanel> createState() => _OcrEvidencePanelState();
}

class _OcrEvidencePanelState extends State<OcrEvidencePanel> {
  bool _retrying = false;
  String? _retryReading;
  String? _retryMessage;

  Future<void> _retry(Uint8List crop) async {
    setState(() {
      _retrying = true;
      _retryMessage = null;
    });
    String? reading;
    String? message;
    try {
      reading = await widget.retryCrop(crop);
      if (reading == null) message = 'The retry found no single readable line.';
    } catch (_) {
      message = 'The OCR retry could not be completed.';
    }
    if (!mounted) return;
    setState(() {
      _retrying = false;
      _retryReading = reading;
      _retryMessage = message;
    });
  }

  @override
  Widget build(BuildContext context) {
    return ExpansionTile(
      tilePadding: EdgeInsets.zero,
      childrenPadding: const EdgeInsets.only(bottom: 8),
      title: const Text('Review OCR evidence'),
      expandedCrossAxisAlignment: CrossAxisAlignment.stretch,
      children: [Builder(builder: (_) => _buildDetails())],
    );
  }

  Widget _buildDetails() {
    final evidence = widget.evidence;
    final selected = evidence?['selected_text'];
    if (selected is! String || selected.trim().isEmpty) {
      return const Text(
        'No source line was linked. Refer to the uploaded image.',
      );
    }
    final alternate = evidence?['alternate_text'];
    final crop = _decodeCrop(evidence?['crop_jpeg_base64']);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Text('Compare these unverified OCR readings with the source.'),
        const SizedBox(height: 12),
        if (crop != null) ...[
          const Text('Source line used by OCR'),
          const SizedBox(height: 4),
          Image.memory(
            crop,
            fit: BoxFit.contain,
            height: 110,
            alignment: Alignment.centerLeft,
            semanticLabel: 'Image crop of the prescription line',
            errorBuilder: (_, _, _) => const Text('Source crop unavailable.'),
          ),
        ] else
          const Text('Source crop unavailable. Refer to the uploaded image.'),
        const SizedBox(height: 12),
        const Text('Selected OCR reading'),
        SelectableText(selected),
        const SizedBox(height: 8),
        if (alternate is String && alternate.trim().isNotEmpty) ...[
          const Text('Alternate OCR reading'),
          SelectableText(alternate),
        ] else
          const Text('No matching alternate OCR reading.'),
        if (crop != null && _retryReading == null) ...[
          const SizedBox(height: 8),
          Align(
            alignment: Alignment.centerLeft,
            child: OutlinedButton.icon(
              onPressed: _retrying ? null : () => _retry(crop),
              icon: const Icon(Icons.refresh),
              label: Text(_retrying ? 'Retrying line…' : 'Retry this line'),
            ),
          ),
        ],
        if (_retryMessage != null) Text(_retryMessage!),
        if (_retryReading case final String reading) ...[
          const SizedBox(height: 8),
          const Text('Targeted OCR reading'),
          SelectableText(reading),
          Text(_comparison(reading, selected, alternate)),
        ],
      ],
    );
  }

  String _comparison(String reading, String selected, Object? alternate) {
    String normalize(String value) =>
        value.trim().replaceAll(RegExp(r'\s+'), ' ');
    final retry = normalize(reading);
    if (retry == normalize(selected)) return 'Matches the selected reading.';
    if (alternate is String && alternate.trim().isNotEmpty) {
      return retry == normalize(alternate)
          ? 'Matches the alternate reading.'
          : 'Differs from both earlier readings.';
    }
    return 'Differs from the selected reading.';
  }

  Uint8List? _decodeCrop(Object? value) {
    if (value is! String || value.isEmpty) return null;
    try {
      return base64Decode(value);
    } on FormatException {
      return null;
    }
  }
}
