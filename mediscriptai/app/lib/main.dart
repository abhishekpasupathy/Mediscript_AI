import 'dart:html' as html;
import 'dart:typed_data';
import 'dart:convert';
import 'dart:math';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import 'package:http/http.dart' as http;
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';
import 'dart:io';

final String kBaseUrl = kIsWeb
    ? "http://localhost:8000"
    : "http://192.168.68.107:8000";

const Color kBg     = Color(0xFF050A18);
const Color kBg2    = Color(0xFF0D1425);
const Color kCyan   = Color(0xFF00F5FF);
const Color kGreen  = Color(0xFF00FF9D);
const Color kPurple = Color(0xFF7C3AED);
const Color kCardBg = Color(0xFF0F1E35);
const Color kGlass  = Color(0x1A00F5FF);
const Color kPink   = Color(0xFFFF6B9D);
const Color kAmber  = Color(0xFFFFB347);
const Color kRed    = Color(0xFFFF4B4B);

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

// --- PAINTERS ---
class Particle {
  double x, y, vx, vy, radius, opacity;
  Particle({required this.x, required this.y, required this.vx, required this.vy, required this.radius, required this.opacity});
}

class ParticlePainter extends CustomPainter {
  final List<Particle> particles;
  ParticlePainter(this.particles);
  @override
  void paint(Canvas canvas, Size size) {
    for (final p in particles) {
      canvas.drawCircle(Offset(p.x, p.y), p.radius, Paint()..color = kCyan.withValues(alpha: p.opacity));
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
    canvas.drawLine(Offset(0, y), Offset(size.width, y), Paint()..color = kGreen.withValues(alpha: 0.8)..strokeWidth = 2);
  }
  @override
  bool shouldRepaint(ScanLinePainter o) => o.progress != progress;
}

class GridPainter extends CustomPainter {
  @override
  void paint(Canvas canvas, Size size) {
    final p = Paint()..color = kCyan.withValues(alpha: 0.03)..strokeWidth = 0.5;
    for (double x = 0; x < size.width; x += 30) canvas.drawLine(Offset(x, 0), Offset(x, size.height), p);
    for (double y = 0; y < size.height; y += 30) canvas.drawLine(Offset(0, y), Offset(size.width, y), p);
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
    canvas.drawPath(Path()..moveTo(0, size.height)..lineTo(0, 0)..lineTo(size.width, 0), Paint()..color = color..strokeWidth = thickness..style = PaintingStyle.stroke);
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
  List<Map<String, dynamic>> _medicines    = [];
  List<Map<String, dynamic>> _interactions = [];
  String _ocrConfidence = "";
  String _language      = "";

  final ImagePicker  _picker    = ImagePicker();
  final List<Particle> _particles = [];
  final Random         _rng      = Random();
  Size _screenSize = Size.zero;

  late AnimationController _particleCtrl, _scanCtrl, _pulseCtrl, _resultCtrl, _logoCtrl;
  late Animation<double> _scanAnim, _pulseAnim, _resultAnim, _logoAnim;

  @override
  void initState() {
    super.initState();
    _particleCtrl = AnimationController(vsync: this, duration: const Duration(milliseconds: 50))..addListener(_updateParticles)..repeat();
    _scanCtrl = AnimationController(vsync: this, duration: const Duration(milliseconds: 1800));
    _scanAnim = CurvedAnimation(parent: _scanCtrl, curve: Curves.easeInOut);
    _pulseCtrl = AnimationController(vsync: this, duration: const Duration(milliseconds: 1500))..repeat();
    _pulseAnim = CurvedAnimation(parent: _pulseCtrl, curve: Curves.easeOut);
    _resultCtrl = AnimationController(vsync: this, duration: const Duration(milliseconds: 900));
    _resultAnim = CurvedAnimation(parent: _resultCtrl, curve: Curves.easeOutCubic);
    _logoCtrl = AnimationController(vsync: this, duration: const Duration(milliseconds: 3000))..repeat(reverse: true);
    _logoAnim = CurvedAnimation(parent: _logoCtrl, curve: Curves.easeInOut);
  }

  void _updateParticles() {
    if (!mounted || _screenSize == Size.zero) return;
    for (final p in _particles) {
      p.x += p.vx; p.y += p.vy;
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
        _particles.add(Particle(
          x: _rng.nextDouble() * _screenSize.width,
          y: _rng.nextDouble() * _screenSize.height,
          vx: (_rng.nextDouble() - 0.5) * 0.6,
          vy: (_rng.nextDouble() - 0.5) * 0.6,
          radius: _rng.nextDouble() * 2 + 0.5,
          opacity: _rng.nextDouble() * 0.4 + 0.08,
        ));
      }
    }
  }

