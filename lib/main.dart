import 'package:flutter/material.dart';
import 'package:flutter/foundation.dart';
import 'package:ffmpeg_kit_flutter_full_gpl/ffmpeg_kit.dart';
import 'package:ffmpeg_kit_flutter_full_gpl/return_code.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:open_file/open_file.dart';
import 'package:hive_flutter/hive_flutter.dart';
import 'package:file_picker/file_picker.dart';
import 'package:path_provider/path_provider.dart';
import 'dart:io';
import 'dart:convert';
import 'dart:ui';
import 'package:path/path.dart' as p;
import 'package:flutter_animate/flutter_animate.dart';
import 'package:intl/intl.dart';

import 'models/history.dart';

void main() async {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(const VideoConverterApp());
}

class VideoConverterApp extends StatefulWidget {
  const VideoConverterApp({super.key});

  @override
  State<VideoConverterApp> createState() => _VideoConverterAppState();
}

class _VideoConverterAppState extends State<VideoConverterApp> {
  Color _seedColor = const Color(0xFF6366F1);
  bool _isInitialized = false;
  String? _initError;

  @override
  void initState() {
    super.initState();
    _initializeApp();
  }

  Future<void> _initializeApp() async {
    try {
      if (kIsWeb) {
        await Hive.initFlutter();
      } else {
        final appDir = (defaultTargetPlatform == TargetPlatform.android || defaultTargetPlatform == TargetPlatform.iOS)
            ? await getApplicationDocumentsDirectory()
            : await getApplicationSupportDirectory();
        
        final hiveDir = Directory(p.join(appDir.path, 'nexconvert_db'));
        if (!await hiveDir.exists()) await hiveDir.create(recursive: true);
        await Hive.initFlutter(hiveDir.path);
      }

      if (!Hive.isAdapterRegistered(0)) {
        Hive.registerAdapter(ConversionHistoryAdapter());
      }
      await Hive.openBox<ConversionHistory>('history');
      
      setState(() { _isInitialized = true; });
    } catch (e) {
      debugPrint("Initialization error: $e");
      setState(() { _initError = e.toString(); _isInitialized = true; });
    }
  }

  void _updateTheme(Color newColor) {
    setState(() => _seedColor = newColor);
  }

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'NexConvert Pro',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        brightness: Brightness.dark,
        colorScheme: ColorScheme.fromSeed(
          seedColor: _seedColor,
          brightness: Brightness.dark,
          primary: _seedColor,
          secondary: const Color(0xFF10B981),
          surface: const Color(0xFF0F172A),
          surfaceContainer: const Color(0xFF1E293B),
        ),
        useMaterial3: true,
      ),
      home: !_isInitialized 
        ? _buildLoadingScreen() 
        : (_initError != null ? _buildErrorScreen() : HomeScreen(onThemeChange: _updateTheme)),
    );
  }

  Widget _buildLoadingScreen() {
    return Scaffold(
      backgroundColor: const Color(0xFF0F172A),
      body: Center(
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            const Icon(Icons.auto_awesome_rounded, size: 80, color: Color(0xFF6366F1)).animate(onPlay: (controller) => controller.repeat()).shimmer(duration: 2.seconds),
            const SizedBox(height: 32),
            const CircularProgressIndicator(color: Color(0xFF6366F1)),
            const SizedBox(height: 16),
            const Text("Initializing Engines...", style: TextStyle(color: Colors.white38, letterSpacing: 1.2, fontSize: 12)),
          ],
        ),
      ),
    );
  }

  Widget _buildErrorScreen() {
    return Scaffold(
      backgroundColor: const Color(0xFF0F172A),
      body: Padding(
        padding: const EdgeInsets.all(32),
        child: Center(
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              const Icon(Icons.error_outline_rounded, size: 64, color: Colors.redAccent),
              const SizedBox(height: 24),
              const Text("Initialization Failed", style: TextStyle(fontSize: 20, fontWeight: FontWeight.bold)),
              const SizedBox(height: 12),
              Text(_initError ?? "Unknown error", textAlign: TextAlign.center, style: const TextStyle(color: Colors.white38)),
              const SizedBox(height: 32),
              ElevatedButton(onPressed: () => _initializeApp(), child: const Text("Retry")),
            ],
          ),
        ),
      ),
    );
  }
}

class HomeScreen extends StatefulWidget {
  final Function(Color) onThemeChange;
  const HomeScreen({super.key, required this.onThemeChange});

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  final Box<ConversionHistory> historyBox = Hive.box<ConversionHistory>('history');
  final TextEditingController _urlController = TextEditingController();
  
  bool _isConverting = false;
  String _status = "Ready";
  double _progress = 0.0;
  String _speed = "";
  
  String? _ffmpegPath;
  String? _ytdlpPath;

  // Quality & GIF Settings
  String _audioBitrate = "192k";
  String _videoResolution = "1080";
  String _compressionTarget = "Balanced";
  double _gifSpeed = 1.0;

  // Trimmer Settings
  double _startTime = 0.0;
  double _endTime = 0.0;
  bool _useTrimming = false;

  // Metadata Settings
  final TextEditingController _titleController = TextEditingController();
  final TextEditingController _artistController = TextEditingController();
  final TextEditingController _albumController = TextEditingController();

  // Creative Suite Settings
  final TextEditingController _watermarkController = TextEditingController();
  String _rotation = "None";
  bool _flipHorizontal = false;
  bool _flipVertical = false;
  String? _subtitlePath;

  // Cropping State
  final TextEditingController _cropWController = TextEditingController();
  final TextEditingController _cropHController = TextEditingController();
  final TextEditingController _cropXController = TextEditingController();
  final TextEditingController _cropYController = TextEditingController();

  // Media Lab Settings
  String? _audioLabPath;
  String? _imageLabPath;

  List<File> _batchQueue = [];
  int _currentBatchIndex = 0;

  final FlutterLocalNotificationsPlugin _notifications = FlutterLocalNotificationsPlugin();

  @override
  void initState() {
    super.initState();
    _findBinaries();
    _initNotifications();
    if (kIsWeb) {
      Future.delayed(Duration.zero, () => _showWebWarning());
    }
  }

