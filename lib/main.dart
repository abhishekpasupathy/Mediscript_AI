import 'dart:async';
import 'dart:convert';
import 'dart:math';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import 'package:http/http.dart' as http;
import 'dart:io' show Platform;
import 'package:audioplayers/audioplayers.dart';

import 'download_helper_stub.dart'
    if (dart.library.html) 'download_helper_web.dart';
import 'scan_response.dart';
import 'ocr_evidence_panel.dart';
import 'prescription_image.dart';
import 'prescription_image_editor.dart';

const String _configuredBaseUrl = String.fromEnvironment(
  'MEDISCRIPT_API_BASE_URL',
);

String get kBaseUrl {
  if (_configuredBaseUrl.isNotEmpty) return _configuredBaseUrl;
  if (kIsWeb) return "http://localhost:8000";
  if (Platform.isAndroid) return "http://10.0.2.2:8000";
  return "http://127.0.0.1:8000";
}

bool get _supportsCamera => kIsWeb || Platform.isIOS || Platform.isAndroid;

const Color kBg = Color(0xFF050A18);
const Color kBg2 = Color(0xFF0D1425);
const Color kCyan = Color(0xFF00F5FF);
const Color kGreen = Color(0xFF00FF9D);
const Color kPurple = Color(0xFF7C3AED);
const Color kCardBg = Color(0xFF0F1E35);
const Color kGlass = Color(0x1A00F5FF);
const Color kPink = Color(0xFFFF6B9D);
const Color kAmber = Color(0xFFFFB347);
const Color kRed = Color(0xFFFF4B4B);

void main() => runApp(const MediScriptApp());

class MediScriptApp extends StatelessWidget {
  const MediScriptApp({super.key});
  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      debugShowCheckedModeBanner: false,
      title: 'MediScript AI',
      theme: ThemeData(
        useMaterial3: true,
        brightness: Brightness.dark,
        scaffoldBackgroundColor: kBg,
      ),
      home: const HomePage(),
    );
  }
}

class Particle {
  double x, y, vx, vy, radius, opacity;
  Particle({
    required this.x,
    required this.y,
    required this.vx,
    required this.vy,
    required this.radius,
    required this.opacity,
  });
}

class ParticlePainter extends CustomPainter {
  final List<Particle> particles;
  ParticlePainter(this.particles);
  @override
  void paint(Canvas canvas, Size size) {
    for (final p in particles) {
      canvas.drawCircle(
        Offset(p.x, p.y),
        p.radius,
        Paint()..color = kCyan.withValues(alpha: p.opacity),
      );
    }
  }

  @override
  bool shouldRepaint(ParticlePainter _) => true;
}

class ScanLinePainter extends CustomPainter {
  final double progress;
  ScanLinePainter(this.progress);
  @override
  void paint(Canvas canvas, Size size) {
    final y = size.height * progress;
    canvas.drawLine(
      Offset(0, y),
      Offset(size.width, y),
      Paint()
        ..color = kGreen.withValues(alpha: 0.8)
        ..strokeWidth = 2,
    );
  }

  @override
  bool shouldRepaint(ScanLinePainter o) => o.progress != progress;
}

class GridPainter extends CustomPainter {
  @override
  void paint(Canvas canvas, Size size) {
    final p = Paint()
      ..color = kCyan.withValues(alpha: 0.03)
      ..strokeWidth = 0.5;
    for (double x = 0; x < size.width; x += 30) {
      canvas.drawLine(Offset(x, 0), Offset(x, size.height), p);
    }
    for (double y = 0; y < size.height; y += 30) {
      canvas.drawLine(Offset(0, y), Offset(size.width, y), p);
    }
  }

  @override
  bool shouldRepaint(GridPainter _) => false;
}

class BracketPainter extends CustomPainter {
  final Color color;
  final double thickness;
  const BracketPainter(this.color, this.thickness);
  @override
  void paint(Canvas canvas, Size size) {
    canvas.drawPath(
      Path()
        ..moveTo(0, size.height)
        ..lineTo(0, 0)
        ..lineTo(size.width, 0),
      Paint()
        ..color = color
        ..strokeWidth = thickness
        ..style = PaintingStyle.stroke,
    );
  }