  @override
  void dispose() {
    _particleCtrl.dispose(); _scanCtrl.dispose(); _pulseCtrl.dispose(); _resultCtrl.dispose(); _logoCtrl.dispose();
    super.dispose();
  }

  Future<void> _pickImage(ImageSource source) async {
    final picked = await _picker.pickImage(source: source);
    if (picked == null) return;
    if (kIsWeb) {
      final bytes = await picked.readAsBytes();
      setState(() { _webImageBytes = bytes; _image = File(picked.path); _errorMessage = null; _medicines = []; _interactions = []; _ocrConfidence = ""; });
    } else {
      setState(() { _image = File(picked.path); _errorMessage = null; _medicines = []; _interactions = []; _ocrConfidence = ""; });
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
      if (kIsWeb) {
        // Web: use html as before
        final blob = html.Blob([response.bodyBytes], 'application/pdf');
        final url = html.Url.createObjectUrlFromBlob(blob);
        final anchor = html.AnchorElement(href: url)..setAttribute("download", "MediScript_Report.pdf")..click();
        html.Url.revokeObjectUrl(url);
      } else {
        // Mobile: save to temporary file and share
        final dir = await getTemporaryDirectory();
        final file = File('${dir.path}/MediScript_Report.pdf');
        await file.writeAsBytes(response.bodyBytes);
        await Share.shareXFiles([XFile(file.path)], text: 'MediScript prescription report');
      }
    }
  } catch (e) {
    setState(() => _errorMessage = "Download Error: $e");
  }
}

  Future<void> _sendToAPI() async {
    if (_image == null && _webImageBytes == null) {
      setState(() => _errorMessage = "SCAN TARGET REQUIRED");
      return;
    }
    setState(() { _loading = true; _errorMessage = null; _medicines = []; _interactions = []; _ocrConfidence = ""; });
    _scanCtrl.repeat();
    try {
      final req = http.MultipartRequest('POST', Uri.parse("$kBaseUrl/analyze"));
      req.fields['lang'] = 'english';
      if (kIsWeb) {
        req.files.add(http.MultipartFile.fromBytes('file', _webImageBytes!, filename: 'prescription.jpg'));
      } else {
        req.files.add(await http.MultipartFile.fromPath('file', _image!.path));
      }
      final streamed = await req.send().timeout(const Duration(seconds: 120));
      final body = await streamed.stream.bytesToString();
      final data = jsonDecode(body);
      setState(() {
        _medicines = List<Map<String, dynamic>>.from(data['medicines'] ?? []);
        _interactions = List<Map<String, dynamic>>.from(data['interactions'] ?? []);
        _ocrConfidence = data['ocr_confidence'] != null ? '${data['ocr_confidence']}%' : '';
        _language = data['language'] ?? 'english';
        _loading = false;
      });
      _scanCtrl.stop(); _scanCtrl.reset();
      if (_medicines.isNotEmpty) { _resultCtrl.reset(); _resultCtrl.forward(); }
    } catch (e) {
      setState(() { _errorMessage = e.toString(); _loading = false; });
      _scanCtrl.stop(); _scanCtrl.reset();
    }
  }

