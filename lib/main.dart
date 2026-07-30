import 'dart:convert';
import 'dart:math';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import 'package:http/http.dart' as http;
import 'dart:io';
import 'package:image/image.dart' as img;
import 'package:audioplayers/audioplayers.dart';

import 'download_helper_stub.dart'
    if (dart.library.html) 'download_helper_web.dart';

const String _configuredBaseUrl = String.fromEnvironment(
  'MEDISCRIPT_API_BASE_URL',
);

String get kBaseUrl {
  if (_configuredBaseUrl.isNotEmpty) return _configuredBaseUrl;
  return kIsWeb ? "http://localhost:8000" : "http://127.0.0.1:8000";
}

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
  File? _image;
  Uint8List? _webImageBytes;
  bool _loading = false;
  String? _errorMessage;
  List<Map<String, dynamic>> _medicines = [];
  List<Map<String, dynamic>> _interactions = [];
  String _ocrConfidence = "";
  String _selectedLanguage = 'english';
  final AudioPlayer _audioPlayer = AudioPlayer();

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

  /// Resize image to max 1500px (safe for backend)
  Future<Uint8List> _resizeImage(
    Uint8List originalBytes, {
    int maxWidth = 1500,
    int maxHeight = 1500,
  }) async {
    img.Image? image = img.decodeImage(originalBytes);
    if (image == null) return originalBytes;
    img.Image resized = img.copyResize(
      image,
      width: image.width > maxWidth ? maxWidth : null,
      height: image.height > maxHeight ? maxHeight : null,
    );
    return Uint8List.fromList(img.encodeJpg(resized, quality: 85));
  }

  Future<void> _pickImage(ImageSource source) async {
    final picked = await _picker.pickImage(source: source);
    if (picked == null) return;

    if (kIsWeb) {
      final bytes = await picked.readAsBytes();
      final resized = await _resizeImage(bytes);
      setState(() {
        _webImageBytes = resized;
        _image = File(picked.path);
        _errorMessage = null;
        _medicines = [];
        _interactions = [];
        _ocrConfidence = "";
      });
    } else {
      // Read file, resize, save to a temporary file for upload
      final originalBytes = await File(picked.path).readAsBytes();
      final resizedBytes = await _resizeImage(originalBytes);
      final tempFile = File(
        '${Directory.systemTemp.path}/resized_${DateTime.now().millisecondsSinceEpoch}.jpg',
      );
      await tempFile.writeAsBytes(resizedBytes);
      setState(() {
        _image = tempFile;
        _errorMessage = null;
        _medicines = [];
        _interactions = [];
        _ocrConfidence = "";
      });
      // Clean up old temp files later (optional)
    }
    _resultCtrl.reset();
  }

  Future<void> _downloadReport() async {
    if (_medicines.isEmpty) return;
    try {
      final reportData = {
        "medicines": _medicines,
        "interactions": _interactions,
        "ocr_confidence": _ocrConfidence,
      };
      final response = await http.post(
        Uri.parse("$kBaseUrl/generate-pdf"),
        headers: {"Content-Type": "application/json"},
        body: jsonEncode(reportData),
      );
      if (response.statusCode == 200) {
        _downloadPdfBytes(response.bodyBytes);
      } else if (response.statusCode != 200) {
        setState(
          () =>
              _errorMessage = "PDF generation failed (${response.statusCode})",
        );
      }
    } catch (e) {
      setState(() => _errorMessage = "Download Error: $e");
    }
  }

  void _downloadPdfBytes(Uint8List bytes) {
    if (!kIsWeb) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('PDF download available on web only')),
      );
      return;
    }
    triggerFileDownload(
      bytes,
      'MediScript_Report_${DateTime.now().millisecondsSinceEpoch}.pdf',
      'application/pdf',
    );
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('Report downloaded successfully')),
    );
  }

  Future<void> _sendToAPI() async {
    if (_image == null && _webImageBytes == null) {
      setState(() => _errorMessage = "SCAN TARGET REQUIRED");
      return;
    }
    setState(() {
      _loading = true;
      _errorMessage = null;
      _medicines = [];
      _interactions = [];
      _ocrConfidence = "";
    });
    _scanCtrl.repeat();
    try {
      final req = http.MultipartRequest('POST', Uri.parse("$kBaseUrl/analyze"));
      req.fields['lang'] = _selectedLanguage;
      req.fields['include_voice'] = 'true'; // Request voice output

      if (kIsWeb) {
        // Web: already resized in _pickImage
        req.files.add(
          http.MultipartFile.fromBytes(
            'file',
            _webImageBytes!,
            filename: 'prescription.jpg',
          ),
        );
      } else {
        // Use the resized temp file
        req.files.add(await http.MultipartFile.fromPath('file', _image!.path));
      }

      final streamed = await req.send().timeout(const Duration(seconds: 120));
      final body = await streamed.stream.bytesToString();
      final data = jsonDecode(body);

      setState(() {
        _medicines = List<Map<String, dynamic>>.from(data['medicines'] ?? []);
        _interactions = List<Map<String, dynamic>>.from(
          data['interactions'] ?? [],
        );
        _ocrConfidence = data['ocr_confidence'] != null
            ? '${data['ocr_confidence']}%'
            : '';
        _loading = false;
      });
      _scanCtrl.stop();
      _scanCtrl.reset();
      if (_medicines.isNotEmpty) {
        _resultCtrl.reset();
        _resultCtrl.forward();
      }

      // Play voice if present
      if (data['voice_base64'] != null) {
        final bytes = base64Decode(data['voice_base64']);
        final source = BytesSource(bytes);
        await _audioPlayer.play(source);
      }
    } catch (e) {
      setState(() {
        _errorMessage = e.toString();
        _loading = false;
      });
      _scanCtrl.stop();
      _scanCtrl.reset();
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
                Expanded(
                  child: _srcBtn(
                    Icons.camera_alt_rounded,
                    'CAMERA',
                    ImageSource.camera,
                  ),
                ),
                const SizedBox(width: 12),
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
                        const SizedBox(height: 18),
                        _buildActionButtons(),
                        const SizedBox(height: 14),
                        if (_loading) _buildLoading(),
                        if (_errorMessage != null) _buildError(),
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
          if (_ocrConfidence.isNotEmpty)
            Text(
              'OCR $_ocrConfidence',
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
    final hasImage = kIsWeb ? _webImageBytes != null : _image != null;
    return GestureDetector(
      onTap: _showSourcePicker,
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
          child: !hasImage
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
                    kIsWeb
                        ? Image.memory(_webImageBytes!, fit: BoxFit.cover)
                        : Image.file(_image!, fit: BoxFit.cover),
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

  Widget _buildActionButtons() {
    return Row(
      children: [
        Expanded(
          child: _btn(
            Icons.camera_alt_rounded,
            'CAPTURE',
            _showSourcePicker,
            kCyan,
            false,
          ),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: _btn(
            Icons.radar_rounded,
            'ANALYZE',
            _loading ? null : _sendToAPI,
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
            'OCR · AI Structuring · Safety Check',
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
            'DRUG INTERACTION CHECK',
            style: TextStyle(
              color: Colors.white.withValues(alpha: 0.5),
              fontSize: 10,
              letterSpacing: 1.5,
              fontWeight: FontWeight.bold,
            ),
          ),
        ),
        const SizedBox(height: 8),

        if (_interactions.isNotEmpty)
          ..._interactions.map(
            (i) => _buildInteractionBox(
              true,
              i['description'] ?? '',
              i['severity'] ?? '',
              drugs: List<dynamic>.from(i['drugs'] ?? []),
              count: i['count'],
            ),
          )
        else
          _buildInteractionBox(
            false,
            "All combinations checked — no major interactions found.",
            "",
          ),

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
    return Row(
      children: [
        _statItem(
          _medicines.length.toString(),
          "Medicines",
          kGreen,
          _medicines.length / 10.0,
        ),
        _statItem(
          _ocrConfidence.replaceAll('%', ''),
          "OCR confidence",
          kCyan,
          0.85,
        ),
        _statItem(
          _interactions.length.toString(),
          "Interactions",
          kRed,
          _interactions.isNotEmpty ? 0.4 : 0.0,
        ),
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

  Widget _buildMedicineCard(Map<String, dynamic> med) {
    final uncertain = med['uncertain'] == true;
    final cardColor = uncertain ? kAmber : kCyan;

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
              if (med['dosage'] != null)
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
              if (med['frequency'] != null) _chip(med['frequency'], kCyan),
              if (med['duration'] != null) _chip(med['duration'], kPink),
              if (med['instructions'] != null)
                _chip(med['instructions'], kAmber),
              if (uncertain) _chip('VERIFY WITH DOCTOR', kRed),
            ],
          ),

          if (med['plain_english'] != null) ...[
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
                      text: "How to take: ",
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

  Widget _buildInteractionBox(
    bool isWarning,
    String text,
    String severity, {
    List<dynamic>? drugs,
    int? count,
  }) {
    final color = isWarning ? kRed : kGreen;
    final severityColor = severity == 'severe' ? kRed : kAmber;

    return Container(
      margin: const EdgeInsets.only(top: 10),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.07),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: color.withValues(alpha: 0.25)),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(
            isWarning
                ? Icons.warning_amber_rounded
                : Icons.check_circle_outline,
            color: color,
            size: 20,
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (drugs != null && drugs.isNotEmpty) ...[
                  Text(
                    drugs.map((d) => d.toString().toUpperCase()).join(' + '),
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 12,
                      fontWeight: FontWeight.bold,
                      letterSpacing: 0.5,
                    ),
                  ),
                  const SizedBox(height: 6),
                ],
                if (severity.isNotEmpty) ...[
                  Row(
                    children: [
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 8,
                          vertical: 3,
                        ),
                        decoration: BoxDecoration(
                          color: severityColor.withValues(alpha: 0.15),
                          borderRadius: BorderRadius.circular(6),
                          border: Border.all(
                            color: severityColor.withValues(alpha: 0.4),
                          ),
                        ),
                        child: Text(
                          'SEVERITY: ${severity.toUpperCase()}',
                          style: TextStyle(
                            color: severityColor,
                            fontSize: 10,
                            fontWeight: FontWeight.bold,
                            letterSpacing: 1,
                          ),
                        ),
                      ),
                      if (count != null) ...[
                        const SizedBox(width: 8),
                        Text(
                          '${_formatCount(count)} reports',
                          style: TextStyle(
                            color: Colors.white.withValues(alpha: 0.4),
                            fontSize: 10,
                          ),
                        ),
                      ],
                    ],
                  ),
                  const SizedBox(height: 8),
                ],
                Text(
                  isWarning ? 'What may happen:' : '',
                  style: TextStyle(
                    color: Colors.white.withValues(alpha: 0.5),
                    fontSize: 10,
                    fontWeight: FontWeight.bold,
                  ),
                ),
                if (isWarning) const SizedBox(height: 4),
                Text(
                  text,
                  style: TextStyle(
                    color: color.withValues(alpha: 0.9),
                    fontSize: 13,
                    height: 1.5,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  String _formatCount(int count) {
    if (count >= 1000) return '${(count / 1000).toStringAsFixed(1)}k';
    return count.toString();
  }
}