  @override
  bool shouldRepaint(BracketPainter _) => false;
}

class HomePage extends StatefulWidget {
  const HomePage({super.key});
  @override
  State<HomePage> createState() => _HomePageState();
}

class _HomePageState extends State<HomePage> with TickerProviderStateMixin {
  Uint8List? _imageBytes;
  Uint8List? _originalImageBytes;
  PrescriptionImageEdit _imageEdit = originalPrescriptionImage;
  List<ImageQualityWarning> _imageWarnings = const [];
  bool _preparingImage = false;
  bool _loading = false;
  bool _emptyScan = false;
  String? _errorMessage;
  List<Map<String, dynamic>> _medicines = [];
  AdverseEventLookup? _adverseEventLookup;
  num? _ocrConfidence;
  String? _voiceNotice;
  String? _translationNotice;
  String? _translationStatus;
  String _selectedLanguage = 'english';
  final AudioPlayer _audioPlayer = AudioPlayer();
  bool get _imageBusy => _loading || _preparingImage;

  final ImagePicker _picker = ImagePicker();
  final List<Particle> _particles = [];
  final Random _rng = Random();
  Size _screenSize = Size.zero;

  late AnimationController _particleCtrl, _scanCtrl, _resultCtrl;
  late Animation<double> _scanAnim;