  void _showSourcePicker() {
    showModalBottomSheet(
      context: context,
      backgroundColor: kBg2,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(28))),
      builder: (_) => Padding(
        padding: const EdgeInsets.all(24),
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          Container(width: 40, height: 4, decoration: BoxDecoration(color: kCyan.withValues(alpha: 0.3), borderRadius: BorderRadius.circular(2))),
          const SizedBox(height: 20),
          Row(children: [
            Expanded(child: _srcBtn(Icons.camera_alt_rounded, 'CAMERA', ImageSource.camera)),
            const SizedBox(width: 12),
            Expanded(child: _srcBtn(Icons.photo_library_rounded, 'GALLERY', ImageSource.gallery)),
          ]),
        ]),
      ),
    );
  }

  Widget _srcBtn(IconData icon, String label, ImageSource src) {
    return GestureDetector(
      onTap: () { Navigator.pop(context); _pickImage(src); },
      child: Container(
        padding: const EdgeInsets.symmetric(vertical: 20),
        decoration: BoxDecoration(border: Border.all(color: kCyan.withValues(alpha: 0.25)), borderRadius: BorderRadius.circular(18), color: kGlass),
        child: Column(children: [Icon(icon, color: kCyan, size: 28), const SizedBox(height: 8), Text(label, style: TextStyle(color: kCyan.withValues(alpha: 0.8), fontSize: 10, letterSpacing: 2.5))]),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: Stack(children: [
        Positioned.fill(child: CustomPaint(painter: ParticlePainter(_particles))),
        SafeArea(child: Column(children: [
          _buildHeader(),
          Expanded(child: SingleChildScrollView(
            physics: const BouncingScrollPhysics(),
            padding: const EdgeInsets.symmetric(horizontal: 20),
            child: Column(children: [
              const SizedBox(height: 8),
              _buildImageZone(),
              const SizedBox(height: 18),
              _buildActionButtons(),
              const SizedBox(height: 14),
              if (_loading) _buildLoading(),
              if (_errorMessage != null) _buildError(),
              if (_medicines.isNotEmpty) _buildResults(),
              const SizedBox(height: 40),
            ]),
          )),
        ])),
      ]),
    );
  }

  Widget _buildHeader() {
    return Padding(
      padding: const EdgeInsets.fromLTRB(22, 18, 22, 6),
      child: Row(children: [
        Icon(Icons.biotech_rounded, color: kCyan, size: 30),
        const SizedBox(width: 14),
        Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text('MediScript', style: TextStyle(color: Colors.white, fontSize: 23, fontWeight: FontWeight.w900, letterSpacing: 1.5)),
          Text('AI ANALYZER', style: TextStyle(color: kCyan.withValues(alpha: 0.45), fontSize: 9, letterSpacing: 2.8)),
        ]),
        const Spacer(),
        if (_ocrConfidence.isNotEmpty) Text('OCR $_ocrConfidence', style: const TextStyle(color: kCyan, fontSize: 9, fontWeight: FontWeight.bold)),
      ]),
    );
  }

  Widget _buildImageZone() {
    final hasImage = kIsWeb ? _webImageBytes != null : _image != null;
    return GestureDetector(
      onTap: _showSourcePicker,
      child: Container(
        height: 215, width: double.infinity,
        decoration: BoxDecoration(borderRadius: BorderRadius.circular(24), border: Border.all(color: kCyan.withValues(alpha: hasImage ? 0.45 : 0.18)), color: kCardBg),
        child: ClipRRect(
          borderRadius: BorderRadius.circular(22),
          child: !hasImage ? Center(child: Icon(Icons.add_a_photo_outlined, color: kCyan.withValues(alpha: 0.3), size: 40)) 
          : Stack(fit: StackFit.expand, children: [
              kIsWeb ? Image.memory(_webImageBytes!, fit: BoxFit.cover) : Image.file(_image!, fit: BoxFit.cover),
              if (_loading) AnimatedBuilder(animation: _scanAnim, builder: (_, __) => CustomPaint(painter: ScanLinePainter(_scanAnim.value))),
            ]),
        ),
      ),
    );
  }

  Widget _buildActionButtons() {
    return Row(children: [
      Expanded(child: _btn(Icons.camera_alt_rounded, 'CAPTURE', _showSourcePicker, kCyan, false)),
      const SizedBox(width: 12),
      Expanded(child: _btn(Icons.radar_rounded, 'ANALYZE', _loading ? null : _sendToAPI, kGreen, true)),
    ]);
  }

  Widget _btn(IconData icon, String label, VoidCallback? onTap, Color color, bool primary) {
    return GestureDetector(
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(vertical: 15),
        decoration: BoxDecoration(borderRadius: BorderRadius.circular(18), color: primary ? color.withOpacity(0.2) : kCardBg, border: Border.all(color: color.withOpacity(0.5))),
        child: Row(mainAxisAlignment: MainAxisAlignment.center, children: [Icon(icon, color: color, size: 20), const SizedBox(width: 8), Text(label, style: TextStyle(color: color, fontWeight: FontWeight.bold))]),
      ),
    );
  }

  Widget _buildLoading() {
    return const Padding(padding: EdgeInsets.symmetric(vertical: 20), child: CircularProgressIndicator(color: kCyan));
  }

  Widget _buildError() {
    return Text(_errorMessage!, style: const TextStyle(color: kRed));
  }

  Widget _buildResults() {
    return AnimatedBuilder(
      animation: _resultAnim,
      builder: (_, __) => Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _buildSummaryStats(),
          const SizedBox(height: 20),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 4),
            child: Text('STRUCTURED OUTPUT — MEDICINE CARDS', 
              style: TextStyle(color: Colors.white.withOpacity(0.5), fontSize: 10, letterSpacing: 1.5, fontWeight: FontWeight.bold)),
          ),
          ..._medicines.map((med) => _buildMedicineCard(med)),
          const SizedBox(height: 24),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 4),
            child: Text('DRUG INTERACTION CHECK — OPENFDA', 
              style: TextStyle(color: Colors.white.withOpacity(0.5), fontSize: 10, letterSpacing: 1.5, fontWeight: FontWeight.bold)),
          ),
          if (_interactions.isNotEmpty)
            ..._interactions.map((i) => _buildInteractionStatusBox(true, i['description'] ?? ''))
          else
            _buildInteractionStatusBox(false, "All combinations checked — no major interactions found."),
          const SizedBox(height: 30),
          Center(
            child: ElevatedButton.icon(
              onPressed: _downloadReport,
              icon: const Icon(Icons.picture_as_pdf_rounded, color: kCyan),
              label: const Text("GENERATE MEDICAL REPORT", style: TextStyle(color: kCyan, fontWeight: FontWeight.bold, fontSize: 11)),
              style: ElevatedButton.styleFrom(backgroundColor: kCyan.withOpacity(0.1), side: BorderSide(color: kCyan.withOpacity(0.3)), padding: const EdgeInsets.symmetric(horizontal: 30, vertical: 18), shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12))),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildSummaryStats() {
    return Container(
      margin: const EdgeInsets.only(top: 10),
      child: Row(
        children: [
          _statItem(_medicines.length.toString(), "Medicines detected", kGreen, 0.6),
          _statItem(_ocrConfidence.replaceAll('%', ''), "OCR confidence", kCyan, 0.9),
          _statItem(_interactions.length.toString(), "Interaction flagged", kRed, _interactions.isNotEmpty ? 0.3 : 0.0),
        ],
      ),
    );
  }

  Widget _statItem(String value, String label, Color color, double progress) {
    return Expanded(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 4.0),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(value, style: const TextStyle(fontSize: 22, fontWeight: FontWeight.bold)),
            Text(label, style: const TextStyle(fontSize: 10, color: Colors.white54)),
            const SizedBox(height: 6),
            LinearProgressIndicator(value: progress, backgroundColor: Colors.white10, color: color, minHeight: 2),
          ],
        ),
      ),
    );
  }

  Widget _buildMedicineCard(Map<String, dynamic> med) {
    return Container(
      margin: const EdgeInsets.only(top: 12),
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(color: const Color(0xFF1E1E1E), borderRadius: BorderRadius.circular(16), border: Border.all(color: Colors.white10)),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text(med['name'] ?? 'Unknown', style: const TextStyle(fontSize: 18, fontWeight: FontWeight.bold)),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                decoration: BoxDecoration(color: Colors.blueAccent.withOpacity(0.15), borderRadius: BorderRadius.circular(12), border: Border.all(color: Colors.blueAccent.withOpacity(0.4))),
                child: Text(med['dosage'] ?? 'N/A', style: const TextStyle(color: Color(0xFF4FAAFF), fontWeight: FontWeight.bold, fontSize: 12)),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Wrap(spacing: 16, children: [
            _infoText("Frequency", med['frequency']),
            _infoText("Duration", med['duration']),
            _infoText("Type", med['type']),
          ]),
          const SizedBox(height: 16),
          Container(
            width: double.infinity, padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(color: Colors.black26, borderRadius: BorderRadius.circular(8)),
            child: RichText(text: TextSpan(children: [
              const TextSpan(text: "How to take: ", style: TextStyle(color: Colors.white, fontWeight: FontWeight.bold, fontSize: 13)),
              TextSpan(text: med['instructions'] ?? 'As directed.', style: const TextStyle(color: Colors.white70, fontSize: 13)),
            ])),
          ),
        ],
      ),
    );
  }

  Widget _infoText(String label, String? value) {
    return RichText(text: TextSpan(style: const TextStyle(fontSize: 12), children: [
      TextSpan(text: "$label ", style: TextStyle(color: Colors.white38)),
      TextSpan(text: value ?? 'N/A', style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w600)),
    ]));
  }

  Widget _buildInteractionStatusBox(bool isWarning, String text) {
    final color = isWarning ? kRed : kGreen;
    return Container(
      margin: const EdgeInsets.only(top: 12), padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(color: color.withOpacity(0.08), borderRadius: BorderRadius.circular(12), border: Border.all(color: color.withOpacity(0.2))),
      child: Row(children: [
        Icon(isWarning ? Icons.warning_amber_rounded : Icons.check_circle_outline, color: color, size: 18),
        const SizedBox(width: 12),
        Expanded(child: Text(text, style: TextStyle(color: color.withOpacity(0.9), fontSize: 13, height: 1.4))),
      ]),
    );
  }
}