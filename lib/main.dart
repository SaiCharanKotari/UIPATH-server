import 'dart:async';
import 'dart:typed_data';
import 'package:flutter/material.dart';
import 'package:camera/camera.dart';
import 'package:http/http.dart' as http;
import 'package:syncfusion_flutter_pdfviewer/pdfviewer.dart';

List<CameraDescription> cameras = [];

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  try {
    cameras = await availableCameras();
  } on CameraException catch (e) {
    debugPrint('Error: ${e.code}\nError Message: ${e.description}');
  }
  runApp(const MyApp());
}

class MyApp extends StatelessWidget {
  const MyApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      debugShowCheckedModeBanner: false,
      title: 'Forensic Camera',
      theme: ThemeData(
        colorScheme: ColorScheme.fromSeed(seedColor: Colors.deepPurple),
        useMaterial3: true,
      ),
      home: const CameraScreen(),
    );
  }
}

class CameraScreen extends StatefulWidget {
  const CameraScreen({super.key});

  @override
  State<CameraScreen> createState() => _CameraScreenState();
}

class _CameraScreenState extends State<CameraScreen> {
  CameraController? _controller;
  bool _isInit = false;
  bool _isCapturing = false;
  Timer? _timer;
  List<XFile> _capturedImages = [];
  List<String> _logs = [];
  final ScrollController _logScrollController = ScrollController();
  final TextEditingController _ipController =
      TextEditingController(text: '192.168.1.something');

