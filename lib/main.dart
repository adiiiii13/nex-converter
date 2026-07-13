import 'package:flutter/material.dart';
import 'package:flutter/foundation.dart';
import 'package:ffmpeg_kit_flutter_new/ffmpeg_kit.dart';
import 'package:ffmpeg_kit_flutter_new/ffmpeg_kit_config.dart';
import 'package:ffmpeg_kit_flutter_new/ffprobe_kit.dart';
import 'package:ffmpeg_kit_flutter_new/return_code.dart';
import 'package:ffmpeg_kit_flutter_new/statistics.dart';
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
import 'package:permission_handler/permission_handler.dart';
import 'package:device_info_plus/device_info_plus.dart';
import 'package:youtube_explode_dart/youtube_explode_dart.dart';
import 'package:http/http.dart' as http;
import 'package:share_plus/share_plus.dart';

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
      await _requestPermissions();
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
      await Hive.openBox('settings');
      
      setState(() { _isInitialized = true; });
    } catch (e) {
      debugPrint("Initialization error: $e");
      setState(() { _initError = e.toString(); _isInitialized = true; });
    }
  }

  void _updateTheme(Color newColor) {
    setState(() => _seedColor = newColor);
  }

  Future<void> _requestPermissions() async {
    if (kIsWeb) return;
    if (defaultTargetPlatform == TargetPlatform.android) {
      final androidInfo = await DeviceInfoPlugin().androidInfo;
      if (androidInfo.version.sdkInt >= 33) {
        await [
          Permission.photos,
          Permission.videos,
          Permission.audio,
          Permission.notification,
        ].request();
      } else {
        await [
          Permission.storage,
        ].request();
      }
    }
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
  final Box settingsBox = Hive.box('settings');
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

  String _normalizeUrl(String raw) {
    // Strip all whitespace (including non-breaking space) anywhere in the string
    var u = raw.replaceAll(RegExp(r'\s+'), '').trim();
    // Some pastes drop scheme; add https
    if (!u.startsWith('http://') && !u.startsWith('https://')) {
      if (u.startsWith('//')) u = 'https:' + u;
      else u = 'https://' + u;
    }
    return u;
  }

  String? _extractYoutubeId(String url) {
    final patterns = [
      RegExp(r'youtube\.com/shorts/([A-Za-z0-9_-]{11})'),
      RegExp(r'youtube\.com/watch\?[^#]*v=([A-Za-z0-9_-]{11})'),
      RegExp(r'youtube\.com/embed/([A-Za-z0-9_-]{11})'),
      RegExp(r'youtube\.com/live/([A-Za-z0-9_-]{11})'),
      RegExp(r'youtu\.be/([A-Za-z0-9_-]{11})'),
    ];
    for (final re in patterns) {
      final m = re.firstMatch(url);
      if (m != null) return m.group(1);
    }
    return null;
  }

  Future<void> _downloadFromUrl() async {
    _cancelDownload = false;
    final url = _normalizeUrl(_urlController.text);
    if (url.isEmpty) return;

    if (!kIsWeb && (defaultTargetPlatform == TargetPlatform.android || defaultTargetPlatform == TargetPlatform.iOS)) {
      await _downloadMobile(url);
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

  String _sanitizeFilename(String s) {
    return s.replaceAll(RegExp(r'[\\/:*?"<>|]'), '_').trim();
  }

  Future<void> _streamDownload(String url, File outFile, {required int totalBytes, required String label}) async {
    _cancelDownload = false;
    final req = http.Request('GET', Uri.parse(url));
    req.headers.addAll(_scrapeHeaders);
    final client = http.Client();
    final resp = await client.send(req);
    if (resp.statusCode != 200 && resp.statusCode != 206) {
      client.close();
      throw Exception('HTTP ${resp.statusCode}');
    }
    final sink = outFile.openWrite();
    int received = 0;
    final stopwatch = Stopwatch()..start();
    int lastBytes = 0;
    int lastMs = 0;
    await for (final chunk in resp.stream) {
      if (_cancelDownload) {
        await sink.close();
        client.close();
        throw Exception('Cancelled by user');
      }
      sink.add(chunk);
      received += chunk.length;
      final elapsed = stopwatch.elapsedMilliseconds;
      if (elapsed - lastMs > 500) {
        final dt = (elapsed - lastMs) / 1000.0;
        final db = received - lastBytes;
        final speedBps = dt > 0 ? db / dt : 0;
        lastBytes = received;
        lastMs = elapsed;
        if (mounted) {
          setState(() {
            _progress = totalBytes > 0 ? received / totalBytes : 0;
            _speed = "${(speedBps / (1024 * 1024)).toStringAsFixed(2)} MB/s";
            _status = totalBytes > 0
              ? "$label ${(_progress * 100).toStringAsFixed(1)}%"
              : "$label ${(received / (1024 * 1024)).toStringAsFixed(1)} MB";
          });
        }
      }
    }
    await sink.flush();
    await sink.close();
  }

  static const Map<String, String> _scrapeHeaders = {
    'User-Agent': 'Mozilla/5.0 (Linux; Android 12; Pixel 6) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/120.0.0.0 Mobile Safari/537.36',
    'Accept': 'text/html,application/xhtml+xml,application/xml;q=0.9,*/*;q=0.8',
    'Accept-Language': 'en-US,en;q=0.9',
  };

  String? _decodeJsonString(String raw) {
    try {
      return json.decode('"$raw"') as String;
    } catch (_) {
      return raw.replaceAll(r'\u0026', '&').replaceAll(r'\/', '/').replaceAll(r'\"', '"');
    }
  }

  Future<({String videoUrl, String title})?> _invidiousFallback(String videoId) async {
    const instances = [
      'https://inv.nadeko.net',
      'https://invidious.nerdvpn.de',
      'https://invidious.jing.rocks',
      'https://yewtu.be',
      'https://invidious.privacydev.net',
    ];
    for (final base in instances) {
      try {
        final r = await http.get(Uri.parse('$base/api/v1/videos/$videoId'),
            headers: _scrapeHeaders).timeout(const Duration(seconds: 12));
        if (r.statusCode != 200) continue;
        final data = json.decode(r.body) as Map<String, dynamic>;
        final title = (data['title'] as String?) ?? 'youtube_$videoId';
        final formats = (data['formatStreams'] as List?) ?? [];
        if (formats.isNotEmpty) {
          final mp4 = formats.firstWhere(
              (f) => (f['container'] as String?) == 'mp4',
              orElse: () => formats.first) as Map<String, dynamic>;
          final u = mp4['url'] as String?;
          if (u != null && u.startsWith('http')) return (videoUrl: u, title: title);
        }
        final adaptive = (data['adaptiveFormats'] as List?) ?? [];
        for (final f in adaptive) {
          final mt = (f['type'] as String?) ?? '';
          if (mt.startsWith('video/mp4')) {
            final u = f['url'] as String?;
            if (u != null && u.startsWith('http')) return (videoUrl: u, title: title);
          }
        }
      } catch (_) { continue; }
    }
    return null;
  }

  Future<String?> _bootstrapIgCookies() async {
    final userCookie = (settingsBox.get('ig_cookie') as String?)?.trim();
    if (userCookie != null && userCookie.isNotEmpty) return userCookie;
    try {
      final r = await http.get(Uri.parse('https://www.instagram.com/'),
          headers: _scrapeHeaders).timeout(const Duration(seconds: 10));
      final setCookies = r.headers['set-cookie'];
      if (setCookies != null) {
        final parts = setCookies.split(RegExp(r',(?=\s*\w+=)'));
        final pairs = <String>[];
        for (final c in parts) {
          final kv = c.split(';').first.trim();
          if (kv.contains('=')) pairs.add(kv);
        }
        if (pairs.isNotEmpty) return pairs.join('; ');
      }
    } catch (_) {}
    return null;
  }

  Future<({String videoUrl, String title})?> _ddInstagramFallback(String url) async {
    try {
      final dd = url.replaceFirst(RegExp(r'(www\.)?instagram\.com'), 'ddinstagram.com');
      final r = await http.get(Uri.parse(dd), headers: _scrapeHeaders)
          .timeout(const Duration(seconds: 15));
      if (r.statusCode == 200) {
        final og = RegExp(r'<meta[^>]+property="og:video"[^>]+content="([^"]+)"').firstMatch(r.body)
                ?? RegExp(r'<meta[^>]+property="og:video:url"[^>]+content="([^"]+)"').firstMatch(r.body);
        if (og != null) {
          var u = og.group(1)!.replaceAll('&amp;', '&');
          if (u.startsWith('/')) u = 'https://ddinstagram.com$u';
          return (videoUrl: u, title: 'instagram_${DateTime.now().millisecondsSinceEpoch}');
        }
        final m = RegExp(r'(https?://[^\s"\)<>]+\.mp4[^\s"\)<>]*)').firstMatch(r.body);
        if (m != null) return (videoUrl: m.group(1)!.replaceAll('&amp;', '&'), title: 'instagram_dd');
      }
    } catch (_) {}
    try {
      final dd2 = url.replaceFirst(RegExp(r'(www\.)?instagram\.com'), 'd.ddinstagram.com');
      final r = await http.get(Uri.parse(dd2), headers: _scrapeHeaders)
          .timeout(const Duration(seconds: 15));
      final m = RegExp(r'(https?://[^\s"\)<>]+\.mp4[^\s"\)<>]*)').firstMatch(r.body);
      if (m != null) return (videoUrl: m.group(1)!.replaceAll('&amp;', '&'), title: 'instagram_dd');
    } catch (_) {}
    return null;
  }

  Future<({String videoUrl, String title})?> _instagramProxyFallback(String shortcode) async {
    final endpoints = [
      'https://r.jina.ai/https://www.instagram.com/p/$shortcode/embed/captioned/',
      'https://r.jina.ai/https://www.instagram.com/reel/$shortcode/embed/captioned/',
      'https://r.jina.ai/https://www.instagram.com/p/$shortcode/',
    ];
    for (final u in endpoints) {
      try {
        final r = await http.get(Uri.parse(u), headers: _scrapeHeaders)
            .timeout(const Duration(seconds: 15));
        if (r.statusCode != 200) continue;
        final body = r.body;
        final m = RegExp(r'(https?://[^\s"\)]+\.mp4[^\s"\)]*)').firstMatch(body);
        if (m != null) {
          return (videoUrl: m.group(1)!.replaceAll('&amp;', '&'),
                  title: 'instagram_$shortcode');
        }
      } catch (_) { continue; }
    }
    return null;
  }

  String? _extractInstagramShortcode(String url) {
    final m = RegExp(r'instagram\.com/(?:reel|reels|p|tv)/([A-Za-z0-9_-]+)').firstMatch(url);
    return m?.group(1);
  }

  Future<({String videoUrl, String title})?> _scrapeInstagram(String url) async {
    final shortcode = _extractInstagramShortcode(url);
    final cookie = await _bootstrapIgCookies();

    // Path 1: GraphQL API via shortcode (modern, works without login for public posts)
    if (shortcode != null) {
      try {
        final gqlUrl = 'https://www.instagram.com/api/v1/media/shortcode/$shortcode/info/';
        final headers = {
          ..._scrapeHeaders,
          'X-IG-App-ID': '936619743392459',
          'X-Requested-With': 'XMLHttpRequest',
          'Referer': 'https://www.instagram.com/',
          if (cookie != null) 'Cookie': cookie,
        };
        final resp = await http.get(Uri.parse(gqlUrl), headers: headers);
        if (resp.statusCode == 200) {
          final data = json.decode(resp.body);
          final items = data['items'] as List?;
          if (items != null && items.isNotEmpty) {
            final item = items.first as Map<String, dynamic>;
            final vv = item['video_versions'] as List?;
            if (vv != null && vv.isNotEmpty) {
              final vUrl = (vv.first as Map)['url'] as String;
              final caption = (item['caption'] as Map?)?['text'] as String? ?? 'instagram';
              return (videoUrl: vUrl, title: caption.split('\n').first);
            }
          }
        }
      } catch (_) {}

      // Path 2: GraphQL via legacy query_hash endpoint
      try {
        final altUrl = 'https://i.instagram.com/api/v1/media/shortcode/$shortcode/info/';
        final headers = {
          ..._scrapeHeaders,
          'X-IG-App-ID': '936619743392459',
          'User-Agent': 'Instagram 219.0.0.12.117 Android',
        };
        final resp = await http.get(Uri.parse(altUrl), headers: headers);
        if (resp.statusCode == 200) {
          final data = json.decode(resp.body);
          final items = data['items'] as List?;
          if (items != null && items.isNotEmpty) {
            final item = items.first as Map<String, dynamic>;
            final vv = item['video_versions'] as List?;
            if (vv != null && vv.isNotEmpty) {
              return (videoUrl: (vv.first as Map)['url'] as String, title: 'instagram_$shortcode');
            }
          }
        }
      } catch (_) {}
    }

    // Path 3: HTML scrape fallback (older posts)
    final cleanUrl = url.split('?').first.replaceAll(RegExp(r'/$'), '');

    // Path 2b: embed page JSON (often anonymous-accessible)
    if (shortcode != null) {
      try {
        final embedUrl = 'https://www.instagram.com/p/$shortcode/embed/captioned/';
        final resp = await http.get(Uri.parse(embedUrl), headers: {
          ..._scrapeHeaders,
          'User-Agent': 'Mozilla/5.0 (iPhone; CPU iPhone OS 16_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/16.0 Mobile/15E148 Safari/604.1',
        });
        if (resp.statusCode == 200) {
          final body = resp.body;
          final m = RegExp(r'"video_url":"([^"]+)"').firstMatch(body)
                ?? RegExp(r'"contentUrl":"([^"]+\.mp4[^"]*)"').firstMatch(body);
          if (m != null) {
            final decoded = _decodeJsonString(m.group(1)!) ?? m.group(1)!;
            return (videoUrl: decoded, title: 'instagram_$shortcode');
          }
        }
      } catch (_) {}
    }

    final candidates = [
      cleanUrl + '/embed/captioned/',
      cleanUrl + '/embed/',
      cleanUrl + '/',
    ];

    for (final target in candidates) {
      try {
        final resp = await http.get(Uri.parse(target), headers: _scrapeHeaders);
        if (resp.statusCode != 200) continue;
        final body = resp.body;

        final vvRe = RegExp(r'"video_versions":\s*\[\s*\{[^}]*?"url":"([^"]+)"');
        final vv = vvRe.firstMatch(body);
        if (vv != null) {
          final raw = vv.group(1)!;
          final decoded = _decodeJsonString(raw) ?? raw;
          return (videoUrl: decoded, title: 'instagram_${shortcode ?? DateTime.now().millisecondsSinceEpoch}');
        }

        final jm = RegExp(r'"video_url":"([^"]+)"').firstMatch(body);
        if (jm != null) {
          final raw = jm.group(1)!;
          final decoded = _decodeJsonString(raw) ?? raw;
          return (videoUrl: decoded, title: 'instagram_${shortcode ?? DateTime.now().millisecondsSinceEpoch}');
        }

        final og = RegExp(r'<meta[^>]+property="og:video"[^>]+content="([^"]+)"').firstMatch(body);
        if (og != null) {
          final vUrl = og.group(1)!.replaceAll('&amp;', '&');
          return (videoUrl: vUrl, title: 'instagram_${shortcode ?? DateTime.now().millisecondsSinceEpoch}');
        }

        final ld = RegExp(r'"contentUrl":"([^"]+\.mp4[^"]*)"').firstMatch(body);
        if (ld != null) {
          final decoded = _decodeJsonString(ld.group(1)!) ?? ld.group(1)!;
          return (videoUrl: decoded, title: 'instagram_${shortcode ?? DateTime.now().millisecondsSinceEpoch}');
        }
      } catch (_) { continue; }
    }

    // Fallback A: ddinstagram public mirror
    final dd = await _ddInstagramFallback(url);
    if (dd != null) return dd;

    // Fallback B: jina.ai readable proxy
    if (shortcode != null) {
      final r = await _instagramProxyFallback(shortcode);
      if (r != null) return r;
    }

    return null;
  }

  Future<({String videoUrl, String title})?> _scrapeFacebook(String url) async {
    // Expand fb.watch short links by following redirect
    String target = url;
    if (RegExp(r'fb\.watch').hasMatch(url)) {
      try {
        final r = await http.get(Uri.parse(url), headers: _scrapeHeaders);
        // grab Location-equivalent via og:url
        final og = RegExp(r'<meta[^>]+property="og:url"[^>]+content="([^"]+)"').firstMatch(r.body);
        if (og != null) target = og.group(1)!.replaceAll('&amp;', '&');
      } catch (_) {}
    }

    // mbasic + m. mobile views expose simpler markup
    final candidates = <String>[
      target.replaceFirst(RegExp(r'(www\.)?facebook\.com'), 'mbasic.facebook.com'),
      target.replaceFirst(RegExp(r'(www\.)?facebook\.com'), 'm.facebook.com'),
      target,
    ].toSet().toList();

    for (final t in candidates) {
      try {
        final resp = await http.get(Uri.parse(t), headers: _scrapeHeaders);
        if (resp.statusCode != 200) continue;
        final body = resp.body;

        // Mobile (mbasic) often has <a href="..mp4..">
        final mp4Match = RegExp(r'href="(https?://[^"]+\.mp4[^"]*)"').firstMatch(body);
        if (mp4Match != null) {
          final u = mp4Match.group(1)!.replaceAll('&amp;', '&');
          return (videoUrl: u, title: 'facebook_${DateTime.now().millisecondsSinceEpoch}');
        }

        for (final key in ['hd_src_no_ratelimit', 'browser_native_hd_url', 'hd_src', 'sd_src_no_ratelimit', 'browser_native_sd_url', 'sd_src', 'playable_url_quality_hd', 'playable_url']) {
          final m = RegExp('"$key":"([^"]+)"').firstMatch(body);
          if (m != null) {
            final raw = m.group(1)!;
            final decoded = _decodeJsonString(raw) ?? raw;
            if (decoded.startsWith('http')) {
              return (videoUrl: decoded, title: 'facebook_${DateTime.now().millisecondsSinceEpoch}');
            }
          }
        }

        final og = RegExp(r'<meta[^>]+property="og:video:url"[^>]+content="([^"]+)"').firstMatch(body)
                ?? RegExp(r'<meta[^>]+property="og:video"[^>]+content="([^"]+)"').firstMatch(body);
        if (og != null) {
          return (videoUrl: og.group(1)!.replaceAll('&amp;', '&'), title: 'facebook_${DateTime.now().millisecondsSinceEpoch}');
        }
      } catch (_) { continue; }
    }

    return null;
  }

  Future<void> _downloadGeneric(String url, String label) async {
    setState(() { _isConverting = true; _status = "Fetching $label..."; _progress = 0.0; _speed = ""; });
    File? tmp;
    try {
      ({String videoUrl, String title})? meta;
      if (label == 'Instagram') {
        meta = await _scrapeInstagram(url);
      } else {
        meta = await _scrapeFacebook(url);
      }
      if (meta == null) {
        if (label == 'Instagram') {
          throw Exception("Instagram post is private/login-walled or removed. Try a different public Reel/post, or download via Story Saver and use Local Convert.");
        }
        throw Exception("Could not extract video URL. Post may be private or page format changed.");
      }

      final outDir = await _getOutputDir('mp4');
      final safeTitle = _sanitizeFilename(meta.title.length > 80 ? meta.title.substring(0, 80) : meta.title);
      final outPath = p.join(outDir.path, "${safeTitle}_${DateTime.now().millisecondsSinceEpoch}.mp4");

      // Probe size via HEAD
      int total = 0;
      try {
        final head = await http.head(Uri.parse(meta.videoUrl), headers: _scrapeHeaders);
        total = int.tryParse(head.headers['content-length'] ?? '0') ?? 0;
      } catch (_) {}

      tmp = File(outPath);
      await _streamDownload(meta.videoUrl, tmp, totalBytes: total, label: "Downloading");

      int sz = 0;
      try { sz = await tmp.length(); } catch (_) {}
      historyBox.add(ConversionHistory(fileName: p.basename(outPath), filePath: outPath, format: 'mp4', dateTime: DateTime.now(), fileSize: sz, sourceType: 'cloud'));
      _showSnackBar("Saved to ${outDir.path}", Colors.green);
      _notify("$label Download", p.basename(outPath));
      _urlController.clear();
    } catch (e, st) {
      _showErrorDialog("$label Download Failed", e.toString(), st.toString());
      try { if (tmp != null && await tmp.exists()) await tmp.delete(); } catch (_) {}
    } finally {
      if (mounted) setState(() { _isConverting = false; _status = "Ready"; _speed = ""; });
    }
  }

  Future<void> _downloadMobile(String url) async {
    final isYoutube = RegExp(r'(youtube\.com|youtu\.be|youtube-nocookie\.com)').hasMatch(url);
    final isInstagram = RegExp(r'(instagram\.com|instagr\.am)').hasMatch(url);
    final isFacebook = RegExp(r'(facebook\.com|fb\.watch|fb\.com)').hasMatch(url);

    if (isInstagram) { await _downloadGeneric(url, 'Instagram'); return; }
    if (isFacebook) { await _downloadGeneric(url, 'Facebook'); return; }
    if (!isYoutube) {
      _showSnackBar("Unsupported URL. Use YouTube, Instagram, or Facebook links.", Colors.orange);
      return;
    }

    setState(() { _isConverting = true; _status = "Fetching metadata..."; _progress = 0.0; _speed = ""; });

    final yt = YoutubeExplode();
    File? videoTmp;
    File? audioTmp;
    try {
      final ytId = _extractYoutubeId(url);
      if (ytId == null) throw Exception("Could not parse YouTube video ID from URL.");
      final video = await yt.videos.get(ytId);

      final clientGroups = <List<YoutubeApiClient>>[
        [YoutubeApiClient.ios, YoutubeApiClient.androidVr],
        [YoutubeApiClient.tv],
        [YoutubeApiClient.safari, YoutubeApiClient.mweb],
        [YoutubeApiClient.android, YoutubeApiClient.androidMusic],
        [YoutubeApiClient.mediaConnect],
      ];
      StreamManifest? manifest;
      Object? lastErr;
      for (final group in clientGroups) {
        try {
          final m = await yt.videos.streamsClient.getManifest(video.id, ytClients: group);
          if (m.muxed.isNotEmpty || m.videoOnly.isNotEmpty) { manifest = m; break; }
        } catch (e) { lastErr = e; }
      }
      if (manifest == null) {
        // Fallback: Invidious public API
        final fb = await _invidiousFallback(ytId);
        if (fb != null) {
          final outDir2 = await _getOutputDir('mp4');
          final safeTitle2 = _sanitizeFilename(fb.title.length > 80 ? fb.title.substring(0, 80) : fb.title);
          final outPath2 = p.join(outDir2.path, "$safeTitle2.mp4");
          int total2 = 0;
          try {
            final h = await http.head(Uri.parse(fb.videoUrl), headers: _scrapeHeaders);
            total2 = int.tryParse(h.headers['content-length'] ?? '0') ?? 0;
          } catch (_) {}
          final out2 = File(outPath2);
          await _streamDownload(fb.videoUrl, out2, totalBytes: total2, label: "Downloading");
          int sz2 = 0;
          try { sz2 = await out2.length(); } catch (_) {}
          historyBox.add(ConversionHistory(fileName: p.basename(outPath2), filePath: outPath2, format: 'mp4', dateTime: DateTime.now(), fileSize: sz2, sourceType: 'cloud'));
          _showSnackBar("Download saved to ${outDir2.path}", Colors.green);
          _notify("Download Finished", p.basename(outPath2));
          _urlController.clear();
          return;
        }
        throw Exception("Video unavailable across all clients + mirrors. ${lastErr ?? 'May be age/region restricted, private, or removed.'}");
      }

      final outDir = await _getOutputDir('mp4');
      final safeTitle = _sanitizeFilename(video.title);
      final outPath = p.join(outDir.path, "$safeTitle.mp4");

      final tmpDir = await getTemporaryDirectory();
      final muxed = manifest.muxed.isNotEmpty ? manifest.muxed.withHighestBitrate() : null;

      if (muxed != null && muxed.size.totalBytes < 200 * 1024 * 1024) {
        // Single muxed stream — direct download
        videoTmp = File(p.join(tmpDir.path, "yt_${DateTime.now().millisecondsSinceEpoch}.mp4"));
        await _streamDownload(muxed.url.toString(), videoTmp, totalBytes: muxed.size.totalBytes, label: "Downloading");
        try {
          await videoTmp.rename(outPath);
        } on FileSystemException {
          await videoTmp.copy(outPath);
          await videoTmp.delete();
        }
        videoTmp = null;
      } else {
        // Adaptive — fetch video-only + audio-only then mux via FFmpeg
        final videoStream = manifest.videoOnly.where((s) => s.container.name == 'mp4').sortByBitrate().lastOrNull
            ?? manifest.videoOnly.sortByBitrate().last;
        final audioStream = manifest.audioOnly.where((s) => s.container.name == 'mp4').sortByBitrate().lastOrNull
            ?? manifest.audioOnly.sortByBitrate().last;

        videoTmp = File(p.join(tmpDir.path, "ytv_${DateTime.now().millisecondsSinceEpoch}.mp4"));
        audioTmp = File(p.join(tmpDir.path, "yta_${DateTime.now().millisecondsSinceEpoch}.m4a"));

        await _streamDownload(videoStream.url.toString(), videoTmp, totalBytes: videoStream.size.totalBytes, label: "Video");
        await _streamDownload(audioStream.url.toString(), audioTmp, totalBytes: audioStream.size.totalBytes, label: "Audio");

        setState(() { _status = "Muxing..."; _progress = 0; _speed = ""; });

        final args = ['-i', videoTmp.path, '-i', audioTmp.path, '-c', 'copy', '-y', outPath];
        final session = await FFmpegKit.executeWithArguments(args);
        final rc = await session.getReturnCode();
        if (!ReturnCode.isSuccess(rc)) {
          final logs = await session.getOutput();
          throw Exception("Mux failed: $logs");
        }
      }

      int sz = 0;
      try { sz = await File(outPath).length(); } catch (_) {}
      historyBox.add(ConversionHistory(fileName: p.basename(outPath), filePath: outPath, format: 'mp4', dateTime: DateTime.now(), fileSize: sz, sourceType: 'cloud'));
      _showSnackBar("Download saved to ${outDir.path}", Colors.green);
      _notify("Download Finished", p.basename(outPath));
      _urlController.clear();
    } catch (e, st) {
      _showErrorDialog("Download Failed", e.toString(), st.toString());
    } finally {
      try { if (videoTmp != null && await videoTmp.exists()) await videoTmp.delete(); } catch (_) {}
      try { if (audioTmp != null && await audioTmp.exists()) await audioTmp.delete(); } catch (_) {}
      yt.close();
      if (mounted) setState(() { _isConverting = false; _status = "Ready"; _speed = ""; });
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

  bool _batchCancelled = false;
  bool _cancelDownload = false;

  Future<void> _startBatchConversion(String outputFormat) async {
    _batchCancelled = false;
    setState(() {
      _isConverting = true;
      _currentBatchIndex = 0;
    });

    int processed = 0;
    for (int i = 0; i < _batchQueue.length; i++) {
      if (_batchCancelled) break;
      setState(() {
        _currentBatchIndex = i;
        _status = _batchQueue.length > 1
          ? "Processing ${i + 1} of ${_batchQueue.length}..."
          : "Processing Media...";
      });
      await _convertVideo(_batchQueue[i], outputFormat);
      processed++;
    }

    final wasCancelled = _batchCancelled;
    setState(() {
      _isConverting = false;
      _status = "Ready";
      _batchQueue = [];
      _useTrimming = false;
    });

    if (!wasCancelled && processed > 0) {
      _notify("Batch Complete", "Processed $processed file(s).");
    }
  }

  Future<Directory> _getOutputDir(String format) async {
    if (!kIsWeb && defaultTargetPlatform == TargetPlatform.android) {
      final isAudio = ['mp3', 'wav', 'flac', 'aac', 'm4a', 'ogg'].contains(format);
      final base = await getExternalStorageDirectory();
      if (base != null) {
        final dir = Directory(p.join(base.path, isAudio ? 'NexConvert Audio' : 'NexConvert Video'));
        if (!await dir.exists()) await dir.create(recursive: true);
        return dir;
      }
    }
    return await getApplicationDocumentsDirectory();
  }

  Future<double?> _probeDuration(String inputPath) async {
    if (kIsWeb) return null;
    if (defaultTargetPlatform == TargetPlatform.android || defaultTargetPlatform == TargetPlatform.iOS) {
      try {
        final session = await FFprobeKit.getMediaInformation(inputPath);
        final info = session.getMediaInformation();
        final d = info?.getDuration();
        if (d != null) return double.tryParse(d);
      } catch (_) {}
      return null;
    }
    try {
      final r = await Process.run('ffprobe', ['-v', 'error', '-show_entries', 'format=duration', '-of', 'default=noprint_wrappers=1:nokey=1', inputPath]);
      if (r.exitCode == 0) return double.tryParse(r.stdout.toString().trim());
    } catch (_) {}
    return null;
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

    // Trim sanity check
    if (_useTrimming && _endTime <= _startTime) {
      _showSnackBar("Invalid trim range: end must be greater than start.", Colors.red);
      return;
    }

    final outDir = await _getOutputDir(outputFormat);
    final outputPath = p.join(outDir.path, "${p.basenameWithoutExtension(inputFile.path)}_${DateTime.now().millisecondsSinceEpoch}.$outputFormat");

    _showSnackBar("Conversion started...", Colors.blue);
    setState(() { _isConverting = true; _status = "Processing..."; _progress = 0.0; });

    final totalDuration = _useTrimming
        ? (_endTime - _startTime)
        : (await _probeDuration(inputFile.path) ?? 0);

    // Build Video Filter String
    List<String> filters = [];

    if (outputFormat != 'mp3' && outputFormat != 'gif' && !['wav', 'flac', 'aac', 'm4a', 'ogg'].contains(outputFormat)) {
      filters.add('scale=-2:$_videoResolution');
    } else if (outputFormat == 'gif') {
      filters.add('fps=15,scale=480:-1:flags=lanczos,setpts=${(1.0 / _gifSpeed).toStringAsFixed(3)}*PTS,split[s0][s1];[s0]palettegen[p];[s1][p]paletteuse');
    }

    if (_rotation == "90° CW") filters.add('transpose=1');
    if (_rotation == "180°") filters.add('transpose=2,transpose=2');
    if (_rotation == "90° CCW") filters.add('transpose=2');
    if (_flipHorizontal) filters.add('hflip');
    if (_flipVertical) filters.add('vflip');

    if (_watermarkController.text.isNotEmpty && outputFormat != 'gif') {
      String cleanText = _watermarkController.text
          .replaceAll("\\", "\\\\")
          .replaceAll("'", "\\'")
          .replaceAll(":", "\\:")
          .replaceAll("%", "\\%");
      String fontArg = '';
      if (defaultTargetPlatform == TargetPlatform.android) {
        fontArg = "fontfile=/system/fonts/Roboto-Regular.ttf:";
      } else if (defaultTargetPlatform == TargetPlatform.windows) {
        fontArg = "fontfile='C\\:/Windows/Fonts/arial.ttf':";
      }
      filters.add("drawtext=${fontArg}text='$cleanText':x=w-tw-20:y=h-th-20:fontsize=32:fontcolor=white@0.7:box=1:boxcolor=black@0.4:boxborderw=5");
    }

    if (_subtitlePath != null && outputFormat != 'mp3' && outputFormat != 'gif') {
      String subPath = _subtitlePath!.replaceAll(r'\', '/').replaceAll(':', r'\:').replaceAll("'", r"\'");
      filters.add("subtitles='$subPath'");
    }

    if (_cropWController.text.isNotEmpty && _cropHController.text.isNotEmpty) {
      String w = _cropWController.text;
      String h = _cropHController.text;
      String x = _cropXController.text.isEmpty ? "0" : _cropXController.text;
      String y = _cropYController.text.isEmpty ? "0" : _cropYController.text;
      filters.add("crop=$w:$h:$x:$y");
    }

    List<String> args = ['-i', inputFile.path];
    // Accurate trim after -i for re-encode
    if (_useTrimming) {
      args.addAll(['-ss', _startTime.toString(), '-to', _endTime.toString()]);
    }

    final isAudioOnly = ['mp3', 'wav', 'flac', 'aac', 'm4a', 'ogg'].contains(outputFormat);

    if (outputFormat == 'mp3') {
      args.addAll(['-vn', '-c:a', 'libmp3lame', '-ab', _audioBitrate]);
      if (_batchQueue.length == 1) {
        if (_titleController.text.isNotEmpty) args.addAll(['-metadata', 'title=${_titleController.text}']);
        if (_artistController.text.isNotEmpty) args.addAll(['-metadata', 'artist=${_artistController.text}']);
        if (_albumController.text.isNotEmpty) args.addAll(['-metadata', 'album=${_albumController.text}']);
      }
    } else if (isAudioOnly) {
      args.add('-vn');
      if (outputFormat == 'flac') args.addAll(['-c:a', 'flac']);
      else if (outputFormat == 'wav') args.addAll(['-c:a', 'pcm_s16le']);
      else if (outputFormat == 'aac' || outputFormat == 'm4a') args.addAll(['-c:a', 'aac', '-b:a', _audioBitrate]);
      else if (outputFormat == 'ogg') args.addAll(['-c:a', 'libvorbis', '-q:a', '5']);
    } else {
      if (filters.isNotEmpty) {
        final joined = filters.join(',');
        // GIF uses chained complex filter (split/palettegen) — must use -filter_complex
        if (outputFormat == 'gif') {
          args.addAll(['-filter_complex', joined]);
        } else {
          args.addAll(['-vf', joined]);
        }
      }

      if (outputFormat == 'mp4' || outputFormat == 'mkv' || outputFormat == 'mov' || outputFormat == 'avi') {
        String crf = "23";
        if (_compressionTarget == "High Quality") crf = "18";
        if (_compressionTarget == "Small Size") crf = "28";
        if (_compressionTarget == "Extreme") crf = "32";
        // medium preset balances mobile CPU vs speed; slow is too slow on phones
        final preset = (defaultTargetPlatform == TargetPlatform.android || defaultTargetPlatform == TargetPlatform.iOS) ? 'medium' : 'slow';
        args.addAll(['-c:v', 'libx264', '-crf', crf, '-preset', preset, '-pix_fmt', 'yuv420p', '-c:a', 'aac', '-b:a', _audioBitrate]);
      } else if (outputFormat == 'webm') {
        args.addAll(['-c:v', 'libvpx-vp9', '-crf', '30', '-b:v', '0', '-c:a', 'libopus']);
      } else if (outputFormat == 'gif') {
        args.add('-an');
      }
    }

    args.addAll(['-y', outputPath]);

    try {
      bool success = false;
      if (defaultTargetPlatform == TargetPlatform.android || defaultTargetPlatform == TargetPlatform.iOS) {
        // Enable progress callback
        FFmpegKitConfig.enableStatisticsCallback((Statistics stats) {
          final timeMs = stats.getTime();
          if (totalDuration > 0 && timeMs > 0) {
            final prog = (timeMs / 1000.0) / totalDuration;
            if (mounted) {
              setState(() {
                _progress = prog.clamp(0.0, 1.0);
                _speed = "${stats.getSpeed().toStringAsFixed(2)}x";
              });
            }
          }
        });

        final session = await FFmpegKit.executeWithArguments(args);
        final returnCode = await session.getReturnCode();
        success = ReturnCode.isSuccess(returnCode);

        FFmpegKitConfig.enableStatisticsCallback(null);

        if (!success) {
          final logs = await session.getOutput();
          final failStackTrace = await session.getFailStackTrace();
          debugPrint("FFmpeg Error: $logs");
          _showErrorDialog("Conversion Failed", logs ?? "Unknown error", failStackTrace);
        }
      } else {
        final result = await Process.run(_ffmpegPath!, args);
        success = result.exitCode == 0;
        if (!success) {
          _showErrorDialog("Desktop Error", result.stderr.toString(), "");
        }
      }

      if (success) {
        int sz = 0;
        try { sz = await File(outputPath).length(); } catch (_) {}
        historyBox.add(ConversionHistory(fileName: p.basename(outputPath), filePath: outputPath, format: outputFormat, dateTime: DateTime.now(), fileSize: sz, sourceType: 'convert'));
        _showSnackBar("Success! Saved to ${outDir.path}", Colors.green);
        if (defaultTargetPlatform != TargetPlatform.android && defaultTargetPlatform != TargetPlatform.iOS) {
          _notify("Conversion Complete", "Your file is ready: ${p.basename(outputPath)}");
        }
      }
    } catch (e, st) {
      _showErrorDialog("Exception", e.toString(), st.toString());
    } finally {
      if (mounted) setState(() { _status = "Ready"; _speed = ""; });
    }
  }

  Future<void> _convertAudioToVideo() async {
    if (_audioLabPath == null || _imageLabPath == null || _ffmpegPath == null) return;

    final outDir = await _getOutputDir('mp4');
    final outputPath = p.join(outDir.path, "AudioVideo_${DateTime.now().millisecondsSinceEpoch}.mp4");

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
        int sz = 0;
        try { sz = await File(outputPath).length(); } catch (_) {}
        historyBox.add(ConversionHistory(fileName: p.basename(outputPath), filePath: outputPath, format: 'mp4', dateTime: DateTime.now(), fileSize: sz, sourceType: 'medialab'));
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

  int _currentTab = 0;
  final TextEditingController _searchCtrl = TextEditingController();
  String _librarySort = 'newest';
  String _libraryFilter = 'all';

  String _humanSize(int b) {
    if (b <= 0) return '—';
    const u = ['B', 'KB', 'MB', 'GB'];
    double v = b.toDouble();
    int i = 0;
    while (v >= 1024 && i < u.length - 1) { v /= 1024; i++; }
    return "${v.toStringAsFixed(v < 10 ? 1 : 0)} ${u[i]}";
  }

  Color _formatColor(String f) {
    const audio = {'mp3': Colors.blue, 'wav': Colors.deepPurple, 'flac': Colors.lightBlue, 'aac': Colors.redAccent, 'm4a': Colors.pinkAccent, 'ogg': Colors.green};
    if (audio.containsKey(f)) return audio[f]!;
    return Colors.teal;
  }

  IconData _formatIcon(String f) {
    const audio = {'mp3', 'wav', 'flac', 'aac', 'm4a', 'ogg'};
    if (audio.contains(f)) return Icons.audiotrack_rounded;
    if (f == 'gif') return Icons.gif_box_rounded;
    return Icons.movie_rounded;
  }

  @override
  Widget build(BuildContext context) {
    final bool isSmall = MediaQuery.of(context).size.width < 600;

    final pages = [
      _buildHomeTab(isSmall),
      _buildLibraryTab(isSmall),
      _buildSettingsTab(isSmall),
    ];

    return Scaffold(
      backgroundColor: Theme.of(context).colorScheme.surface,
      body: Stack(
        children: [
          Positioned(top: -150, right: -150, child: Container(width: 400, height: 400, decoration: BoxDecoration(shape: BoxShape.circle, gradient: RadialGradient(colors: [Theme.of(context).colorScheme.primary.withValues(alpha: 0.15), Colors.transparent])))),
          Positioned(bottom: -150, left: -150, child: Container(width: 400, height: 400, decoration: BoxDecoration(shape: BoxShape.circle, gradient: RadialGradient(colors: [Colors.teal.withValues(alpha: 0.1), Colors.transparent])))),
          SafeArea(child: IndexedStack(index: _currentTab, children: pages)),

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
                          Padding(
                            padding: const EdgeInsets.only(top: 24.0),
                            child: TextButton.icon(
                              onPressed: () {
                                _batchCancelled = true;
                                FFmpegKit.cancel();
                                _cancelDownload = true;
                              },
                              icon: const Icon(Icons.stop_circle_outlined, color: Colors.redAccent),
                              label: Text(_batchQueue.length > 1 ? "Stop Batch" : "Cancel", style: const TextStyle(color: Colors.redAccent)),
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
      bottomNavigationBar: NavigationBar(
        selectedIndex: _currentTab,
        onDestinationSelected: (i) => setState(() => _currentTab = i),
        backgroundColor: const Color(0xFF0F172A),
        indicatorColor: Theme.of(context).colorScheme.primary.withValues(alpha: 0.2),
        destinations: const [
          NavigationDestination(icon: Icon(Icons.home_outlined), selectedIcon: Icon(Icons.home_rounded), label: 'Home'),
          NavigationDestination(icon: Icon(Icons.video_library_outlined), selectedIcon: Icon(Icons.video_library_rounded), label: 'Library'),
          NavigationDestination(icon: Icon(Icons.settings_outlined), selectedIcon: Icon(Icons.settings_rounded), label: 'Settings'),
        ],
      ),
    );
  }

  Widget _buildHomeTab(bool isSmall) {
    return Padding(
      padding: EdgeInsets.all(isSmall ? 16.0 : 28.0),
      child: SingleChildScrollView(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text("NexConvert", style: TextStyle(fontSize: isSmall ? 28 : 34, fontWeight: FontWeight.w800, letterSpacing: -1)),
                      const Text("Local Media Suite — 100% Offline", style: TextStyle(color: Colors.white38, fontSize: 12, fontWeight: FontWeight.w500)),
                    ],
                  ),
                ),
              ],
            ).animate().fadeIn(duration: 500.ms).slideY(begin: -0.1),

            const SizedBox(height: 20),

            // Tool quick-access row (mobile + desktop, scrollable)
            SizedBox(
              height: 92,
              child: ListView(
                scrollDirection: Axis.horizontal,
                physics: const BouncingScrollPhysics(),
                children: [
                  _buildToolCard(Icons.auto_awesome_rounded, "Creative", Colors.pinkAccent, _showCreativeSuite),
                  _buildToolCard(Icons.science_rounded, "Media Lab", Colors.indigoAccent, _showMediaLab),
                  _buildToolCard(Icons.tune_rounded, "Quality", Colors.orangeAccent, _showQualitySettings),
                  _buildToolCard(Icons.palette_rounded, "Theme", Colors.purpleAccent, _showThemePicker),
                ],
              ),
            ).animate().fadeIn(delay: 100.ms),

            const SizedBox(height: 24),

            Container(
              padding: const EdgeInsets.all(20),
              decoration: BoxDecoration(color: Colors.white.withValues(alpha: 0.03), borderRadius: BorderRadius.circular(24), border: Border.all(color: Colors.white.withValues(alpha: 0.06))),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Row(children: [
                  const Icon(Icons.cloud_download_rounded, color: Colors.blueAccent, size: 22),
                  const SizedBox(width: 12),
                  const Text("Cloud Download", style: TextStyle(fontWeight: FontWeight.bold, fontSize: 16, letterSpacing: -0.3)),
                  const Spacer(),
                  Container(padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3), decoration: BoxDecoration(color: Colors.green.withValues(alpha: 0.12), borderRadius: BorderRadius.circular(6)), child: const Text("ONLINE", style: TextStyle(color: Colors.greenAccent, fontSize: 9, fontWeight: FontWeight.bold))),
                ]),
                const SizedBox(height: 14),
                Row(children: [
                  Expanded(child: TextField(controller: _urlController, decoration: InputDecoration(hintText: "Paste YouTube / Instagram / Facebook link...", hintStyle: const TextStyle(color: Colors.white24, fontSize: 13), filled: true, fillColor: Colors.black26, border: OutlineInputBorder(borderRadius: BorderRadius.circular(14), borderSide: BorderSide.none), contentPadding: const EdgeInsets.all(16)))),
                  const SizedBox(width: 12),
                  GestureDetector(
                    onTap: _isConverting ? null : _downloadFromUrl,
                    child: Container(padding: const EdgeInsets.all(16), decoration: BoxDecoration(color: Theme.of(context).colorScheme.primary, borderRadius: BorderRadius.circular(14)), child: const Icon(Icons.download_rounded, color: Colors.white)),
                  ),
                ]),
              ]),
            ).animate().fadeIn(delay: 200.ms),

            const SizedBox(height: 16),

            Row(children: [
              Expanded(child: _buildPickButton(Icons.video_file_rounded, "Pick Video", Colors.teal, FileType.video)),
              const SizedBox(width: 12),
              Expanded(child: _buildPickButton(Icons.audio_file_rounded, "Pick Audio", Colors.blueAccent, FileType.audio)),
            ]),

            const SizedBox(height: 12),

            GestureDetector(
              onTap: _isConverting ? null : () async {
                FilePickerResult? r = await FilePicker.pickFiles(type: FileType.any, allowMultiple: true);
                if (r != null) _handleFiles(r.paths.map((pa) => File(pa!)).toList());
              },
              child: Container(
                height: 130, width: double.infinity,
                decoration: BoxDecoration(
                  gradient: LinearGradient(colors: [Theme.of(context).colorScheme.primary.withValues(alpha: 0.15), Colors.transparent]),
                  borderRadius: BorderRadius.circular(24),
                  border: Border.all(color: Theme.of(context).colorScheme.primary.withValues(alpha: 0.3), width: 2),
                ),
                child: Column(mainAxisAlignment: MainAxisAlignment.center, children: const [
                  Icon(Icons.add_to_photos_rounded, size: 40, color: Colors.white60),
                  SizedBox(height: 10),
                  Text("Batch Pick (Any Media)", style: TextStyle(color: Colors.white70, fontWeight: FontWeight.bold, fontSize: 15)),
                  SizedBox(height: 4),
                  Text("Multi-select supported", style: TextStyle(fontSize: 10, color: Colors.white24, fontWeight: FontWeight.bold)),
                ]),
              ),
            ).animate().fadeIn(delay: 300.ms),

            const SizedBox(height: 24),

            // Stats card
            ValueListenableBuilder(
              valueListenable: historyBox.listenable(),
              builder: (context, Box<ConversionHistory> box, _) {
                final total = box.length;
                final favs = box.values.where((e) => e.favorite).length;
                final totalSize = box.values.fold<int>(0, (s, e) => s + e.fileSize);
                return Container(
                  padding: const EdgeInsets.all(18),
                  decoration: BoxDecoration(color: Colors.white.withValues(alpha: 0.03), borderRadius: BorderRadius.circular(20), border: Border.all(color: Colors.white.withValues(alpha: 0.05))),
                  child: Row(mainAxisAlignment: MainAxisAlignment.spaceAround, children: [
                    _statCell("$total", "Files", Colors.tealAccent),
                    _statCell("$favs", "Favorites", Colors.amber),
                    _statCell(_humanSize(totalSize), "Storage", Colors.purpleAccent),
                  ]),
                );
              },
            ).animate().fadeIn(delay: 400.ms),
          ],
        ),
      ),
    );
  }

  Widget _statCell(String value, String label, Color c) {
    return Column(children: [
      Text(value, style: TextStyle(color: c, fontWeight: FontWeight.w800, fontSize: 20)),
      const SizedBox(height: 4),
      Text(label, style: const TextStyle(color: Colors.white38, fontSize: 11, fontWeight: FontWeight.w500)),
    ]);
  }

  Widget _buildPickButton(IconData icon, String label, Color color, FileType type) {
    return InkWell(
      onTap: _isConverting ? null : () async {
        FilePickerResult? r = await FilePicker.pickFiles(type: type, allowMultiple: true);
        if (r != null) _handleFiles(r.paths.map((pa) => File(pa!)).toList());
      },
      borderRadius: BorderRadius.circular(18),
      child: Container(
        padding: const EdgeInsets.symmetric(vertical: 18),
        decoration: BoxDecoration(color: color.withValues(alpha: 0.08), borderRadius: BorderRadius.circular(18), border: Border.all(color: color.withValues(alpha: 0.2))),
        child: Column(children: [
          Icon(icon, color: color, size: 26),
          const SizedBox(height: 8),
          Text(label, style: TextStyle(color: color, fontWeight: FontWeight.bold, fontSize: 13)),
        ]),
      ),
    );
  }

  Widget _buildToolCard(IconData icon, String label, Color color, VoidCallback onTap) {
    return Padding(
      padding: const EdgeInsets.only(right: 12),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(20),
        child: Container(
          width: 92,
          decoration: BoxDecoration(color: color.withValues(alpha: 0.1), borderRadius: BorderRadius.circular(20), border: Border.all(color: color.withValues(alpha: 0.2))),
          child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
            Icon(icon, color: color, size: 26),
            const SizedBox(height: 6),
            Text(label, style: TextStyle(color: color, fontWeight: FontWeight.bold, fontSize: 11)),
          ]),
        ),
      ),
    );
  }

  Widget _buildLibraryTab(bool isSmall) {
    return Padding(
      padding: EdgeInsets.all(isSmall ? 16.0 : 28.0),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(children: [
            const Expanded(child: Text("Library", style: TextStyle(fontSize: 28, fontWeight: FontWeight.w800, letterSpacing: -1))),
            PopupMenuButton<String>(
              icon: const Icon(Icons.sort_rounded, color: Colors.white60),
              onSelected: (v) => setState(() => _librarySort = v),
              itemBuilder: (_) => const [
                PopupMenuItem(value: 'newest', child: Text("Newest first")),
                PopupMenuItem(value: 'oldest', child: Text("Oldest first")),
                PopupMenuItem(value: 'name', child: Text("Name A-Z")),
                PopupMenuItem(value: 'size', child: Text("Largest first")),
              ],
            ),
            IconButton(
              icon: const Icon(Icons.delete_sweep_rounded, color: Colors.redAccent),
              onPressed: historyBox.isEmpty ? null : () async {
                final ok = await showDialog<bool>(context: context, builder: (c) => AlertDialog(
                  backgroundColor: const Color(0xFF1E293B),
                  title: const Text("Clear all history?"),
                  content: const Text("Files on disk remain. Only entries removed."),
                  actions: [
                    TextButton(onPressed: () => Navigator.pop(c, false), child: const Text("Cancel")),
                    TextButton(onPressed: () => Navigator.pop(c, true), child: const Text("Clear", style: TextStyle(color: Colors.redAccent))),
                  ],
                ));
                if (ok == true) historyBox.clear();
              },
            ),
          ]),
          const SizedBox(height: 12),
          TextField(
            controller: _searchCtrl,
            onChanged: (_) => setState(() {}),
            decoration: InputDecoration(
              hintText: "Search files...",
              hintStyle: const TextStyle(color: Colors.white24),
              prefixIcon: const Icon(Icons.search_rounded, color: Colors.white38),
              filled: true,
              fillColor: Colors.black26,
              border: OutlineInputBorder(borderRadius: BorderRadius.circular(14), borderSide: BorderSide.none),
            ),
          ),
          const SizedBox(height: 12),
          SizedBox(
            height: 36,
            child: ListView(scrollDirection: Axis.horizontal, children: [
              _filterChip('all', 'All'),
              _filterChip('favorite', '★ Favorites'),
              _filterChip('video', 'Video'),
              _filterChip('audio', 'Audio'),
              _filterChip('cloud', 'Downloaded'),
              _filterChip('medialab', 'Media Lab'),
            ]),
          ),
          const SizedBox(height: 12),
          Expanded(
            child: ValueListenableBuilder(
              valueListenable: historyBox.listenable(),
              builder: (context, Box<ConversionHistory> box, _) {
                final audioFmts = {'mp3', 'wav', 'flac', 'aac', 'm4a', 'ogg'};
                final q = _searchCtrl.text.toLowerCase();
                List<MapEntry<int, ConversionHistory>> items = [];
                for (int i = 0; i < box.length; i++) {
                  final it = box.getAt(i);
                  if (it == null) continue;
                  if (q.isNotEmpty && !it.fileName.toLowerCase().contains(q)) continue;
                  switch (_libraryFilter) {
                    case 'favorite': if (!it.favorite) continue; break;
                    case 'video': if (audioFmts.contains(it.format)) continue; break;
                    case 'audio': if (!audioFmts.contains(it.format)) continue; break;
                    case 'cloud': if (it.sourceType != 'cloud') continue; break;
                    case 'medialab': if (it.sourceType != 'medialab') continue; break;
                  }
                  items.add(MapEntry(i, it));
                }
                switch (_librarySort) {
                  case 'oldest': items.sort((a, b) => a.value.dateTime.compareTo(b.value.dateTime)); break;
                  case 'name': items.sort((a, b) => a.value.fileName.toLowerCase().compareTo(b.value.fileName.toLowerCase())); break;
                  case 'size': items.sort((a, b) => b.value.fileSize.compareTo(a.value.fileSize)); break;
                  default: items.sort((a, b) => b.value.dateTime.compareTo(a.value.dateTime));
                }
                if (items.isEmpty) {
                  return Center(child: Column(mainAxisAlignment: MainAxisAlignment.center, children: const [
                    Icon(Icons.inbox_rounded, size: 56, color: Colors.white12),
                    SizedBox(height: 12),
                    Text("No items", style: TextStyle(color: Colors.white24)),
                  ]));
                }
                return ListView.separated(
                  itemCount: items.length,
                  separatorBuilder: (c, i) => const SizedBox(height: 10),
                  itemBuilder: (c, i) {
                    final boxIdx = items[i].key;
                    final item = items[i].value;
                    final c = _formatColor(item.format);
                    return Dismissible(
                      key: ValueKey('${item.filePath}_${item.dateTime.millisecondsSinceEpoch}'),
                      direction: DismissDirection.endToStart,
                      background: Container(decoration: BoxDecoration(color: Colors.red.withValues(alpha: 0.2), borderRadius: BorderRadius.circular(18)), alignment: Alignment.centerRight, padding: const EdgeInsets.only(right: 20), child: const Icon(Icons.delete_outline_rounded, color: Colors.redAccent)),
                      onDismissed: (_) => box.deleteAt(boxIdx),
                      child: Container(
                        decoration: BoxDecoration(color: Colors.white.withValues(alpha: 0.03), borderRadius: BorderRadius.circular(18), border: Border.all(color: item.favorite ? Colors.amber.withValues(alpha: 0.3) : Colors.white.withValues(alpha: 0.05))),
                        child: ListTile(
                          contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
                          leading: Container(padding: const EdgeInsets.all(10), decoration: BoxDecoration(color: c.withValues(alpha: 0.12), borderRadius: BorderRadius.circular(12)), child: Icon(_formatIcon(item.format), color: c)),
                          title: Text(item.fileName, style: const TextStyle(fontSize: 13, fontWeight: FontWeight.bold), maxLines: 1, overflow: TextOverflow.ellipsis),
                          subtitle: Text("${item.format.toUpperCase()}  •  ${_humanSize(item.fileSize)}  •  ${DateFormat('MMM d, h:mm a').format(item.dateTime)}", style: const TextStyle(fontSize: 10, color: Colors.white38)),
                          trailing: PopupMenuButton<String>(
                            icon: const Icon(Icons.more_vert_rounded, color: Colors.white38),
                            onSelected: (v) async {
                              switch (v) {
                                case 'open': OpenFile.open(item.filePath); break;
                                case 'share':
                                  try { await Share.shareXFiles([XFile(item.filePath)], text: item.fileName); } catch (e) { _showSnackBar("Share failed: $e", Colors.red); }
                                  break;
                                case 'fav':
                                  item.favorite = !item.favorite;
                                  await item.save();
                                  setState(() {});
                                  break;
                                case 'delete_entry': await box.deleteAt(boxIdx); break;
                                case 'delete_file':
                                  try {
                                    final f = File(item.filePath);
                                    if (await f.exists()) await f.delete();
                                    await box.deleteAt(boxIdx);
                                    _showSnackBar("Deleted from disk", Colors.orange);
                                  } catch (e) { _showSnackBar("Delete failed: $e", Colors.red); }
                                  break;
                              }
                            },
                            itemBuilder: (_) => [
                              const PopupMenuItem(value: 'open', child: Row(children: [Icon(Icons.play_arrow_rounded, size: 18, color: Colors.greenAccent), SizedBox(width: 10), Text("Open")])),
                              const PopupMenuItem(value: 'share', child: Row(children: [Icon(Icons.share_rounded, size: 18, color: Colors.blueAccent), SizedBox(width: 10), Text("Share")])),
                              PopupMenuItem(value: 'fav', child: Row(children: [Icon(item.favorite ? Icons.star_rounded : Icons.star_border_rounded, size: 18, color: Colors.amber), const SizedBox(width: 10), Text(item.favorite ? "Unfavorite" : "Favorite")])),
                              const PopupMenuDivider(),
                              const PopupMenuItem(value: 'delete_entry', child: Row(children: [Icon(Icons.remove_circle_outline_rounded, size: 18, color: Colors.orange), SizedBox(width: 10), Text("Remove entry")])),
                              const PopupMenuItem(value: 'delete_file', child: Row(children: [Icon(Icons.delete_forever_rounded, size: 18, color: Colors.redAccent), SizedBox(width: 10), Text("Delete file")])),
                            ],
                          ),
                          onTap: () => OpenFile.open(item.filePath),
                          onLongPress: () async { item.favorite = !item.favorite; await item.save(); setState(() {}); },
                        ),
                      ),
                    ).animate().fadeIn(delay: (i * 30).ms).slideX(begin: 0.05);
                  },
                );
              },
            ),
          ),
        ],
      ),
    );
  }

  Widget _filterChip(String value, String label) {
    final active = _libraryFilter == value;
    return Padding(
      padding: const EdgeInsets.only(right: 8),
      child: ChoiceChip(
        label: Text(label, style: TextStyle(color: active ? Colors.black : Colors.white70, fontWeight: FontWeight.bold, fontSize: 11)),
        selected: active,
        selectedColor: Theme.of(context).colorScheme.primary,
        backgroundColor: Colors.white.withValues(alpha: 0.05),
        onSelected: (_) => setState(() => _libraryFilter = value),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
        side: BorderSide.none,
      ),
    );
  }

  Widget _buildSettingsTab(bool isSmall) {
    return Padding(
      padding: EdgeInsets.all(isSmall ? 16.0 : 28.0),
      child: ListView(children: [
        const Text("Settings", style: TextStyle(fontSize: 28, fontWeight: FontWeight.w800, letterSpacing: -1)),
        const SizedBox(height: 8),
        const Text("All data stored locally on device.", style: TextStyle(color: Colors.white38, fontSize: 12)),
        const SizedBox(height: 24),

        _settingsTile(Icons.palette_rounded, Colors.purpleAccent, "App Theme", "Change accent color", _showThemePicker),
        _settingsTile(Icons.tune_rounded, Colors.orangeAccent, "Output Quality", "Bitrate, resolution, compression", _showQualitySettings),
        _settingsTile(Icons.auto_awesome_rounded, Colors.pinkAccent, "Creative Suite", "Watermark, crop, rotate, subtitles", _showCreativeSuite),
        _settingsTile(Icons.science_rounded, Colors.indigoAccent, "Media Lab", "Audio + image → video", _showMediaLab),
        _settingsTile(Icons.cookie_rounded, Colors.amberAccent, "Instagram Cookie", "Paste sessionid for private/login-walled posts", _showIgCookieDialog),

        const SizedBox(height: 16),
        const Padding(padding: EdgeInsets.symmetric(horizontal: 4, vertical: 8), child: Text("DATA", style: TextStyle(color: Colors.white38, fontSize: 11, fontWeight: FontWeight.bold, letterSpacing: 1.2))),

        _settingsTile(Icons.folder_zip_rounded, Colors.tealAccent, "Export Library", "Backup history as JSON", _exportLibrary),
        _settingsTile(Icons.file_upload_rounded, Colors.lightBlueAccent, "Import Library", "Restore history from JSON", _importLibrary),
        _settingsTile(Icons.delete_forever_rounded, Colors.redAccent, "Clear All History", "Remove all entries", () async {
          final ok = await showDialog<bool>(context: context, builder: (c) => AlertDialog(
            backgroundColor: const Color(0xFF1E293B),
            title: const Text("Confirm clear"),
            content: const Text("All history entries removed. Files on disk untouched."),
            actions: [
              TextButton(onPressed: () => Navigator.pop(c, false), child: const Text("Cancel")),
              TextButton(onPressed: () => Navigator.pop(c, true), child: const Text("Clear", style: TextStyle(color: Colors.redAccent))),
            ],
          ));
          if (ok == true) await historyBox.clear();
        }),

        const SizedBox(height: 24),
        const Padding(padding: EdgeInsets.symmetric(horizontal: 4, vertical: 8), child: Text("ABOUT", style: TextStyle(color: Colors.white38, fontSize: 11, fontWeight: FontWeight.bold, letterSpacing: 1.2))),
        Container(
          padding: const EdgeInsets.all(18),
          decoration: BoxDecoration(color: Colors.white.withValues(alpha: 0.03), borderRadius: BorderRadius.circular(18)),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: const [
            Text("NexConvert Pro", style: TextStyle(fontWeight: FontWeight.bold, fontSize: 16)),
            SizedBox(height: 4),
            Text("v1.0.0  •  Offline-first local media suite", style: TextStyle(color: Colors.white38, fontSize: 12)),
            SizedBox(height: 12),
            Text("Powered by FFmpegKit + Hive local DB.", style: TextStyle(color: Colors.white54, fontSize: 11)),
          ]),
        ),
      ]),
    );
  }

  Widget _settingsTile(IconData icon, Color color, String title, String sub, VoidCallback onTap) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(18),
        child: Container(
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(color: Colors.white.withValues(alpha: 0.03), borderRadius: BorderRadius.circular(18), border: Border.all(color: Colors.white.withValues(alpha: 0.05))),
          child: Row(children: [
            Container(padding: const EdgeInsets.all(10), decoration: BoxDecoration(color: color.withValues(alpha: 0.12), borderRadius: BorderRadius.circular(12)), child: Icon(icon, color: color, size: 20)),
            const SizedBox(width: 14),
            Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(title, style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 14)),
              Text(sub, style: const TextStyle(color: Colors.white38, fontSize: 11)),
            ])),
            const Icon(Icons.arrow_forward_ios_rounded, size: 14, color: Colors.white24),
          ]),
        ),
      ),
    );
  }

  void _showIgCookieDialog() {
    final ctrl = TextEditingController(text: (settingsBox.get('ig_cookie') as String?) ?? '');
    showDialog(context: context, builder: (c) => AlertDialog(
      backgroundColor: const Color(0xFF1E293B),
      title: const Text("Instagram Cookie"),
      content: SingleChildScrollView(child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
        const Text("Paste full Cookie header from logged-in browser.\nFormat: sessionid=...; ds_user_id=...; csrftoken=...",
            style: TextStyle(color: Colors.white60, fontSize: 12)),
        const SizedBox(height: 12),
        TextField(controller: ctrl, maxLines: 4, decoration: const InputDecoration(
          hintText: "sessionid=abc; ds_user_id=123; ...",
          border: OutlineInputBorder(),
        )),
        const SizedBox(height: 8),
        const Text("Stored locally only. Used as Cookie header on instagram.com requests.",
            style: TextStyle(color: Colors.white38, fontSize: 10)),
      ])),
      actions: [
        TextButton(onPressed: () { settingsBox.delete('ig_cookie'); Navigator.pop(c); _showSnackBar("IG cookie cleared", Colors.orange); }, child: const Text("Clear")),
        TextButton(onPressed: () => Navigator.pop(c), child: const Text("Cancel")),
        TextButton(onPressed: () { settingsBox.put('ig_cookie', ctrl.text.trim()); Navigator.pop(c); _showSnackBar("IG cookie saved", Colors.green); }, child: const Text("Save")),
      ],
    ));
  }

  Future<void> _exportLibrary() async {
    try {
      final list = historyBox.values.map((e) => {
        'fileName': e.fileName,
        'filePath': e.filePath,
        'format': e.format,
        'dateTime': e.dateTime.toIso8601String(),
        'fileSize': e.fileSize,
        'favorite': e.favorite,
        'sourceType': e.sourceType,
      }).toList();
      final dir = await _getOutputDir('json');
      final out = File(p.join(dir.path, 'nexconvert_library_${DateTime.now().millisecondsSinceEpoch}.json'));
      await out.writeAsString(const JsonEncoder.withIndent('  ').convert(list));
      _showSnackBar("Exported to ${out.path}", Colors.green);
    } catch (e) {
      _showSnackBar("Export failed: $e", Colors.red);
    }
  }

  Future<void> _importLibrary() async {
    try {
      final r = await FilePicker.pickFiles(type: FileType.custom, allowedExtensions: ['json']);
      if (r == null) return;
      final raw = await File(r.files.single.path!).readAsString();
      final list = (json.decode(raw) as List).cast<Map<String, dynamic>>();
      int added = 0;
      for (final m in list) {
        historyBox.add(ConversionHistory(
          fileName: m['fileName'] ?? '',
          filePath: m['filePath'] ?? '',
          format: m['format'] ?? '',
          dateTime: DateTime.tryParse(m['dateTime'] ?? '') ?? DateTime.now(),
          fileSize: (m['fileSize'] as int?) ?? 0,
          favorite: (m['favorite'] as bool?) ?? false,
          sourceType: (m['sourceType'] as String?) ?? 'convert',
        ));
        added++;
      }
      _showSnackBar("Imported $added entries", Colors.green);
    } catch (e) {
      _showSnackBar("Import failed: $e", Colors.red);
    }
  }

  Widget _buildIconButton(IconData icon, Color color, VoidCallback onTap) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(16),
      child: Container(padding: const EdgeInsets.all(12), decoration: BoxDecoration(color: color.withValues(alpha: 0.1), borderRadius: BorderRadius.circular(16), border: Border.all(color: color.withValues(alpha: 0.2))), child: Icon(icon, color: color, size: 20)),
    );
  }
}