  void _showWebWarning() {
    showDialog(
      context: context,
      barrierDismissible: false,
      builder: (context) => AlertDialog(
        backgroundColor: const Color(0xFF1E293B),
        title: const Text("Web Testing Warning"),
        content: const Text("You are currently running in a Web browser. Native video conversion (FFmpeg) is NOT supported on Web.\n\nTo use this app properly, please build the Android APK or run it on a Windows/macOS desktop."),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context), child: const Text("I Understand")),
        ],
      ),
    );
  }

  void _showErrorDialog(String title, String logs, String? stackTrace) {
    showDialog(
      context: context,
      builder: (context) => AlertDialog(
        backgroundColor: const Color(0xFF0F172A),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
        title: Text(title, style: const TextStyle(color: Colors.redAccent)),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text("Engine Logs:", style: TextStyle(fontWeight: FontWeight.bold, fontSize: 12, color: Colors.white60)),
              const SizedBox(height: 8),
              Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(color: Colors.black, borderRadius: BorderRadius.circular(8)),
                child: Text(logs, style: const TextStyle(fontFamily: 'monospace', fontSize: 10, color: Colors.greenAccent)),
              ),
              if (stackTrace != null && stackTrace.isNotEmpty) ...[
                const SizedBox(height: 16),
                const Text("Stack Trace:", style: TextStyle(fontWeight: FontWeight.bold, fontSize: 12, color: Colors.white60)),
                const SizedBox(height: 8),
                Text(stackTrace, style: const TextStyle(fontFamily: 'monospace', fontSize: 10, color: Colors.redAccent)),
              ]
            ],
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context), child: const Text("Close")),
        ],
      ),
    );
  }

  Future<void> _initNotifications() async {
    if (kIsWeb) return;
    try {
      const android = AndroidInitializationSettings('@mipmap/ic_launcher');
      const ios = DarwinInitializationSettings();
      // Using dynamic to bypass web compilation errors for mobile-only package
      await (_notifications as dynamic).initialize(
        InitializationSettings(android: android, iOS: ios),
      );
    } catch (e) {
      debugPrint("Notifications init suppressed on this platform: $e");
    }
  }

  Future<void> _findBinaries() async {
    if (kIsWeb) return;

    // On Android/iOS, FFmpegKit handles everything natively — no system binary needed.
    if (!kIsWeb && (defaultTargetPlatform == TargetPlatform.android || defaultTargetPlatform == TargetPlatform.iOS)) {
      setState(() => _ffmpegPath = 'ffmpegkit'); // Marker to indicate FFmpegKit is available
      return;
    }

    // Desktop only: find ffmpeg and yt-dlp system binaries
    try {
      final result = await Process.run('ffmpeg', ['-version']);
      if (result.exitCode == 0) setState(() => _ffmpegPath = 'ffmpeg');
    } catch (_) {
      final paths = [
        p.join(!kIsWeb ? (Platform.environment['LOCALAPPDATA'] ?? '') : '', 'Microsoft', 'WinGet', 'Links', 'ffmpeg.exe'),
        r'C:\ffmpeg\bin\ffmpeg.exe',
      ];
      for (final path in paths) {
        if (await File(path).exists()) {
          setState(() => _ffmpegPath = path);
          break;
        }
      }
    }

    try {
      final result = await Process.run('yt-dlp', ['--version']);
      if (result.exitCode == 0) setState(() => _ytdlpPath = 'yt-dlp');
    } catch (_) {
      final paths = [
        p.join(!kIsWeb ? (Platform.environment['LOCALAPPDATA'] ?? '') : '', 'Microsoft', 'WinGet', 'Links', 'yt-dlp.exe'),
      ];
      for (final path in paths) {
        if (await File(path).exists()) {
          setState(() => _ytdlpPath = path);
          break;
        }
      }
    }
  }

  void _parseDownloadProgress(String line) {
    final regExp = RegExp(r'\[download\]\s+(\d+\.\d+)%\s+of\s+.*\s+at\s+(.*)\s+ETA');
    final match = regExp.firstMatch(line);
    if (match != null) {
      setState(() {
        _progress = double.parse(match.group(1)!) / 100.0;
        _speed = match.group(2)!.trim();
        _status = "Downloading... (${( _progress * 100).toStringAsFixed(1)}%)";
      });
    }
  }

  Future<void> _downloadFromUrl() async {
    final url = _urlController.text.trim();
    if (url.isEmpty) return;

    // yt-dlp is a desktop-only tool
    if (!kIsWeb && (defaultTargetPlatform == TargetPlatform.android || defaultTargetPlatform == TargetPlatform.iOS)) {
      _showSnackBar("Cloud download is only available on desktop.", Colors.orange);
      return;
    }

    if (_ytdlpPath == null) {
      _showSnackBar("yt-dlp engine not found.", Colors.red);
      return;
    }

    setState(() { _isConverting = true; _status = "Connecting..."; _progress = 0.0; _speed = ""; });

    try {
      final dir = await getApplicationDocumentsDirectory();
      final downloadDir = Directory(p.join(dir.path, 'NexConvert Downloads'));
      if (!await downloadDir.exists()) await downloadDir.create();

      final process = await Process.start(_ytdlpPath!, [
        '-o', p.join(downloadDir.path, '%(title)s.%(ext)s'),
        '--no-playlist', '--embed-thumbnail', '--add-metadata', '--newline', url
      ]);

      process.stdout.transform(utf8.decoder).listen((data) {
        for (final line in data.split('\n')) {
          if (line.contains('[download]')) _parseDownloadProgress(line);
        }
      });

      final exitCode = await process.exitCode;
      if (exitCode == 0) {
        _showSnackBar("Download Successful!", Colors.green);
        _notify("Download Finished", "Your video is ready in the downloads folder.");
        _urlController.clear();
        if (!kIsWeb && defaultTargetPlatform == TargetPlatform.windows) Process.run('explorer', [downloadDir.path]);
      } else {
        _showSnackBar("Download failed.", Colors.red);
      }
    } catch (e) {
      _showSnackBar("Error: $e", Colors.red);
    } finally {
      setState(() { _isConverting = false; _status = "Ready"; });
    }
  }

  void _showThemePicker() {
    final colors = [const Color(0xFF6366F1), Colors.pinkAccent, Colors.tealAccent, Colors.orangeAccent, Colors.amberAccent, Colors.redAccent, Colors.lightBlueAccent, Colors.deepPurpleAccent];
    showDialog(
      context: context,
      builder: (context) => BackdropFilter(
        filter: ImageFilter.blur(sigmaX: 5, sigmaY: 5),
        child: AlertDialog(
          backgroundColor: const Color(0xFF1E293B).withValues(alpha: 0.9),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(24), side: const BorderSide(color: Colors.white12)),
          title: const Text("Select App Persona"),
          content: Wrap(
            spacing: 16,
            runSpacing: 16,
            alignment: WrapAlignment.center,
            children: colors.map((color) => InkWell(
              onTap: () { widget.onThemeChange(color); Navigator.pop(context); },
              child: Container(
                width: 60, height: 60,
                decoration: BoxDecoration(color: color, shape: BoxShape.circle, border: Border.all(color: Colors.white30, width: 2), boxShadow: [BoxShadow(color: color.withValues(alpha: 0.3), blurRadius: 10, spreadRadius: 1)]),
              ).animate().scale(delay: 50.ms),
            )).toList(),
          ),
        ),
      ),
    );
  }

  void _showQualitySettings() {
    showDialog(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, setDialogState) => BackdropFilter(
          filter: ImageFilter.blur(sigmaX: 5, sigmaY: 5),
          child: AlertDialog(
            backgroundColor: const Color(0xFF1E293B).withValues(alpha: 0.9),
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(24)),
            title: const Text("Output Preferences"),
            content: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                _buildSettingRow("Audio Bitrate", _audioBitrate, ["128k", "192k", "320k"], (val) {
                  setState(() => _audioBitrate = val!);
                  setDialogState(() {});
                }),
                const SizedBox(height: 20),
                _buildSettingRow("Video Resolution", _videoResolution, ["480", "720", "1080"], (val) {
                  setState(() => _videoResolution = val!);
                  setDialogState(() {});
                }),
                const SizedBox(height: 20),
                _buildSettingRow("Compression Target", _compressionTarget, ["High Quality", "Balanced", "Small Size", "Extreme"], (val) {
                  setState(() => _compressionTarget = val!);
                  setDialogState(() {});
                }),
                const SizedBox(height: 20),
                const Text("GIF Playback Speed", style: TextStyle(fontSize: 14, color: Colors.white70)),
                Slider(
                  value: _gifSpeed,
                  min: 0.5, max: 2.0, divisions: 6,
                  label: "${_gifSpeed}x",
                  onChanged: (val) {
                    setState(() => _gifSpeed = val);
                    setDialogState(() {});
                  },
                ),
              ],
            ),
            actions: [TextButton(onPressed: () => Navigator.pop(context), child: const Text("Apply"))],
          ),
        ),
      ),
    );
  }

  void _showMediaLab() {
    showDialog(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, setDialogState) => BackdropFilter(
          filter: ImageFilter.blur(sigmaX: 5, sigmaY: 5),
          child: AlertDialog(
            backgroundColor: const Color(0xFF1E293B).withValues(alpha: 0.9),
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(24)),
            title: const Row(children: [Icon(Icons.science_rounded, color: Colors.indigoAccent), SizedBox(width: 12), Text("Media Lab")]),
            content: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Text("Create a video by combining audio and a static image.", style: TextStyle(color: Colors.white38, fontSize: 13)),
                const SizedBox(height: 24),
                _buildLabPicker("1. Select Audio (MP3)", _audioLabPath, Icons.music_note_rounded, () async {
                  FilePickerResult? r = await FilePicker.pickFiles(type: FileType.audio);
                  if (r != null) { setState(() => _audioLabPath = r.files.single.path); setDialogState(() {}); }
                }),
                const SizedBox(height: 12),
                _buildLabPicker("2. Select Image (JPG/PNG)", _imageLabPath, Icons.image_rounded, () async {
                  FilePickerResult? r = await FilePicker.pickFiles(type: FileType.image);
                  if (r != null) { setState(() => _imageLabPath = r.files.single.path); setDialogState(() {}); }
                }),
                const SizedBox(height: 24),
                const Divider(color: Colors.white10),
                const SizedBox(height: 12),
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    const Text("Engine Status", style: TextStyle(color: Colors.white38, fontSize: 13)),
                    TextButton.icon(
                      onPressed: () => _updateEngines(),
                      icon: const Icon(Icons.system_update_rounded, size: 16),
                      label: const Text("Update yt-dlp", style: TextStyle(fontSize: 12)),
                    ),
                  ],
                ),
              ],
            ),
            actions: [
              TextButton(onPressed: () => Navigator.pop(context), child: const Text("Close")),
              ElevatedButton(
                onPressed: (_audioLabPath != null && _imageLabPath != null) ? () { Navigator.pop(context); _convertAudioToVideo(); } : null,
                child: const Text("Generate Video"),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildLabPicker(String label, String? path, IconData icon, VoidCallback onTap) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(16),
      child: Container(
        padding: const EdgeInsets.all(16),
        decoration: BoxDecoration(color: Colors.black26, borderRadius: BorderRadius.circular(16), border: Border.all(color: path != null ? Colors.indigoAccent.withValues(alpha: 0.3) : Colors.white10)),
        child: Row(children: [
          Icon(icon, color: path != null ? Colors.indigoAccent : Colors.white24),
          const SizedBox(width: 16),
          Expanded(child: Text(path != null ? p.basename(path) : label, style: TextStyle(color: path != null ? Colors.white : Colors.white38, fontSize: 13), overflow: TextOverflow.ellipsis)),
        ]),
      ),
    );
  }

  void _showCreativeSuite() {
    showDialog(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, setDialogState) => BackdropFilter(
          filter: ImageFilter.blur(sigmaX: 5, sigmaY: 5),
          child: AlertDialog(
            backgroundColor: const Color(0xFF1E293B).withValues(alpha: 0.9),
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(24)),
            title: const Row(children: [Icon(Icons.auto_awesome_rounded, color: Colors.pinkAccent), SizedBox(width: 12), Text("Creative Suite")]),
            content: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text("Watermark Text", style: TextStyle(fontSize: 13, color: Colors.white38)),
                  const SizedBox(height: 8),
                  TextField(
                    controller: _watermarkController,
                    decoration: InputDecoration(hintText: "Enter overlay text...", filled: true, fillColor: Colors.black26, border: OutlineInputBorder(borderRadius: BorderRadius.circular(12), borderSide: BorderSide.none)),
                  ),
                  const SizedBox(height: 20),
                  const Text("Orientation", style: TextStyle(fontSize: 13, color: Colors.white38)),
                  const SizedBox(height: 8),
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 12),
                    decoration: BoxDecoration(color: Colors.black26, borderRadius: BorderRadius.circular(12)),
                    child: DropdownButtonHideUnderline(
                      child: DropdownButton<String>(
                        value: _rotation, isExpanded: true,
                        items: ["None", "90° CW", "180°", "90° CCW"].map((e) => DropdownMenuItem(value: e, child: Text(e))).toList(),
                        onChanged: (val) { setState(() => _rotation = val!); setDialogState(() {}); },
                      ),
                    ),
                  ),
                  const SizedBox(height: 12),
                  Row(
                    children: [
                      Expanded(child: _buildToggleCard("Flip H", _flipHorizontal, (v) { setState(() => _flipHorizontal = v); setDialogState(() {}); })),
                      const SizedBox(width: 12),
                      Expanded(child: _buildToggleCard("Flip V", _flipVertical, (v) { setState(() => _flipVertical = v); setDialogState(() {}); })),
                    ],
                  ),
                  const SizedBox(height: 20),
                  const Text("Subtitles (SRT)", style: TextStyle(fontSize: 13, color: Colors.white38)),
                  const SizedBox(height: 8),
                  InkWell(
                    onTap: () async {
                      FilePickerResult? r = await FilePicker.pickFiles(type: FileType.custom, allowedExtensions: ['srt']);
                      if (r != null) { setState(() => _subtitlePath = r.files.single.path); setDialogState(() {}); }
                    },
                    child: Container(
                      padding: const EdgeInsets.all(16),
                      decoration: BoxDecoration(color: Colors.black26, borderRadius: BorderRadius.circular(12), border: Border.all(color: _subtitlePath != null ? Colors.pinkAccent.withValues(alpha: 0.3) : Colors.transparent)),
                      child: Row(children: [
                        Icon(Icons.subtitles_rounded, size: 18, color: _subtitlePath != null ? Colors.pinkAccent : Colors.white38),
                        const SizedBox(width: 12),
                        Expanded(child: Text(_subtitlePath != null ? p.basename(_subtitlePath!) : "Select .srt file", style: TextStyle(color: _subtitlePath != null ? Colors.white : Colors.white38, fontSize: 13), overflow: TextOverflow.ellipsis)),
                        if (_subtitlePath != null) IconButton(icon: const Icon(Icons.close, size: 16), onPressed: () { setState(() => _subtitlePath = null); setDialogState(() {}); }),
                      ]),
                    ),
                  ),
                  const SizedBox(height: 20),
                  const Text("Crop Video (W:H:X:Y)", style: TextStyle(fontSize: 13, color: Colors.white38)),
                  const SizedBox(height: 8),
                  Row(
                    children: [
                      Expanded(child: _buildCropInput(_cropWController, "Width")),
                      const SizedBox(width: 8),
                      Expanded(child: _buildCropInput(_cropHController, "Height")),
                      const SizedBox(width: 8),
                      Expanded(child: _buildCropInput(_cropXController, "X")),
                      const SizedBox(width: 8),
                      Expanded(child: _buildCropInput(_cropYController, "Y")),
                    ],
                  ),
                ],
              ),
            ),
            actions: [TextButton(onPressed: () => Navigator.pop(context), child: const Text("Apply Tools"))],
          ),
        ),
      ),
    );
  }

  Widget _buildToggleCard(String label, bool active, Function(bool) onChanged) {
    return InkWell(
      onTap: () => onChanged(!active),
      borderRadius: BorderRadius.circular(12),
      child: Container(
        padding: const EdgeInsets.symmetric(vertical: 12),
        decoration: BoxDecoration(color: active ? Colors.pinkAccent.withValues(alpha: 0.1) : Colors.black26, borderRadius: BorderRadius.circular(12), border: Border.all(color: active ? Colors.pinkAccent.withValues(alpha: 0.3) : Colors.transparent)),
        child: Center(child: Text(label, style: TextStyle(color: active ? Colors.pinkAccent : Colors.white60, fontWeight: active ? FontWeight.bold : FontWeight.normal))),
      ),
    );
  }

  Widget _buildCropInput(TextEditingController controller, String label) {
    return TextField(
      controller: controller,
      style: const TextStyle(fontSize: 12),
      keyboardType: TextInputType.number,
      decoration: InputDecoration(
        hintText: label,
        hintStyle: const TextStyle(fontSize: 10),
        filled: true,
        fillColor: Colors.black26,
        contentPadding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
        border: OutlineInputBorder(borderRadius: BorderRadius.circular(8), borderSide: BorderSide.none),
      ),
    );
  }

  Widget _buildSettingRow(String title, String current, List<String> options, Function(String?) onChanged) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(title, style: const TextStyle(fontSize: 14, color: Colors.white70)),
        const SizedBox(height: 8),
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 12),
          decoration: BoxDecoration(color: Colors.black26, borderRadius: BorderRadius.circular(12)),
          child: DropdownButtonHideUnderline(
            child: DropdownButton<String>(
              value: current, isExpanded: true,
              items: options.map((e) => DropdownMenuItem(value: e, child: Text(e))).toList(),
              onChanged: onChanged,
            ),
          ),
        ),
      ],
    );
  }

  void _handleFiles(List<File> files) {
    if (files.isEmpty) return;
    setState(() {
      _batchQueue = files;
      _currentBatchIndex = 0;
    });
    
    if (files.length == 1) {
      _showTrimmerDialog(files.first);
    } else {
      _showFormatDialog(files.first); // For batch, we skip trimmer and use first file as proxy for format choice
    }
  }

  void _showTrimmerDialog(File file) {
    showDialog(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, setDialogState) => BackdropFilter(
          filter: ImageFilter.blur(sigmaX: 5, sigmaY: 5),
          child: AlertDialog(
            backgroundColor: const Color(0xFF1E293B).withValues(alpha: 0.9),
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(24)),
            title: const Row(children: [Icon(Icons.content_cut_rounded, color: Colors.amber), SizedBox(width: 12), Text("Clip Media")]),
            content: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Text("Select the duration you want to keep.", style: TextStyle(color: Colors.white60, fontSize: 13)),
                const SizedBox(height: 24),
                Row(
                  children: [
                    Expanded(child: _buildTimeInput("Start (s)", (v) => _startTime = double.tryParse(v) ?? 0.0)),
                    const SizedBox(width: 16),
                    Expanded(child: _buildTimeInput("End (s)", (v) => _endTime = double.tryParse(v) ?? 0.0)),
                  ],
                ),
                const SizedBox(height: 20),
                Container(
                  padding: const EdgeInsets.all(4),
                  decoration: BoxDecoration(color: Colors.white.withValues(alpha: 0.05), borderRadius: BorderRadius.circular(16)),
                  child: SwitchListTile(
                    title: const Text("Enable Trimming", style: TextStyle(fontSize: 14)),
                    secondary: Icon(Icons.check_circle_outline, color: _useTrimming ? Colors.greenAccent : Colors.white24),
                    value: _useTrimming,
                    onChanged: (val) { setDialogState(() => _useTrimming = val); setState(() => _useTrimming = val); },
                  ),
                ),
              ],
            ),
            actions: [
              TextButton(onPressed: () => Navigator.pop(context), child: const Text("Skip")),
              ElevatedButton(onPressed: () { Navigator.pop(context); _showFormatDialog(file); }, child: const Text("Next Step")),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildTimeInput(String label, Function(String) onChanged) {
    return TextField(
      decoration: InputDecoration(labelText: label, filled: true, fillColor: Colors.black26, border: OutlineInputBorder(borderRadius: BorderRadius.circular(12), borderSide: BorderSide.none)),
      keyboardType: TextInputType.number,
      onChanged: onChanged,
    );
  }

  void _showFormatDialog(File inputFile) {
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (context) => BackdropFilter(
        filter: ImageFilter.blur(sigmaX: 10, sigmaY: 10),
        child: Container(
          height: MediaQuery.of(context).size.height * 0.85,
          padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 20),
          decoration: const BoxDecoration(color: Color(0xFF111827), borderRadius: BorderRadius.vertical(top: Radius.circular(32))),
          child: Column(
            children: [
              Container(width: 40, height: 4, decoration: BoxDecoration(color: Colors.white24, borderRadius: BorderRadius.circular(2))),
              const SizedBox(height: 24),
              Row(children: [
                Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(_batchQueue.length > 1 ? "Batch: ${_batchQueue.length} files" : p.basename(inputFile.path), style: const TextStyle(fontSize: 18, fontWeight: FontWeight.bold), maxLines: 1, overflow: TextOverflow.ellipsis),
                  if (_useTrimming && _batchQueue.length == 1) Text("Trim Active: ${_startTime}s - ${_endTime}s", style: const TextStyle(color: Colors.amber, fontSize: 12, fontWeight: FontWeight.bold)),
                ])),
              ]),
              const SizedBox(height: 24),
              Expanded(
                child: ListView(
                  children: [
                    const Text("VIDEO FORMATS", style: TextStyle(fontSize: 11, fontWeight: FontWeight.bold, color: Colors.white38, letterSpacing: 1.2)),
                    const SizedBox(height: 12),
                    _buildFormatCard(Icons.video_library_rounded, "Convert to MP4", "Universal compatibility (H.264)", Colors.teal, () { Navigator.pop(context); _startBatchConversion('mp4'); }),
                    const SizedBox(height: 8),
                    _buildFormatCard(Icons.movie_filter_rounded, "Convert to MKV", "Matroska Multimedia Container", Colors.cyanAccent, () { Navigator.pop(context); _startBatchConversion('mkv'); }),
                    const SizedBox(height: 8),
                    _buildFormatCard(Icons.movie_rounded, "Convert to MOV", "Apple QuickTime format", Colors.blueGrey, () { Navigator.pop(context); _startBatchConversion('mov'); }),
                    const SizedBox(height: 8),
                    _buildFormatCard(Icons.video_settings_rounded, "Convert to AVI", "Audio Video Interleave", Colors.brown, () { Navigator.pop(context); _startBatchConversion('avi'); }),
                    const SizedBox(height: 8),
                    _buildFormatCard(Icons.web_rounded, "Convert to WebM", "Modern web format (VP9)", Colors.indigoAccent, () { Navigator.pop(context); _startBatchConversion('webm'); }),
                    const SizedBox(height: 8),
                    _buildFormatCard(Icons.animation_rounded, "Convert to GIF", "Custom speed and resolution", Colors.orange, () { Navigator.pop(context); _startBatchConversion('gif'); }),
                    
                    const SizedBox(height: 24),
                    const Text("AUDIO FORMATS", style: TextStyle(fontSize: 11, fontWeight: FontWeight.bold, color: Colors.white38, letterSpacing: 1.2)),
                    const SizedBox(height: 12),
                    _buildFormatCard(Icons.audiotrack_rounded, "Convert to MP3", "High quality audio (320kbps)", Colors.blue, () { 
                      Navigator.pop(context); 
                      if (_batchQueue.length == 1) { _showMetadataDialog(_batchQueue.first); } else { _startBatchConversion('mp3'); }
                    }),
                    const SizedBox(height: 8),
                    _buildFormatCard(Icons.graphic_eq_rounded, "Convert to WAV", "Uncompressed lossless audio", Colors.deepPurpleAccent, () { Navigator.pop(context); _startBatchConversion('wav'); }),
                    const SizedBox(height: 8),
                    _buildFormatCard(Icons.audiotrack_rounded, "Convert to FLAC", "Free Lossless Audio Codec", Colors.lightBlueAccent, () { Navigator.pop(context); _startBatchConversion('flac'); }),
                    const SizedBox(height: 8),
                    _buildFormatCard(Icons.music_note_rounded, "Convert to AAC", "Advanced Audio Coding", Colors.redAccent, () { Navigator.pop(context); _startBatchConversion('aac'); }),
                    const SizedBox(height: 8),
                    _buildFormatCard(Icons.music_video_rounded, "Convert to M4A", "Apple Lossless variant", Colors.pinkAccent, () { Navigator.pop(context); _startBatchConversion('m4a'); }),
                    const SizedBox(height: 8),
                    _buildFormatCard(Icons.library_music_rounded, "Convert to OGG", "Ogg Vorbis audio", Colors.greenAccent, () { Navigator.pop(context); _startBatchConversion('ogg'); }),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildFormatCard(IconData icon, String title, String sub, Color color, VoidCallback onTap) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(20),
      child: Container(
        padding: const EdgeInsets.all(20),
        decoration: BoxDecoration(color: color.withValues(alpha: 0.08), borderRadius: BorderRadius.circular(20), border: Border.all(color: color.withValues(alpha: 0.15))),
        child: Row(children: [
          Container(padding: const EdgeInsets.all(12), decoration: BoxDecoration(color: color.withValues(alpha: 0.1), borderRadius: BorderRadius.circular(14)), child: Icon(icon, color: color)),
          const SizedBox(width: 20),
          Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [Text(title, style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 16)), Text(sub, style: const TextStyle(color: Colors.white54, fontSize: 12))])),
          const Icon(Icons.arrow_forward_ios_rounded, size: 16, color: Colors.white24),
        ]),
      ),
    );
  }

  void _showMetadataDialog(File file) {
    _titleController.text = p.basenameWithoutExtension(file.path);
    _artistController.clear();
    _albumController.clear();

    showDialog(
      context: context,
      builder: (context) => BackdropFilter(
        filter: ImageFilter.blur(sigmaX: 5, sigmaY: 5),
        child: AlertDialog(
          backgroundColor: const Color(0xFF1E293B).withValues(alpha: 0.9),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(24)),
          title: const Row(children: [Icon(Icons.edit_note_rounded, color: Colors.blueAccent), SizedBox(width: 12), Text("MP3 Metadata")]),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              _buildMetadataInput("Title", _titleController),
              const SizedBox(height: 12),
              _buildMetadataInput("Artist", _artistController),
              const SizedBox(height: 12),
              _buildMetadataInput("Album", _albumController),
            ],
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(context), child: const Text("Skip")),
            ElevatedButton(onPressed: () { Navigator.pop(context); _startBatchConversion('mp3'); }, child: const Text("Start Conversion")),
          ],
        ),
      ),
    );
  }

  Widget _buildMetadataInput(String label, TextEditingController controller) {
    return TextField(
      controller: controller,
      decoration: InputDecoration(
        labelText: label,
        labelStyle: const TextStyle(color: Colors.white38, fontSize: 13),
        filled: true, fillColor: Colors.black26,
        border: OutlineInputBorder(borderRadius: BorderRadius.circular(12), borderSide: BorderSide.none),
        contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
      ),
    );
  }

  Future<void> _startBatchConversion(String outputFormat) async {
    setState(() {
      _isConverting = true;
      _currentBatchIndex = 0;
    });

    for (int i = 0; i < _batchQueue.length; i++) {
      if (!_isConverting) break; // User cancelled
      setState(() {
        _currentBatchIndex = i;
        _status = _batchQueue.length > 1 
          ? "Processing ${i + 1} of ${_batchQueue.length}..." 
          : "Processing Media...";
      });
      await _convertVideo(_batchQueue[i], outputFormat);
    }

    setState(() {
      _isConverting = false;
      _status = "Ready";
      _batchQueue = [];
    });

    if (_isConverting == false) {
      _notify("Batch Complete", "Successfully processed all files in the queue.");
    }
  }

  Future<void> _convertVideo(File inputFile, String outputFormat) async {
    if (kIsWeb) {
      _showSnackBar("Web conversion is not supported. Please use the Android APK.", Colors.orange);
      return;
    }
    
    if (_ffmpegPath == null) {
      _showSnackBar("Engine not ready. Please restart the app.", Colors.red);
      return;
    }

    final directory = await getApplicationDocumentsDirectory();
    final outputPath = p.join(directory.path, "${p.basenameWithoutExtension(inputFile.path)}_${DateTime.now().millisecondsSinceEpoch}.$outputFormat");

    _showSnackBar("Conversion started...", Colors.blue);
    setState(() { _isConverting = true; _status = "Processing..."; _progress = 0.0; });

    // Build Video Filter String
    List<String> filters = [];
    
    // 1. Resolution (already handled by scale filter if added later, but we'll integrate it)
    if (outputFormat != 'mp3' && outputFormat != 'gif') {
      filters.add('scale=-2:$_videoResolution');
    } else if (outputFormat == 'gif') {
       filters.add('setpts=${1.0 / _gifSpeed}*PTS,fps=10,scale=480:-1:flags=lanczos');
    }

    // 2. Orientation & Flip
    if (_rotation == "90° CW") filters.add('transpose=1');
    if (_rotation == "180°") filters.add('transpose=2,transpose=2');
    if (_rotation == "90° CCW") filters.add('transpose=2');
    if (_flipHorizontal) filters.add('hflip');
    if (_flipVertical) filters.add('vflip');

    // 3. Watermark
    if (_watermarkController.text.isNotEmpty) {
      // Escape for FFmpeg: replace ' with '' and : with \:
      String cleanText = _watermarkController.text.replaceAll("'", "''").replaceAll(":", "\\:");
      filters.add("drawtext=text='$cleanText':x=w-tw-20:y=h-th-20:fontsize=32:fontcolor=white@0.7:box=1:boxcolor=black@0.4:boxborderw=5");
    }

    // 4. Subtitles (Burn-in)
    if (_subtitlePath != null && outputFormat != 'mp3') {
      // FFmpeg subtitles filter needs paths with escaped backslashes on Windows
      String subPath = _subtitlePath!.replaceAll(r'\', '/').replaceAll(':', r'\:');
      filters.add("subtitles='$subPath'");
    }

    // 5. Cropping
    if (_cropWController.text.isNotEmpty && _cropHController.text.isNotEmpty) {
      String w = _cropWController.text;
      String h = _cropHController.text;
      String x = _cropXController.text.isEmpty ? "0" : _cropXController.text;
      String y = _cropYController.text.isEmpty ? "0" : _cropYController.text;
      filters.add("crop=$w:$h:$x:$y");
    }

    List<String> args = [];
    if (_useTrimming) args.addAll(['-ss', _startTime.toString(), '-to', _endTime.toString()]);
    args.addAll(['-i', inputFile.path]);

    if (outputFormat == 'mp3') {
      args.addAll(['-vn', '-c:a', 'libmp3lame', '-ab', _audioBitrate]);
      if (_batchQueue.length == 1) {
        if (_titleController.text.isNotEmpty) args.addAll(['-metadata', 'title=${_titleController.text}']);
        if (_artistController.text.isNotEmpty) args.addAll(['-metadata', 'artist=${_artistController.text}']);
        if (_albumController.text.isNotEmpty) args.addAll(['-metadata', 'album=${_albumController.text}']);
      }
      args.addAll(['-y', outputPath]);
    } else {
      if (filters.isNotEmpty) {
        args.addAll(['-vf', filters.join(',')]);
      }
      
      if (outputFormat == 'mp4' || outputFormat == 'mkv' || outputFormat == 'mov' || outputFormat == 'avi') {
        String crf = "23";
        if (_compressionTarget == "High Quality") crf = "18";
        if (_compressionTarget == "Small Size") crf = "28";
        if (_compressionTarget == "Extreme") crf = "32";
        args.addAll(['-c:v', 'libx264', '-crf', crf, '-preset', 'slow']);
      } else if (outputFormat == 'webm') {
        args.addAll(['-c:v', 'libvpx-vp9', '-crf', '30', '-b:v', '0', '-c:a', 'libopus']);
      } else if (outputFormat == 'flac') {
        args.addAll(['-c:a', 'flac']);
      } else if (outputFormat == 'wav') {
        args.addAll(['-c:a', 'pcm_s16le']);
      } else if (outputFormat == 'aac' || outputFormat == 'm4a') {
        args.addAll(['-c:a', 'aac', '-b:a', '192k']);
      } else if (outputFormat == 'ogg') {
        args.addAll(['-c:a', 'libvorbis', '-q:a', '5']);
      }
      
      args.addAll(['-y', outputPath]);
    }

    try {
      bool success = false;
      if (!kIsWeb && (defaultTargetPlatform == TargetPlatform.android || defaultTargetPlatform == TargetPlatform.iOS)) {
        final session = await FFmpegKit.executeWithArguments(args);
        final returnCode = await session.getReturnCode();
        success = ReturnCode.isSuccess(returnCode);
        
        if (!success) {
          final logs = await session.getOutput();
          final failStackTrace = await session.getFailStackTrace();
          debugPrint("FFmpeg Error: $logs");
          _showErrorDialog("Conversion Failed", logs ?? "Unknown error", failStackTrace);
        }
      } else {
        if (_ffmpegPath == null) {
          _showSnackBar("FFmpeg engine not found.", Colors.red);
          return;
        }
        final result = await Process.run(_ffmpegPath!, args);
        success = result.exitCode == 0;
        if (!success) {
          _showErrorDialog("Desktop Error", result.stderr.toString(), "");
        }
      }

      if (success) {
        historyBox.add(ConversionHistory(fileName: p.basename(outputPath), filePath: outputPath, format: outputFormat, dateTime: DateTime.now()));
        _showSnackBar("Success! File saved.", Colors.green);
        if (!kIsWeb && defaultTargetPlatform != TargetPlatform.android && defaultTargetPlatform != TargetPlatform.iOS) {
           _notify("Conversion Complete", "Your file is ready: ${p.basename(outputPath)}");
        }
      }
    } catch (e) {
      _showSnackBar("Error: $e", Colors.red);
    } finally {
      setState(() { _isConverting = false; _status = "Ready"; _useTrimming = false; });
    }
  }

  Future<void> _convertAudioToVideo() async {
    if (_audioLabPath == null || _imageLabPath == null || _ffmpegPath == null) return;
    
    final directory = await getApplicationDocumentsDirectory();
    final outputPath = p.join(directory.path, "AudioVideo_${DateTime.now().millisecondsSinceEpoch}.mp4");

    setState(() { _isConverting = true; _status = "Synthesizing Video..."; _progress = 0.0; });

    // FFmpeg command for Audio + Static Image
    final args = [
      '-loop', '1',
      '-i', _imageLabPath!,
      '-i', _audioLabPath!,
      '-c:v', 'libx264',
      '-tune', 'stillimage',
      '-c:a', 'aac',
      '-b:a', '192k',
      '-pix_fmt', 'yuv420p',
      '-shortest',
      '-y', outputPath
    ];

    try {
      bool success = false;
      if (!kIsWeb && (defaultTargetPlatform == TargetPlatform.android || defaultTargetPlatform == TargetPlatform.iOS)) {
        final session = await FFmpegKit.executeWithArguments(args);
        final returnCode = await session.getReturnCode();
        success = ReturnCode.isSuccess(returnCode);
        if (!success) {
           final logs = await session.getOutput();
           _showErrorDialog("Synthesis Failed", logs ?? "Unknown error", "");
        }
      } else {
        final result = await Process.run(_ffmpegPath!, args);
        success = result.exitCode == 0;
        if (!success) _showSnackBar("Synthesis failed on desktop.", Colors.red);
      }

      if (success) {
        historyBox.add(ConversionHistory(fileName: p.basename(outputPath), filePath: outputPath, format: 'mp4', dateTime: DateTime.now()));
        _showSnackBar("Video Generated Successfully!", Colors.green);
        setState(() { _audioLabPath = null; _imageLabPath = null; });
      }
    } catch (e) { _showSnackBar("Error: $e", Colors.red); }
    finally { setState(() { _isConverting = false; _status = "Ready"; }); }
  }

  Future<void> _updateEngines() async {
    if (!kIsWeb && (defaultTargetPlatform == TargetPlatform.android || defaultTargetPlatform == TargetPlatform.iOS)) {
      _showSnackBar("Engine update is only available on desktop.", Colors.orange);
      return;
    }
    if (_ytdlpPath == null) return;
    setState(() { _isConverting = true; _status = "Updating Engines..."; });
    try {
      final result = await Process.run(_ytdlpPath!, ['-U']);
      _showSnackBar(result.stdout.toString().contains("up to date") ? "Engines are already up to date!" : "Successfully updated yt-dlp!", Colors.blueAccent);
    } catch (e) { _showSnackBar("Update failed: $e", Colors.red); }
    finally { setState(() { _isConverting = false; _status = "Ready"; }); }
  }

  void _showSnackBar(String message, Color color) {
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(message), backgroundColor: color, behavior: SnackBarBehavior.floating, margin: const EdgeInsets.all(20), shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12))));
  }

  Future<void> _notify(String title, String message) async {
    if (kIsWeb) return;
    
    if (!kIsWeb && (defaultTargetPlatform == TargetPlatform.android || defaultTargetPlatform == TargetPlatform.iOS)) {
      try {
        const android = AndroidNotificationDetails('nexconvert_channel', 'NexConvert Notifications', importance: Importance.max, priority: Priority.high);
        const ios = DarwinNotificationDetails();
        await (_notifications as dynamic).show(
          0,
          title,
          message,
          NotificationDetails(android: android, iOS: ios),
        );
      } catch (e) {
        debugPrint("Notification show suppressed: $e");
      }
      return;
    }
    
    // Windows PowerShell Notification
    if (!kIsWeb && defaultTargetPlatform == TargetPlatform.windows) {
      final script = '[void][System.Reflection.Assembly]::LoadWithPartialName("System.Windows.Forms"); '
                     '\$obj = New-Object System.Windows.Forms.NotifyIcon; '
                     '\$obj.Icon = [System.Drawing.Icon]::ExtractAssociatedIcon((Get-Process -Id \$PID).Path); '
                     '\$obj.BalloonTipIcon = "Info"; '
                     '\$obj.BalloonTipText = "$message"; '
                     '\$obj.BalloonTipTitle = "$title"; '
                     '\$obj.Visible = \$true; '
                     '\$obj.ShowBalloonTip(10000); '
                     'Start-Sleep -s 1';
      Process.run('powershell', ['-Command', script]);
    }
  }

  @override
  Widget build(BuildContext context) {
    final bool isSmall = MediaQuery.of(context).size.width < 600;
    
    return Scaffold(
      backgroundColor: Theme.of(context).colorScheme.surface,
      body: Stack(
        children: [
          // Background Aesthetic Gradients
          Positioned(top: -150, right: -150, child: Container(width: 400, height: 400, decoration: BoxDecoration(shape: BoxShape.circle, gradient: RadialGradient(colors: [Theme.of(context).colorScheme.primary.withValues(alpha: 0.15), Colors.transparent])))),
          Positioned(bottom: -150, left: -150, child: Container(width: 400, height: 400, decoration: BoxDecoration(shape: BoxShape.circle, gradient: RadialGradient(colors: [Colors.teal.withValues(alpha: 0.1), Colors.transparent])))),
          
          SafeArea(
            child: Padding(
              padding: EdgeInsets.all(isSmall ? 16.0 : 28.0),
              child: Column(
                children: [
                  // Mobile Header
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text("NexConvert Mobile", style: TextStyle(fontSize: isSmall ? 26 : 32, fontWeight: FontWeight.w800, letterSpacing: -1)),
                            Text("Professional Media Suite", style: TextStyle(color: Colors.white38, fontSize: isSmall ? 12 : 14, fontWeight: FontWeight.w500)),
                          ],
                        ),
                      ),
                      if (!isSmall)
                        Row(children: [
                          _buildIconButton(Icons.palette_rounded, Colors.purpleAccent, _showThemePicker),
                          const SizedBox(width: 12),
                          _buildIconButton(Icons.auto_awesome_rounded, Colors.pinkAccent, _showCreativeSuite),
                          const SizedBox(width: 12),
                          _buildIconButton(Icons.science_rounded, Colors.indigoAccent, _showMediaLab),
                          const SizedBox(width: 12),
                          _buildIconButton(Icons.tune_rounded, Colors.orangeAccent, _showQualitySettings),
                        ]),
                    ],
                  ).animate().fadeIn(duration: 600.ms).slideY(begin: -0.1),

                  if (isSmall) 
                    Padding(
                      padding: const EdgeInsets.only(top: 20),
                      child: SingleChildScrollView(
                        scrollDirection: Axis.horizontal,
                        child: Row(children: [
                          _buildIconButton(Icons.palette_rounded, Colors.purpleAccent, _showThemePicker),
                          const SizedBox(width: 12),
                          _buildIconButton(Icons.auto_awesome_rounded, Colors.pinkAccent, _showCreativeSuite),
                          const SizedBox(width: 12),
                          _buildIconButton(Icons.science_rounded, Colors.indigoAccent, _showMediaLab),
                          const SizedBox(width: 12),
                          _buildIconButton(Icons.tune_rounded, Colors.orangeAccent, _showQualitySettings),
                        ]),
                      ),
                    ),

                  SizedBox(height: isSmall ? 24 : 40),

                  // Enhanced URL Downloader
                  Container(
                    padding: const EdgeInsets.all(24),
                    decoration: BoxDecoration(color: Colors.white.withValues(alpha: 0.03), borderRadius: BorderRadius.circular(28), border: Border.all(color: Colors.white.withValues(alpha: 0.06))),
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Row(children: [
                        const Icon(Icons.link_rounded, color: Colors.blueAccent, size: 22),
                        const SizedBox(width: 12),
                        const Text("Cloud Download", style: TextStyle(fontWeight: FontWeight.bold, fontSize: 17, letterSpacing: -0.5)),
                        const Spacer(),
                        if (_ytdlpPath != null) Container(padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4), decoration: BoxDecoration(color: Colors.green.withValues(alpha: 0.1), borderRadius: BorderRadius.circular(8)), child: const Text("ENGINE ONLINE", style: TextStyle(color: Colors.greenAccent, fontSize: 9, fontWeight: FontWeight.bold))),
                      ]),
                      const SizedBox(height: 18),
                      Row(children: [
                        Expanded(child: TextField(controller: _urlController, decoration: InputDecoration(hintText: "Paste YouTube, Instagram, or FB link...", hintStyle: const TextStyle(color: Colors.white24, fontSize: 13), filled: true, fillColor: Colors.black26, border: OutlineInputBorder(borderRadius: BorderRadius.circular(16), borderSide: BorderSide.none), contentPadding: const EdgeInsets.all(18)))),
                        const SizedBox(width: 16),
                        GestureDetector(
                          onTap: _isConverting ? null : _downloadFromUrl,
                          child: Container(padding: const EdgeInsets.all(18), decoration: BoxDecoration(color: Theme.of(context).colorScheme.primary, borderRadius: BorderRadius.circular(16), boxShadow: [BoxShadow(color: Theme.of(context).colorScheme.primary.withValues(alpha: 0.4), blurRadius: 15, offset: const Offset(0, 5))]), child: const Icon(Icons.download_rounded, color: Colors.white)),
                        ),
                      ]),
                    ]),
                  ).animate().fadeIn(delay: 200.ms),

                  const SizedBox(height: 28),

                  // File Picker Zone
                  GestureDetector(
                    onTap: _isConverting ? null : () async {
                      FilePickerResult? r = await FilePicker.pickFiles(type: FileType.video, allowMultiple: true);
                      if (r != null) _handleFiles(r.paths.map((p) => File(p!)).toList());
                    },
                    child: Container(
                      height: 160, width: double.infinity,
                      decoration: BoxDecoration(
                        color: Colors.white.withValues(alpha: 0.02),
                        borderRadius: BorderRadius.circular(30),
                        border: Border.all(color: Colors.white.withValues(alpha: 0.08), width: 2, style: BorderStyle.solid),
                      ),
                      child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
                        Icon(Icons.add_to_photos_rounded, size: 44, color: Colors.white30),
                        const SizedBox(height: 16),
                        const Text("Tap to select video", style: TextStyle(color: Colors.white70, fontWeight: FontWeight.bold, fontSize: 16, letterSpacing: -0.5)),
                        const SizedBox(height: 6),
                        const Text("SUPPORTS: MP3, MP4, GIF, MKV & CLIPS", style: TextStyle(fontSize: 10, color: Colors.white24, fontWeight: FontWeight.bold)),
                      ]),
                    ),
                  ).animate().fadeIn(delay: 400.ms).scale(delay: 400.ms),

                  const SizedBox(height: 40),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      const Text("Recent History", style: TextStyle(fontSize: 20, fontWeight: FontWeight.w800, letterSpacing: -0.5)),
                      if (historyBox.isNotEmpty)
                        TextButton.icon(
                          onPressed: () => historyBox.clear(),
                          icon: const Icon(Icons.delete_sweep_rounded, size: 16, color: Colors.white38),
                          label: const Text("Clear All", style: TextStyle(color: Colors.white38, fontSize: 12)),
                        ),
                    ],
                  ),
                  const SizedBox(height: 16),

                  Expanded(
                    child: ValueListenableBuilder(
                      valueListenable: historyBox.listenable(),
                      builder: (context, Box<ConversionHistory> box, _) {
                        if (box.isEmpty) return Center(child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [const Icon(Icons.history_toggle_off_rounded, size: 48, color: Colors.white12), const SizedBox(height: 12), const Text("No recent actions", style: TextStyle(color: Colors.white24))]));
                        return ListView.separated(
                          itemCount: box.length, separatorBuilder: (context, index) => const SizedBox(height: 12),
                          itemBuilder: (context, index) {
                            final item = box.getAt(box.length - 1 - index);
                            return Container(
                              decoration: BoxDecoration(color: Colors.white.withValues(alpha: 0.03), borderRadius: BorderRadius.circular(20), border: Border.all(color: Colors.white.withValues(alpha: 0.05))),
                              child: ListTile(
                                leading: Container(padding: const EdgeInsets.all(10), decoration: BoxDecoration(color: (item!.format == 'mp3' ? Colors.blue : Colors.teal).withValues(alpha: 0.1), borderRadius: BorderRadius.circular(12)), child: Icon(item.format == 'mp3' ? Icons.audiotrack : Icons.videocam, color: item.format == 'mp3' ? Colors.blue : Colors.teal, size: 20)),
                                title: Text(item.fileName, style: const TextStyle(fontSize: 14, fontWeight: FontWeight.bold), maxLines: 1, overflow: TextOverflow.ellipsis),
                                subtitle: Text(DateFormat('MMM d, h:mm a').format(item.dateTime), style: const TextStyle(fontSize: 11, color: Colors.white30)),
                                trailing: Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    IconButton(icon: const Icon(Icons.play_circle_outline_rounded, size: 20, color: Colors.greenAccent), onPressed: () => OpenFile.open(item.filePath)),
                                    if (!kIsWeb && defaultTargetPlatform != TargetPlatform.android && defaultTargetPlatform != TargetPlatform.iOS)
                                      IconButton(icon: const Icon(Icons.folder_open_rounded, size: 18, color: Colors.white24), onPressed: () => Process.run('explorer', [p.dirname(item.filePath)])),
                                    IconButton(
                                      icon: const Icon(Icons.delete_outline_rounded, size: 18, color: Colors.redAccent),
                                      onPressed: () => box.deleteAt(box.length - 1 - index),
                                    ),
                                  ],
                                ),
                              ),
                            ).animate().fadeIn(delay: (index * 50).ms).slideX(begin: 0.1);
                          },
                        );
                      },
                    ),
                  ),
                ],
              ),
            ),
          ),

          // Enhanced Glassmorphic Loader
          if (_isConverting)
            Positioned.fill(
              child: BackdropFilter(
                filter: ImageFilter.blur(sigmaX: 10, sigmaY: 10),
                child: Container(
                  color: Colors.black45,
                  child: Center(
                    child: Container(
                      padding: const EdgeInsets.all(40),
                      margin: const EdgeInsets.symmetric(horizontal: 40),
                      decoration: BoxDecoration(color: const Color(0xFF1E293B).withValues(alpha: 0.9), borderRadius: BorderRadius.circular(32), border: Border.all(color: Theme.of(context).colorScheme.primary.withValues(alpha: 0.3))),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Stack(alignment: Alignment.center, children: [
                            SizedBox(width: 80, height: 80, child: CircularProgressIndicator(value: _progress > 0 ? _progress : null, strokeWidth: 8, strokeCap: StrokeCap.round, color: Theme.of(context).colorScheme.primary)),
                            if (_progress > 0) Text("${(_progress * 100).toInt()}%", style: const TextStyle(fontWeight: FontWeight.bold)),
                          ]),
                          const SizedBox(height: 32),
                          Text(_status, style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 20, letterSpacing: -0.5), textAlign: TextAlign.center),
                          if (_batchQueue.length > 1) 
                            Padding(
                              padding: const EdgeInsets.only(top: 8.0),
                              child: Text("Currently: ${p.basename(_batchQueue[_currentBatchIndex].path)}", style: const TextStyle(color: Colors.white38, fontSize: 12), textAlign: TextAlign.center, maxLines: 1, overflow: TextOverflow.ellipsis),
                            ),
                          if (_speed.isNotEmpty) 
                            Container(margin: const EdgeInsets.only(top: 12), padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6), decoration: BoxDecoration(color: Colors.greenAccent.withValues(alpha: 0.1), borderRadius: BorderRadius.circular(20)), child: Text("🔥 Speed: $_speed", style: const TextStyle(color: Colors.greenAccent, fontWeight: FontWeight.bold, fontSize: 12))),
                          const SizedBox(height: 24),
                          ClipRRect(borderRadius: BorderRadius.circular(10), child: LinearProgressIndicator(value: _progress > 0 ? _progress : null, minHeight: 8, color: Theme.of(context).colorScheme.primary, backgroundColor: Colors.white10)),
                          if (_batchQueue.length > 1)
                            Padding(
                              padding: const EdgeInsets.only(top: 24.0),
                              child: TextButton.icon(
                                onPressed: () => setState(() => _isConverting = false),
                                icon: const Icon(Icons.stop_circle_outlined, color: Colors.redAccent),
                                label: const Text("Stop Batch", style: TextStyle(color: Colors.redAccent)),
                              ),
                            ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ).animate().fadeIn(),
        ],
      ),
    );
  }

  Widget _buildIconButton(IconData icon, Color color, VoidCallback onTap) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(16),
      child: Container(padding: const EdgeInsets.all(12), decoration: BoxDecoration(color: color.withValues(alpha: 0.1), borderRadius: BorderRadius.circular(16), border: Border.all(color: color.withValues(alpha: 0.2))), child: Icon(icon, color: color, size: 20)),
    );
  }
}