  @override
  void initState() {
    super.initState();
    _particleCtrl =
        AnimationController(
            vsync: this,
            duration: const Duration(milliseconds: 50),
          )
          ..addListener(_updateParticles)
          ..repeat();
    _scanCtrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1800),
    );
    _scanAnim = CurvedAnimation(parent: _scanCtrl, curve: Curves.easeInOut);
    _resultCtrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 900),
    );
  }

  void _updateParticles() {
    if (!mounted || _screenSize == Size.zero) return;
    for (final p in _particles) {
      p.x += p.vx;
      p.y += p.vy;
      if (p.x < 0) p.x = _screenSize.width;
      if (p.x > _screenSize.width) p.x = 0;
      if (p.y < 0) p.y = _screenSize.height;
      if (p.y > _screenSize.height) p.y = 0;
    }
    setState(() {});
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _screenSize = MediaQuery.of(context).size;
    if (_particles.isEmpty) {
      for (int i = 0; i < 40; i++) {
        _particles.add(
          Particle(
            x: _rng.nextDouble() * _screenSize.width,
            y: _rng.nextDouble() * _screenSize.height,
            vx: (_rng.nextDouble() - 0.5) * 0.6,
            vy: (_rng.nextDouble() - 0.5) * 0.6,
            radius: _rng.nextDouble() * 2 + 0.5,
            opacity: _rng.nextDouble() * 0.4 + 0.08,
          ),
        );
      }
    }
  }

  @override
  void dispose() {
    _particleCtrl.dispose();
    _scanCtrl.dispose();
    _resultCtrl.dispose();
    _audioPlayer.dispose();
    super.dispose();
  }

  Future<void> _pickImage(ImageSource source) async {
    if (_imageBusy) return;
    setState(() => _preparingImage = true);
    try {
      final picked = await _picker.pickImage(
        source: source,
        requestFullMetadata: false,
      );
      if (picked == null || !mounted) return;
      final original = await picked.readAsBytes();
      final image = await compute(preparePrescriptionImage, original);
      if (!mounted) return;
      _setScanImage(original, image, originalPrescriptionImage);
    } catch (_) {
      if (mounted) {
        setState(() => _errorMessage = "Could not open the selected image.");
      }
    } finally {
      if (mounted) setState(() => _preparingImage = false);
    }
  }

  void _setScanImage(
    Uint8List original,
    PreparedPrescriptionImage image,
    PrescriptionImageEdit edit,
  ) {
    setState(() {
      _originalImageBytes = original;
      _imageBytes = image.bytes;
      _imageEdit = edit;
      _imageWarnings = image.warnings;
      _errorMessage = null;
      _emptyScan = false;
      _medicines = [];
      _adverseEventLookup = null;
      _ocrConfidence = null;
      _voiceNotice = null;
      _translationNotice = null;
      _translationStatus = null;
    });
    _resultCtrl.reset();
  }

  Future<void> _editImage() async {
    final original = _originalImageBytes;
    if (original == null || _imageBusy) return;
    final edit = await showDialog<PrescriptionImageEdit>(
      context: context,
      builder: (_) => PrescriptionImageEditor(
        originalBytes: original,
        initialEdit: _imageEdit,
      ),
    );
    if (!mounted || edit == null || edit == _imageEdit || _imageBusy) return;
    setState(() => _preparingImage = true);
    try {
      final image = await compute(applyPrescriptionImageEdit, (
        bytes: original,
        edit: edit,
      ));
      if (mounted) _setScanImage(original, image, edit);
    } catch (_) {
      if (mounted) {
        setState(() => _errorMessage = 'Could not apply the image edit.');
      }
    } finally {
      if (mounted) setState(() => _preparingImage = false);
    }
  }

  Future<void> _downloadReport() async {
    if (_medicines.isEmpty) return;
    setState(() => _errorMessage = null);
    try {
      final reportData = {
        "medicines": [
          for (final medicine in _medicines)
            Map<String, dynamic>.of(medicine)..remove('review_evidence'),
        ],
        "adverse_event_lookup": _adverseEventLookup?.payload,
        "ocr_confidence": _ocrConfidence,
        "translation_status": _translationStatus,
      };
      final response = await http.post(
        Uri.parse("$kBaseUrl/generate-pdf"),
        headers: {"Content-Type": "application/json"},
        body: jsonEncode(reportData),
      );
      if (!mounted) return;
      if (response.statusCode == 200) {
        await _downloadPdfBytes(response.bodyBytes);
      } else {
        var message = "PDF generation failed (${response.statusCode})";
        if (response.headers['content-type']?.contains('application/json') ??
            false) {
          final data = jsonDecode(response.body);
          if (data is Map<String, dynamic> && data['error'] is String) {
            message = data['error'] as String;
          }
        }
        setState(() => _errorMessage = message);
      }
    } catch (_) {
      if (!mounted) return;
      setState(() => _errorMessage = "PDF download failed.");
    }
  }

  Future<void> _downloadPdfBytes(Uint8List bytes) async {
    final saved = await triggerFileDownload(
      bytes,
      'MediScript_Report_${DateTime.now().millisecondsSinceEpoch}.pdf',
      'application/pdf',
    );
    if (!mounted || !saved) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(kIsWeb ? 'Report download started.' : 'Report saved.'),
      ),
    );
  }

  Future<void> _sendToAPI() async {
    if (_imageBusy) return;
    final image = _imageBytes;
    if (image == null) {
      setState(() => _errorMessage = "SCAN TARGET REQUIRED");
      return;
    }
    setState(() {
      _loading = true;
      _emptyScan = false;
      _errorMessage = null;
      _medicines = [];
      _adverseEventLookup = null;
      _ocrConfidence = null;
      _voiceNotice = null;
      _translationNotice = null;
      _translationStatus = null;
    });
    _scanCtrl.repeat();
    final client = http.Client();
    try {
      final req = http.MultipartRequest('POST', Uri.parse("$kBaseUrl/analyze"));
      req.fields['lang'] = _selectedLanguage;
      req.fields['include_voice'] = 'true'; // Request voice output

      req.files.add(
        http.MultipartFile.fromBytes('file', image, filename: 'prescription'),
      );

      final response = await client
          .send(req)
          .then(http.Response.fromStream)
          .timeout(const Duration(seconds: 120));
      final result = ScanResponse.fromHttp(
        response.statusCode,
        response.bodyBytes,
      );
      if (!mounted) return;
      setState(() {
        _medicines = result.medicines;
        _adverseEventLookup = result.adverseEventLookup;
        _emptyScan = result.medicines.isEmpty;
        _ocrConfidence = result.ocrConfidence;
        _voiceNotice = result.voiceNotice;
        _translationNotice = result.translationNotice;
        _translationStatus = result.translationStatus;
      });
      if (_medicines.isNotEmpty) {
        _resultCtrl.reset();
        _resultCtrl.forward();
      }

      final voice = result.voiceBase64;
      if (_medicines.isNotEmpty && voice != null) {
        try {
          await _audioPlayer.play(BytesSource(base64Decode(voice)));
        } catch (_) {
          if (mounted) {
            setState(() => _voiceNotice = "Voice playback failed.");
          }
        }
      }
    } on ScanApiError catch (error) {
      if (mounted) {
        setState(() => _errorMessage = error.message);
      }
    } on TimeoutException {
      if (mounted) {
        setState(() => _errorMessage = "The scan timed out. Try again.");
      }
    } on FormatException {
      if (mounted) {
        setState(
          () => _errorMessage = "The server returned an invalid scan response.",
        );
      }
    } catch (_) {
      if (mounted) {
        setState(
          () => _errorMessage =
              "Could not complete the scan. Check the connection and try again.",
        );
      }
    } finally {
      client.close();
      if (mounted) {
        setState(() => _loading = false);
        _scanCtrl.stop();
        _scanCtrl.reset();
      }
    }
  }

  void _showSourcePicker() {
    showModalBottomSheet(
      context: context,
      backgroundColor: kBg2,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
      ),
      builder: (_) => Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 40,
              height: 4,
              decoration: BoxDecoration(
                color: kCyan.withValues(alpha: 0.3),
                borderRadius: BorderRadius.circular(2),
              ),
            ),
            const SizedBox(height: 20),
            Row(
              children: [
                if (_supportsCamera) ...[
                  Expanded(
                    child: _srcBtn(
                      Icons.camera_alt_rounded,
                      'CAMERA',
                      ImageSource.camera,
                    ),
                  ),
                  const SizedBox(width: 12),
                ],
                Expanded(
                  child: _srcBtn(
                    Icons.photo_library_rounded,
                    'GALLERY',
                    ImageSource.gallery,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 16),
          ],
        ),
      ),
    );
  }

  Widget _srcBtn(IconData icon, String label, ImageSource src) {
    return GestureDetector(
      onTap: () {
        Navigator.pop(context);
        _pickImage(src);
      },
      child: Container(
        padding: const EdgeInsets.symmetric(vertical: 20),
        decoration: BoxDecoration(
          border: Border.all(color: kCyan.withValues(alpha: 0.25)),
          borderRadius: BorderRadius.circular(18),
          color: kGlass,
        ),
        child: Column(
          children: [
            Icon(icon, color: kCyan, size: 28),
            const SizedBox(height: 8),
            Text(
              label,
              style: TextStyle(
                color: kCyan.withValues(alpha: 0.8),
                fontSize: 10,
                letterSpacing: 2.5,
              ),
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: kBg,
      body: Stack(
        children: [
          Positioned.fill(
            child: CustomPaint(painter: ParticlePainter(_particles)),
          ),
          SafeArea(
            child: Column(
              children: [
                _buildHeader(),
                Expanded(
                  child: SingleChildScrollView(
                    physics: const BouncingScrollPhysics(),
                    padding: const EdgeInsets.symmetric(horizontal: 20),
                    child: Column(
                      children: [
                        const SizedBox(height: 8),
                        _buildLanguageSelector(),
                        const SizedBox(height: 12),
                        _buildImageZone(),
                        if (_originalImageBytes != null)
                          Align(
                            alignment: AlignmentDirectional.centerStart,
                            child: TextButton.icon(
                              onPressed: _imageBusy ? null : _editImage,
                              icon: const Icon(Icons.crop_rotate),
                              label: Text(
                                _imageEdit == originalPrescriptionImage
                                    ? 'Crop or straighten'
                                    : 'Edit scan area',
                              ),
                            ),
                          ),
                        if (_preparingImage) const LinearProgressIndicator(),
                        if (_imageWarnings.isNotEmpty)
                          _buildImageQualityNotice(),
                        const SizedBox(height: 18),
                        _buildActionButtons(),
                        const SizedBox(height: 14),
                        if (_loading) _buildLoading(),
                        if (_errorMessage != null) _buildError(),
                        if (_emptyScan)
                          const Text(
                            'No medicines were identified in this scan.',
                            style: TextStyle(color: kAmber, fontSize: 13),
                          ),
                        if (_medicines.isNotEmpty) _buildResults(),
                        const SizedBox(height: 40),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildLanguageSelector() {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
      decoration: BoxDecoration(
        color: kCardBg,
        borderRadius: BorderRadius.circular(30),
        border: Border.all(color: kCyan.withValues(alpha: 0.3)),
      ),
      child: DropdownButtonHideUnderline(
        child: DropdownButton<String>(
          value: _selectedLanguage,
          icon: Icon(Icons.arrow_drop_down, color: kCyan),
          dropdownColor: kBg2,
          style: const TextStyle(color: Colors.white, fontSize: 14),
          onChanged: (String? newLang) {
            if (newLang != null) setState(() => _selectedLanguage = newLang);
          },
          items: const [
            DropdownMenuItem(value: 'english', child: Text('🇬🇧 English')),
            DropdownMenuItem(value: 'hindi', child: Text('🇮🇳 हिन्दी')),
            DropdownMenuItem(value: 'kannada', child: Text('🇮🇳 ಕನ್ನಡ')),
            DropdownMenuItem(value: 'tamil', child: Text('🇮🇳 தமிழ்')),
            DropdownMenuItem(value: 'telugu', child: Text('🇮🇳 తెలుగు')),
            DropdownMenuItem(value: 'bengali', child: Text('🇮🇳 বাংলা')),
            DropdownMenuItem(value: 'marathi', child: Text('🇮🇳 मराठी')),
          ],
        ),
      ),
    );
  }

  Widget _buildHeader() {
    return Padding(
      padding: const EdgeInsets.fromLTRB(22, 18, 22, 6),
      child: Row(
        children: [
          const Icon(Icons.biotech_rounded, color: kCyan, size: 30),
          const SizedBox(width: 14),
          Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                'MediScript',
                style: TextStyle(
                  color: Colors.white,
                  fontSize: 23,
                  fontWeight: FontWeight.w900,
                  letterSpacing: 1.5,
                ),
              ),
              Text(
                'AI ANALYZER',
                style: TextStyle(
                  color: kCyan.withValues(alpha: 0.45),
                  fontSize: 9,
                  letterSpacing: 2.8,
                ),
              ),
            ],
          ),
          const Spacer(),
          if (_ocrConfidence != null)
            Text(
              'OCR $_ocrConfidence%',
              style: const TextStyle(
                color: kCyan,
                fontSize: 9,
                fontWeight: FontWeight.bold,
              ),
            ),
        ],
      ),
    );
  }

  Widget _buildImageZone() {
    final image = _imageBytes;
    final hasImage = image != null;
    return GestureDetector(
      onTap: _imageBusy ? null : _showSourcePicker,
      child: Container(
        height: 215,
        width: double.infinity,
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(24),
          border: Border.all(
            color: kCyan.withValues(alpha: hasImage ? 0.45 : 0.18),
          ),
          color: kCardBg,
        ),
        child: ClipRRect(
          borderRadius: BorderRadius.circular(22),
          child: image == null
              ? Center(
                  child: Icon(
                    Icons.add_a_photo_outlined,
                    color: kCyan.withValues(alpha: 0.3),
                    size: 40,
                  ),
                )
              : Stack(
                  fit: StackFit.expand,
                  children: [
                    Image.memory(image, fit: BoxFit.contain),
                    if (_loading)
                      AnimatedBuilder(
                        animation: _scanAnim,
                        builder: (_, child) => CustomPaint(
                          painter: ScanLinePainter(_scanAnim.value),
                        ),
                      ),
                  ],
                ),
        ),
      ),
    );
  }

  Widget _buildImageQualityNotice() {
    return Container(
      width: double.infinity,
      margin: const EdgeInsets.only(top: 10),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: kAmber.withValues(alpha: 0.09),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: kAmber.withValues(alpha: 0.30)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text('Check image quality', style: TextStyle(color: kAmber)),
          for (final warning in _imageWarnings)
            Padding(
              padding: const EdgeInsets.only(top: 4),
              child: Text(
                warning.message,
                style: const TextStyle(color: Colors.white70, fontSize: 12),
              ),
            ),
        ],
      ),
    );
  }

  Widget _buildActionButtons() {
    return Row(
      children: [
        Expanded(
          child: _btn(
            Icons.camera_alt_rounded,
            _supportsCamera ? 'CAPTURE' : 'SELECT IMAGE',
            _imageBusy ? null : _showSourcePicker,
            kCyan,
            false,
          ),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: _btn(
            Icons.radar_rounded,
            'ANALYZE',
            _imageBusy ? null : _sendToAPI,
            kGreen,
            true,
          ),
        ),
      ],
    );
  }

  Widget _btn(
    IconData icon,
    String label,
    VoidCallback? onTap,
    Color color,
    bool primary,
  ) {
    final off = onTap == null;
    return GestureDetector(
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(vertical: 15),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(18),
          color: primary ? color.withValues(alpha: 0.2) : kCardBg,
          border: Border.all(
            color: off ? Colors.white12 : color.withValues(alpha: 0.5),
          ),
        ),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(icon, color: off ? Colors.white24 : color, size: 20),
            const SizedBox(width: 8),
            Text(
              label,
              style: TextStyle(
                color: off ? Colors.white24 : color,
                fontWeight: FontWeight.bold,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildLoading() {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 20),
      child: Column(
        children: [
          const CircularProgressIndicator(color: kCyan),
          const SizedBox(height: 12),
          Text(
            'ANALYZING PRESCRIPTION...',
            style: TextStyle(
              color: kCyan.withValues(alpha: 0.7),
              fontSize: 10,
              letterSpacing: 2,
            ),
          ),
          const SizedBox(height: 4),
          Text(
            'OCR · AI Structuring · openFDA Reports',
            style: TextStyle(
              color: Colors.white.withValues(alpha: 0.3),
              fontSize: 10,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildError() {
    return Container(
      margin: const EdgeInsets.only(bottom: 14),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: kRed.withValues(alpha: 0.08),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: kRed.withValues(alpha: 0.3)),
      ),
      child: Row(
        children: [
          const Icon(Icons.error_outline_rounded, color: kRed, size: 18),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              _errorMessage!,
              style: const TextStyle(color: kRed, fontSize: 12),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildResults() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _buildSummaryStats(),
        for (final notice in [_translationNotice, _voiceNotice].nonNulls)
          Padding(
            padding: const EdgeInsets.only(top: 12),
            child: Text(
              notice,
              style: const TextStyle(color: Colors.white70, fontSize: 12),
            ),
          ),
        const SizedBox(height: 20),

        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 4),
          child: Text(
            'MEDICINES DETECTED',
            style: TextStyle(
              color: Colors.white.withValues(alpha: 0.5),
              fontSize: 10,
              letterSpacing: 1.5,
              fontWeight: FontWeight.bold,
            ),
          ),
        ),
        const SizedBox(height: 8),

        ..._medicines.map((med) => _buildMedicineCard(med)),

        const SizedBox(height: 24),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 4),
          child: Text(
            'OPENFDA ADVERSE-EVENT REPORTS',
            style: TextStyle(
              color: Colors.white.withValues(alpha: 0.5),
              fontSize: 10,
              letterSpacing: 1.5,
              fontWeight: FontWeight.bold,
            ),
          ),
        ),
        const SizedBox(height: 8),

        _buildAdverseEventLookup(),

        const SizedBox(height: 30),
        Center(
          child: ElevatedButton.icon(
            onPressed: _downloadReport,
            icon: const Icon(Icons.picture_as_pdf_rounded, color: kCyan),
            label: const Text(
              "GENERATE REPORT",
              style: TextStyle(
                color: kCyan,
                fontWeight: FontWeight.bold,
                fontSize: 11,
              ),
            ),
            style: ElevatedButton.styleFrom(
              backgroundColor: kCyan.withValues(alpha: 0.1),
              side: BorderSide(color: kCyan.withValues(alpha: 0.3)),
              padding: const EdgeInsets.symmetric(horizontal: 30, vertical: 18),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(12),
              ),
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildSummaryStats() {
    final confidence = _ocrConfidence;
    return Row(
      children: [
        _statItem(
          _medicines.length.toString(),
          "Medicines",
          kGreen,
          _medicines.length / 10.0,
        ),
        if (confidence != null)
          _statItem('$confidence%', "Mean OCR score", kCyan, confidence / 100),
      ],
    );
  }

  Widget _statItem(String value, String label, Color color, double progress) {
    return Expanded(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 4),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              value,
              style: const TextStyle(
                fontSize: 22,
                fontWeight: FontWeight.bold,
                color: Colors.white,
              ),
            ),
            Text(
              label,
              style: const TextStyle(fontSize: 10, color: Colors.white54),
            ),
            const SizedBox(height: 6),
            LinearProgressIndicator(
              value: progress.clamp(0.0, 1.0),
              backgroundColor: Colors.white10,
              color: color,
              minHeight: 2,
            ),
          ],
        ),
      ),
    );
  }

  Future<String?> _retryOcrCrop(Uint8List crop) async {
    final client = http.Client();
    try {
      final request = http.MultipartRequest(
        'POST',
        Uri.parse('$kBaseUrl/ocr/retry'),
      );
      request.files.add(
        http.MultipartFile.fromBytes('file', crop, filename: 'line.jpg'),
      );
      final response = await client
          .send(request)
          .then(http.Response.fromStream)
          .timeout(const Duration(seconds: 30));
      final data = jsonDecode(utf8.decode(response.bodyBytes));
      if (response.statusCode == 422 &&
          data is Map &&
          data['code'] == 'no_readable_line') {
        return null;
      }
      if (response.statusCode == 200 && data is Map && data['text'] is String) {
        final text = (data['text'] as String).trim();
        if (text.isNotEmpty) return text;
      }
      throw const FormatException('Invalid OCR retry response.');
    } finally {
      client.close();
    }
  }

  Widget _buildMedicineCard(Map<String, dynamic> med) {
    final uncertain = med['uncertain'] == true;
    final cardColor = uncertain ? kAmber : kCyan;
    final sources = med['source_directions'];
    final evidence = med['review_evidence'];
    const reviewLabels = {
      'name': 'Medicine name',
      'dosage': 'Amount or unit',
      'frequency': 'Frequency',
      'duration': 'Duration',
      'instructions': 'Directions',
    };
    final review = med['review_fields'];
    final fields = review is List && review.every(reviewLabels.containsKey)
        ? review.cast<String>()
        : const <String>[];
    final partial = uncertain && fields.isNotEmpty && !fields.contains('name');
    bool showField(String field) =>
        !uncertain || (partial && !fields.contains(field));

    return Container(
      margin: const EdgeInsets.only(top: 12),
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: const Color(0xFF1A1A2E),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(
          color: cardColor.withValues(alpha: uncertain ? 0.4 : 0.15),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      med['name'] ?? 'Unknown',
                      style: const TextStyle(
                        fontSize: 17,
                        fontWeight: FontWeight.bold,
                        color: Colors.white,
                      ),
                    ),
                    if (med['generic_name'] != null)
                      Text(
                        med['generic_name'],
                        style: TextStyle(
                          fontSize: 12,
                          color: cardColor.withValues(alpha: 0.7),
                        ),
                      ),
                  ],
                ),
              ),
              if (showField('dosage') && med['dosage'] != null)
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 4,
                  ),
                  decoration: BoxDecoration(
                    color: Colors.blueAccent.withValues(alpha: 0.15),
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(
                      color: Colors.blueAccent.withValues(alpha: 0.4),
                    ),
                  ),
                  child: Text(
                    med['dosage'],
                    style: const TextStyle(
                      color: Color(0xFF4FAAFF),
                      fontWeight: FontWeight.bold,
                      fontSize: 12,
                    ),
                  ),
                ),
            ],
          ),

          const SizedBox(height: 10),

          Wrap(
            spacing: 8,
            runSpacing: 6,
            children: [
              if (med['form'] != null) _chip(med['form'], kGreen),
              if (showField('frequency') && med['frequency'] != null)
                _chip(med['frequency'], kCyan),
              if (showField('duration') && med['duration'] != null)
                _chip(med['duration'], kPink),
              if (showField('instructions') && med['instructions'] != null)
                _chip(med['instructions'], kAmber),
              if (uncertain) _chip('VERIFY WITH DOCTOR', kRed),
              if (fields.isEmpty && med['ocr_disagreement'] == true)
                _chip('OCR READINGS DIFFER', kAmber),
              for (final field in fields)
                _chip('${reviewLabels[field]} needs review', kAmber),
            ],
          ),

          if (partial)
            const Padding(
              padding: EdgeInsets.only(top: 8),
              child: Text(
                'Partial transcription. Verify the marked fields before use.',
                style: TextStyle(color: Colors.white70, fontSize: 12),
              ),
            ),
          if (uncertain)
            OcrEvidencePanel(
              key: ObjectKey(med),
              evidence: evidence is Map<String, dynamic> ? evidence : null,
              retryCrop: _retryOcrCrop,
            ),
          if (sources is Map<String, dynamic>) ...[
            const SizedBox(height: 8),
            for (final field in ['instructions', 'frequency'])
              if (showField(field) && sources[field] is String)
                Text(
                  'Source $field: ${sources[field]}',
                  style: const TextStyle(color: Colors.white70, fontSize: 12),
                ),
          ],
          if (!uncertain && med['plain_english'] != null) ...[
            const SizedBox(height: 12),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: Colors.black26,
                borderRadius: BorderRadius.circular(8),
              ),
              child: RichText(
                text: TextSpan(
                  children: [
                    const TextSpan(
                      text: "Transcribed details: ",
                      style: TextStyle(
                        color: Colors.white,
                        fontWeight: FontWeight.bold,
                        fontSize: 13,
                      ),
                    ),
                    TextSpan(
                      text: med['plain_english'],
                      style: const TextStyle(
                        color: Colors.white70,
                        fontSize: 13,
                        height: 1.5,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _chip(String label, Color color) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.1),
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: color.withValues(alpha: 0.3)),
      ),
      child: Text(
        label,
        style: TextStyle(
          color: color,
          fontSize: 11,
          fontWeight: FontWeight.w500,
        ),
      ),
    );
  }

  Widget _buildAdverseEventLookup() {
    final lookup = _adverseEventLookup;
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: kCardBg,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: Colors.white12),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            lookup?.summary ?? 'openFDA lookup coverage is unavailable.',
            style: const TextStyle(color: Colors.white, fontSize: 13),
          ),
          if (lookup != null) ...[
            for (final line in lookup.matchLines)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Text(line, style: const TextStyle(fontSize: 13)),
              ),
            const SizedBox(height: 8),
            Text(
              lookup.limitation,
              style: const TextStyle(color: Colors.white70, fontSize: 12),
            ),
          ],
        ],
      ),
    );
  }
}
