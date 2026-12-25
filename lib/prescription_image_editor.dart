import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';

import 'prescription_image.dart';

class PrescriptionImageEditor extends StatefulWidget {
  const PrescriptionImageEditor({
    super.key,
    required this.originalBytes,
    required this.initialEdit,
  });

  final Uint8List originalBytes;
  final PrescriptionImageEdit initialEdit;

  @override
  State<PrescriptionImageEditor> createState() =>
      _PrescriptionImageEditorState();
}

class _PrescriptionImageEditorState extends State<PrescriptionImageEditor> {
  PrescriptionEditorPreview? _originalPreview;
  PrescriptionEditorPreview? _preview;
  ImageCrop? _crop;
  ImageCrop? _draft;
  Offset? _origin;
  late int _turn;
  late int _tilt;
  int _renderedAngle = 0;
  bool _working = true;
  bool _failed = false;

  int get _angle => (_turn + _tilt) % 360;
  bool get _ready => !_working && !_failed && _angle == _renderedAngle;

  @override
  void initState() {
    super.initState();
    final edit = widget.initialEdit;
    _turn = (edit.degrees / 90).round() * 90;
    _tilt = edit.degrees - _turn;
    _crop = edit.crop;
    _loadPreview();
  }

  Future<void> _loadPreview() async {
    try {
      _originalPreview = await compute(
        createPrescriptionEditorPreview,
        widget.originalBytes,
      );
      if (mounted) await _renderAngle();
    } catch (_) {
      if (mounted) setState(() => _failed = true);
    }
  }

  Future<void> _renderAngle({bool clearCrop = false}) async {
    final original = _originalPreview;
    if (original == null) return;
    final angle = _angle;
    setState(() {
      _working = true;
      _failed = false;
      if (clearCrop) _crop = null;
    });
    try {
      final preview = angle == 0
          ? original
          : await compute(rotatePrescriptionEditorPreview, (
              bytes: original.bytes,
              degrees: angle,
            ));
      if (!mounted) return;
      setState(() {
        _preview = preview;
        _renderedAngle = angle;
        _working = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _working = false;
        _failed = true;
      });
    }
  }

  Offset _normalized(Offset point, Size size) => Offset(
    (point.dx / size.width).clamp(0.0, 1.0),
    (point.dy / size.height).clamp(0.0, 1.0),
  );