  void _log(String message) {
    final ts = DateTime.now().toString().split(' ').last.split('.').first;
    setState(() {
      _logs.add('[$ts] $message');
      if (_logs.length > 100) _logs.removeAt(0);
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_logScrollController.hasClients) {
        _logScrollController.animateTo(
          _logScrollController.position.maxScrollExtent,
          duration: const Duration(milliseconds: 200),
          curve: Curves.easeOut,
        );
      }
    });
  }

  @override
  void initState() {
    super.initState();
    if (cameras.isNotEmpty) {
      _controller = CameraController(cameras[0], ResolutionPreset.medium);
      _controller!.initialize().then((_) {
        if (!mounted) return;
        setState(() => _isInit = true);
        _log('Camera initialized successfully.');
      }).catchError((e) {
        _log('Camera Error: $e');
      });
    } else {
      _log('No cameras found on this device!');
    }
  }

  @override
  void dispose() {
    _timer?.cancel();
    _controller?.dispose();
    _ipController.dispose();
    _logScrollController.dispose();
    super.dispose();
  }

  void _startCapture() {
    if (_isCapturing) return;
    setState(() {
      _isCapturing = true;
      _capturedImages.clear();
    });
    _log('Started capturing batch...');
    _captureImage();
    _timer = Timer.periodic(const Duration(seconds: 3), (_) => _captureImage());
  }

  Future<void> _captureImage() async {
    if (_controller == null || !_controller!.value.isInitialized) return;
    try {
      final XFile image = await _controller!.takePicture();
      setState(() => _capturedImages.add(image));
      _log('Captured: ${image.name}');
    } catch (e) {
      _log('Capture Error: $e');
    }
  }

  Future<void> _stopCapture() async {
    if (!_isCapturing) return;
    _timer?.cancel();
    setState(() => _isCapturing = false);
    _log('Stopped. Preparing to upload...');

    final List<XFile> toSend = _capturedImages.length <= 3
        ? List.from(_capturedImages)
        : _capturedImages.sublist(_capturedImages.length - 3);

    final String ip = _ipController.text.trim();
    if (ip.isEmpty || ip.contains('something')) {
      _log('Error: No valid server IP configured!');
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Please enter a valid server IP!')),
        );
      }
      return;
    }

    _log('Target: http://$ip:8000/ — sending ${toSend.length} image(s)...');
    final serverUrl = Uri.parse('http://$ip:8000/');
    int successCount = 0;
    bool isFirstImage = true;

    for (var image in toSend) {
      try {
        final bytes = await image.readAsBytes();
        final response = await http.post(
          serverUrl,
          headers: {
            'Content-Type': 'application/octet-stream',
            if (isFirstImage) 'X-Clear-Folder': 'true',
          },
          body: bytes,
        );
        isFirstImage = false;
        if (response.statusCode == 200) {
          successCount++;
          _log('Uploaded: ${image.name} ✓');
        } else {
          _log('Failed ${image.name}: HTTP ${response.statusCode}');
        }
      } catch (e) {
        _log('Upload error: $e');
      }
    }

    _log('Done. $successCount/${toSend.length} images uploaded.');
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Sent $successCount of ${toSend.length} images.')),
      );
    }
  }

  void _showIpDialog() {
    showDialog(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Configure Server IP'),
        content: TextField(
          controller: _ipController,
          decoration: const InputDecoration(
            labelText: 'Server IP (e.g. 192.168.1.100)',
            border: OutlineInputBorder(),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () {
              Navigator.pop(context);
              _log('IP set to: ${_ipController.text.trim()}');
            },
            child: const Text('OK'),
          ),
        ],
      ),
    );
  }

  void _showReport() {
    final String ip = _ipController.text.trim();
    if (ip.isEmpty || ip.contains('something')) {
      _log('Error: Set a valid server IP before showing report!');
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Please enter a valid server IP first!')),
      );
      return;
    }
    _log('Opening report from http://$ip:8000/status ...');
    Navigator.push(
      context,
      MaterialPageRoute(builder: (context) => ReportScreen(serverIp: ip)),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Forensic Monitor'),
        backgroundColor: Theme.of(context).colorScheme.inversePrimary,
      ),
      body: Column(
        children: [
          // ── Square Camera Preview ──
          LayoutBuilder(
            builder: (context, constraints) {
              final size = constraints.maxWidth;
              return SizedBox(
                width: size,
                height: size,
                child: _isInit && _controller != null
                    ? ClipRect(
                        child: OverflowBox(
                          alignment: Alignment.center,
                          child: FittedBox(
                            fit: BoxFit.cover,
                            child: SizedBox(
                              width: size,
                              height: size / _controller!.value.aspectRatio,
                              child: CameraPreview(_controller!),
                            ),
                          ),
                        ),
                      )
                    : Container(
                        color: Colors.black,
                        child: const Center(child: CircularProgressIndicator()),
                      ),
              );
            },
          ),

          // ── Controls Row 1: Start & Stop ──
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 6.0, horizontal: 8.0),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceEvenly,
              children: [
                ElevatedButton.icon(
                  onPressed: _isCapturing ? null : _startCapture,
                  icon: const Icon(Icons.play_arrow),
                  label: const Text('Start'),
                  style: ElevatedButton.styleFrom(
                    backgroundColor: Colors.green,
                    foregroundColor: Colors.white,
                    disabledBackgroundColor: Colors.grey,
                    minimumSize: const Size(140, 44),
                  ),
                ),
                ElevatedButton.icon(
                  onPressed: !_isCapturing ? null : _stopCapture,
                  icon: const Icon(Icons.stop),
                  label: const Text('Stop & Send'),
                  style: ElevatedButton.styleFrom(
                    backgroundColor: Colors.red,
                    foregroundColor: Colors.white,
                    disabledBackgroundColor: Colors.grey,
                    minimumSize: const Size(140, 44),
                  ),
                ),
              ],
            ),
          ),

          // ── Controls Row 2: Report & IP ──
          Padding(
            padding: const EdgeInsets.only(bottom: 6.0, left: 8.0, right: 8.0),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceEvenly,
              children: [
                ElevatedButton.icon(
                  onPressed: _showReport,
                  icon: const Icon(Icons.picture_as_pdf),
                  label: const Text('Report'),
                  style: ElevatedButton.styleFrom(
                    backgroundColor: Colors.blueAccent,
                    foregroundColor: Colors.white,
                    minimumSize: const Size(140, 44),
                  ),
                ),
                ElevatedButton.icon(
                  onPressed: _showIpDialog,
                  icon: const Icon(Icons.settings_ethernet),
                  label: const Text('IP'),
                  style: ElevatedButton.styleFrom(
                    backgroundColor: Colors.blueGrey,
                    foregroundColor: Colors.white,
                    minimumSize: const Size(140, 44),
                  ),
                ),
              ],
            ),
          ),

          Text(
            _isCapturing
                ? '🔴 Recording — ${_capturedImages.length} frame(s)'
                : '⏸ Standby',
            style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 14),
          ),

          const SizedBox(height: 6),

          // ── Terminal Log Panel ──
          Expanded(
            child: Container(
              width: double.infinity,
              padding: const EdgeInsets.all(8),
              decoration: const BoxDecoration(
                color: Color(0xFF0D0D0D),
                border: Border(top: BorderSide(color: Colors.green, width: 1.5)),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text(
                    '> SYSTEM TERMINAL',
                    style: TextStyle(
                      color: Colors.green,
                      fontFamily: 'monospace',
                      fontWeight: FontWeight.bold,
                      fontSize: 12,
                    ),
                  ),
                  const Divider(color: Colors.green, thickness: 0.5, height: 8),
                  Expanded(
                    child: _logs.isEmpty
                        ? const Text(
                            '> Waiting for activity...',
                            style: TextStyle(
                              color: Colors.green,
                              fontFamily: 'monospace',
                              fontSize: 11,
                            ),
                          )
                        : ListView.builder(
                            controller: _logScrollController,
                            itemCount: _logs.length,
                            itemBuilder: (context, index) => Text(
                              '> ${_logs[index]}',
                              style: const TextStyle(
                                color: Colors.green,
                                fontFamily: 'monospace',
                                fontSize: 11,
                                height: 1.5,
                              ),
                            ),
                          ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

// ════════════════════════════════════════════════════════════
// Report Screen
// ════════════════════════════════════════════════════════════

class ReportScreen extends StatefulWidget {
  final String serverIp;
  const ReportScreen({super.key, required this.serverIp});

  @override
  State<ReportScreen> createState() => _ReportScreenState();
}

class _ReportScreenState extends State<ReportScreen> {
  Timer? _pollingTimer;
  bool _isPdfReady = false;
  Uint8List? _pdfBytes;

  @override
  void initState() {
    super.initState();
    _startPolling();
  }

  void _startPolling() {
    final serverUrl = Uri.parse('http://${widget.serverIp}:8000/status');
    _checkServer(serverUrl);
    _pollingTimer = Timer.periodic(const Duration(seconds: 2), (_) {
      _checkServer(serverUrl);
    });
  }

  Future<void> _checkServer(Uri url) async {
    try {
      final response = await http.get(url);
      if (response.statusCode == 200) {
        _pollingTimer?.cancel();
        if (mounted) {
          setState(() {
            _pdfBytes = response.bodyBytes;
            _isPdfReady = true;
          });
        }
      }
    } catch (e) {
      debugPrint('Error polling server: $e');
    }
  }

  @override
  void dispose() {
    _pollingTimer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Forensic Report'),
        backgroundColor: Colors.blueAccent,
        foregroundColor: Colors.white,
      ),
      body: _isPdfReady && _pdfBytes != null
          ? SfPdfViewer.memory(
              _pdfBytes!,
              canShowScrollHead: true,
              canShowScrollStatus: true,
            )
          : Center(
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: const [
                  CircularProgressIndicator(),
                  SizedBox(height: 20),
                  Text(
                    'Generating...',
                    style: TextStyle(fontSize: 18, fontWeight: FontWeight.w500),
                  ),
                  SizedBox(height: 10),
                  Text(
                    'Waiting for PDF report on server...',
                    style: TextStyle(fontSize: 14, color: Colors.grey),
                  ),
                ],
              ),
            ),
    );
  }
}