  @override
  Widget build(BuildContext context) {
    final preview = _preview;
    return Dialog(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 720),
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                'Crop and straighten',
                style: Theme.of(context).textTheme.titleLarge,
              ),
              const SizedBox(height: 8),
              const Text(
                'Adjust rotation first, then drag around every medicine line you want to scan.',
              ),
              const SizedBox(height: 12),
              if (_failed)
                const Text('This image could not be opened in the editor.')
              else if (preview == null)
                const Center(child: CircularProgressIndicator())
              else
                _cropPreview(preview),
              if (preview != null) ...[
                const SizedBox(height: 8),
                Wrap(
                  spacing: 8,
                  runSpacing: 4,
                  children: [
                    OutlinedButton.icon(
                      onPressed: _ready
                          ? () {
                              _turn -= 90;
                              _renderAngle(clearCrop: true);
                            }
                          : null,
                      icon: const Icon(Icons.rotate_left),
                      label: const Text('Rotate left'),
                    ),
                    OutlinedButton.icon(
                      onPressed: _ready
                          ? () {
                              _turn += 90;
                              _renderAngle(clearCrop: true);
                            }
                          : null,
                      icon: const Icon(Icons.rotate_right),
                      label: const Text('Rotate right'),
                    ),
                    TextButton(
                      onPressed: _working
                          ? null
                          : () {
                              _turn = _tilt = 0;
                              _renderAngle(clearCrop: true);
                            },
                      child: const Text('Restore full image'),
                    ),
                  ],
                ),
                Text('Straighten: $_tilt°'),
                Slider(
                  min: -15,
                  max: 15,
                  divisions: 30,
                  label: '$_tilt°',
                  value: _tilt.toDouble(),
                  onChanged: _working || _failed
                      ? null
                      : (value) => setState(() => _tilt = value.round()),
                  onChangeEnd: (_) {
                    if (_angle != _renderedAngle) _renderAngle(clearCrop: true);
                  },
                ),
              ],
              Wrap(
                alignment: WrapAlignment.end,
                spacing: 8,
                children: [
                  TextButton(
                    onPressed: () => Navigator.of(context).pop(),
                    child: const Text('Cancel'),
                  ),
                  FilledButton(
                    onPressed: _ready
                        ? () => Navigator.of(
                            context,
                          ).pop((degrees: _angle, crop: _crop))
                        : null,
                    child: const Text('Apply to scan'),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _cropPreview(PrescriptionEditorPreview preview) {
    final maxHeight = min(430.0, MediaQuery.sizeOf(context).height * 0.48);
    return LayoutBuilder(
      builder: (context, constraints) {
        final scale = min(
          constraints.maxWidth / preview.width,
          maxHeight / preview.height,
        );
        final size = Size(preview.width * scale, preview.height * scale);
        void start(DragStartDetails details) {
          _origin = _normalized(details.localPosition, size);
        }

        void update(DragUpdateDetails details) {
          final origin = _origin;
          if (origin == null) return;
          final end = _normalized(details.localPosition, size);
          setState(
            () => _draft = (
              left: min(origin.dx, end.dx),
              top: min(origin.dy, end.dy),
              right: max(origin.dx, end.dx),
              bottom: max(origin.dy, end.dy),
            ),
          );
        }

        void finish(DragEndDetails _) => setState(() {
          final draft = _draft;
          if (draft != null &&
              draft.right - draft.left >= 0.03 &&
              draft.bottom - draft.top >= 0.03) {
            _crop = draft;
          }
          _draft = null;
          _origin = null;
        });

        void cancel() => setState(() {
          _draft = null;
          _origin = null;
        });

        return Center(
          child: SizedBox.fromSize(
            size: size,
            child: GestureDetector(
              key: const ValueKey('prescription crop area'),
              dragStartBehavior: DragStartBehavior.down,
              onHorizontalDragStart: _ready ? start : null,
              onHorizontalDragUpdate: _ready ? update : null,
              onHorizontalDragEnd: _ready ? finish : null,
              onHorizontalDragCancel: _ready ? cancel : null,
              onVerticalDragStart: _ready ? start : null,
              onVerticalDragUpdate: _ready ? update : null,
              onVerticalDragEnd: _ready ? finish : null,
              onVerticalDragCancel: _ready ? cancel : null,
              child: Stack(
                fit: StackFit.expand,
                children: [
                  Image.memory(
                    preview.bytes,
                    fit: BoxFit.fill,
                    semanticLabel: 'Image to crop',
                  ),
                  CustomPaint(painter: _CropOverlay(_draft ?? _crop)),
                  if (_working)
                    const Center(child: CircularProgressIndicator()),
                ],
              ),
            ),
          ),
        );
      },
    );
  }
}

class _CropOverlay extends CustomPainter {
  _CropOverlay(this.crop);

  final ImageCrop? crop;

  @override
  void paint(Canvas canvas, Size size) {
    final area = crop;
    if (area == null) return;
    final bounds = Rect.fromLTRB(
      area.left * size.width,
      area.top * size.height,
      area.right * size.width,
      area.bottom * size.height,
    );
    final shade = Path()
      ..fillType = PathFillType.evenOdd
      ..addRect(Offset.zero & size)
      ..addRect(bounds);
    canvas.drawPath(shade, Paint()..color = Colors.black54);
    canvas.drawRect(
      bounds,
      Paint()
        ..color = Colors.cyanAccent
        ..strokeWidth = 2
        ..style = PaintingStyle.stroke,
    );
  }

  @override
  bool shouldRepaint(covariant _CropOverlay oldDelegate) =>
      oldDelegate.crop != crop;
}
