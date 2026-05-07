import 'package:flutter/material.dart';
import 'package:hive_flutter/hive_flutter.dart';
import 'package:file_picker/file_picker.dart';
import 'package:path_provider/path_provider.dart';
import 'package:ffmpeg_kit_flutter_full/ffmpeg_kit.dart';
import 'package:ffmpeg_kit_flutter_full/return_code.dart';
import 'dart:io';
import 'package:path/path.dart' as p;
import 'package:google_fonts/google_fonts.dart';
import 'package:flutter_animate/flutter_animate.dart';
import 'package:intl/intl.dart';
import 'package:desktop_drop/desktop_drop.dart';

import 'package:flutter/foundation.dart' show kIsWeb;
import 'models/history.dart';

void main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await Hive.initFlutter();
  Hive.registerAdapter(ConversionHistoryAdapter());
  await Hive.openBox<ConversionHistory>('history');
  runApp(const VideoConverterApp());
}

class VideoConverterApp extends StatelessWidget {
  const VideoConverterApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'NexConvert Pro',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        brightness: Brightness.dark,
        colorScheme: ColorScheme.fromSeed(
          seedColor: const Color(0xFF6366F1),
          brightness: Brightness.dark,
          primary: const Color(0xFF6366F1),
          secondary: const Color(0xFF10B981),
          surface: const Color(0xFF0F172A),
        ),
        textTheme: GoogleFonts.outfitTextTheme(ThemeData.dark().textTheme),
        useMaterial3: true,
      ),
      home: const HomeScreen(),
    );
  }
}

class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key});

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  final Box<ConversionHistory> historyBox = Hive.box<ConversionHistory>('history');
  bool _isConverting = false;
  String _status = "Ready";
  bool _isDragging = false;

  Future<void> _pickFiles() async {
    FilePickerResult? result = await FilePicker.pickFiles(
      type: FileType.video,
      allowMultiple: false,
    );

    if (result != null && result.files.single.path != null) {
      _showFormatDialog(File(result.files.single.path!));
    }
  }

  void _showFormatDialog(File inputFile) {
    showModalBottomSheet(
      context: context,
      backgroundColor: const Color(0xFF1E293B),
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (context) {
        return Container(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                "Convert ${p.basename(inputFile.path)}",
                style: const TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
              const SizedBox(height: 8),
              const Text("Select target format", style: TextStyle(color: Colors.white70)),
              const SizedBox(height: 24),
              _buildFormatOption(
                icon: Icons.music_note_rounded,
                title: "MP3 Audio",
                subtitle: "High quality audio extraction (192kbps)",
                color: Colors.blue,
                onTap: () {
                  Navigator.pop(context);
                  _convertVideo(inputFile, 'mp3');
                },
              ),
              const SizedBox(height: 12),
              _buildFormatOption(
                icon: Icons.movie_filter_rounded,
                title: "MP4 Video",
                subtitle: "Standard H.264 video compression",
                color: Colors.teal,
                onTap: () {
                  Navigator.pop(context);
                  _convertVideo(inputFile, 'mp4');
                },
              ),
              const SizedBox(height: 24),
            ],
          ),
        );
      },
    );
  }

  Widget _buildFormatOption({
    required IconData icon,
    required String title,
    required String subtitle,
    required Color color,
    required VoidCallback onTap,
  }) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(16),
      child: Container(
        padding: const EdgeInsets.all(16),
        decoration: BoxDecoration(
          color: color.withOpacity(0.1),
          borderRadius: BorderRadius.circular(16),
          border: Border.all(color: color.withOpacity(0.2)),
        ),
        child: Row(
          children: [
            Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: color.withOpacity(0.2),
                shape: BoxShape.circle,
              ),
              child: Icon(icon, color: color),
            ),
            const SizedBox(width: 16),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(title, style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 16)),
                  Text(subtitle, style: const TextStyle(color: Colors.white60, fontSize: 12)),
                ],
              ),
            ),
            const Icon(Icons.arrow_forward_ios_rounded, size: 16, color: Colors.white24),
          ],
        ),
      ),
    );
  }

  Future<void> _convertVideo(File inputFile, String outputFormat) async {
    if (kIsWeb) {
      _showWebWarning();
      return;
    }
    final directory = await getApplicationDocumentsDirectory();
    final outputFileName = "${p.basenameWithoutExtension(inputFile.path)}_${DateTime.now().millisecondsSinceEpoch}.$outputFormat";
    final outputPath = p.join(directory.path, outputFileName);

    setState(() {
      _isConverting = true;
      _status = "Initializing...";
    });

    String command = "";
    if (outputFormat == 'mp3') {
      command = "-i \"${inputFile.path}\" -vn -ar 44100 -ac 2 -b:a 192k \"$outputPath\"";
    } else {
      command = "-i \"${inputFile.path}\" -c:v libx264 -preset ultrafast \"$outputPath\"";
    }

    await FFmpegKit.executeAsync(
      command,
      (session) async {
        final returnCode = await session.getReturnCode();
        setState(() {
          _isConverting = false;
        });

        if (ReturnCode.isSuccess(returnCode)) {
          final history = ConversionHistory(
            fileName: outputFileName,
            filePath: outputPath,
            format: outputFormat,
            dateTime: DateTime.now(),
          );
          historyBox.add(history);
          _showSnackBar("Success! Saved to Documents", Colors.green);
        } else {
          _showSnackBar("Conversion Failed", Colors.red);
        }
      },
      (log) => print(log.getMessage()),
      (statistics) {
        setState(() {
          _status = "Processing... ${statistics.getTime()}ms";
        });
      },
    );
  }

  void _showSnackBar(String message, Color color) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(message),
        backgroundColor: color,
        behavior: SnackBarBehavior.floating,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
      ),
    );
  }

  void _showWebWarning() {
    showDialog(
      context: context,
      builder: (context) => AlertDialog(
        backgroundColor: const Color(0xFF1E293B),
        title: const Text("Platform Not Supported"),
        content: const Text(
          "Video conversion uses native libraries (FFmpeg) that are not available in the web browser. \n\nPlease run this app as a Windows Desktop application to use the conversion features.",
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text("I Understand"),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Theme.of(context).colorScheme.surface,
      body: Stack(
        children: [
          // Background Gradient Glow
          Positioned(
            top: -100,
            right: -100,
            child: Container(
              width: 300,
              height: 300,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: Theme.of(context).colorScheme.primary.withOpacity(0.15),
              ),
            ),
          ).animate().fadeIn(duration: 2.seconds),

          SafeArea(
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 24.0),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const SizedBox(height: 32),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            "NexConvert Pro",
                            style: GoogleFonts.outfit(
                              fontSize: 28,
                              fontWeight: FontWeight.bold,
                              letterSpacing: -0.5,
                            ),
                          ),
                          const Text(
                            "Professional Video Toolkit",
                            style: TextStyle(color: Colors.white54),
                          ),
                        ],
                      ),
                      Container(
                        padding: const EdgeInsets.all(8),
                        decoration: BoxDecoration(
                          color: Colors.white.withOpacity(0.05),
                          borderRadius: BorderRadius.circular(12),
                        ),
                        child: const Icon(Icons.settings_outlined, color: Colors.white70),
                      ),
                    ],
                  ).animate().fadeIn(duration: 600.ms).slideX(begin: -0.1),

                  const SizedBox(height: 32),

                  // Drop Zone
                  DropTarget(
                    onDragDone: (detail) {
                      if (detail.files.isNotEmpty) {
                        _showFormatDialog(File(detail.files.first.path));
                      }
                    },
                    onDragEntered: (detail) => setState(() => _isDragging = true),
                    onDragExited: (detail) => setState(() => _isDragging = false),
                    child: GestureDetector(
                      onTap: _isConverting ? null : _pickFiles,
                      child: Container(
                        height: 180,
                        width: double.infinity,
                        decoration: BoxDecoration(
                          color: _isDragging 
                            ? Theme.of(context).colorScheme.primary.withOpacity(0.1)
                            : Colors.white.withOpacity(0.03),
                          borderRadius: BorderRadius.circular(24),
                          border: Border.all(
                            color: _isDragging 
                              ? Theme.of(context).colorScheme.primary 
                              : Colors.white.withOpacity(0.1),
                            width: 2,
                            style: BorderStyle.solid,
                          ),
                        ),
                        child: Column(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            Icon(
                              Icons.cloud_upload_outlined,
                              size: 48,
                              color: _isDragging 
                                ? Theme.of(context).colorScheme.primary 
                                : Colors.white38,
                            ),
                            const SizedBox(height: 16),
                            Text(
                              _isDragging ? "Drop to convert" : "Click or drag video here",
                              style: TextStyle(
                                fontSize: 16,
                                fontWeight: FontWeight.w500,
                                color: _isDragging 
                                  ? Theme.of(context).colorScheme.primary 
                                  : Colors.white70,
                              ),
                            ),
                            const SizedBox(height: 4),
                            const Text(
                              "Support for MP4, MKV, MOV, and more",
                              style: TextStyle(fontSize: 12, color: Colors.white24),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ).animate().scale(delay: 200.ms),

                  const SizedBox(height: 40),

                  Text(
                    "Recent Conversions",
                    style: GoogleFonts.outfit(
                      fontSize: 20,
                      fontWeight: FontWeight.w600,
                    ),
                  ).animate().fadeIn(delay: 400.ms),

                  const SizedBox(height: 16),

                  Expanded(
                    child: ValueListenableBuilder(
                      valueListenable: historyBox.listenable(),
                      builder: (context, Box<ConversionHistory> box, _) {
                        if (box.isEmpty) {
                          return Center(
                            child: Column(
                              mainAxisAlignment: MainAxisAlignment.center,
                              children: [
                                Icon(Icons.history_rounded, size: 64, color: Colors.white.withOpacity(0.05)),
                                const SizedBox(height: 16),
                                const Text("No history found", style: TextStyle(color: Colors.white24)),
                              ],
                            ),
                          );
                        }

                        return ListView.separated(
                          physics: const BouncingScrollPhysics(),
                          itemCount: box.length,
                          separatorBuilder: (context, index) => const SizedBox(height: 12),
                          itemBuilder: (context, index) {
                            final history = box.getAt(box.length - 1 - index);
                            return _buildHistoryCard(history!);
                          },
                        );
                      },
                    ),
                  ),
                ],
              ),
            ),
          ),

          // Global Progress Overlay
          if (_isConverting)
            Positioned.fill(
              child: Container(
                color: Colors.black87,
                child: Center(
                  child: Container(
                    padding: const EdgeInsets.all(32),
                    margin: const EdgeInsets.all(40),
                    decoration: BoxDecoration(
                      color: const Color(0xFF1E293B),
                      borderRadius: BorderRadius.circular(24),
                      boxShadow: [
                        BoxShadow(
                          color: Colors.black.withOpacity(0.5),
                          blurRadius: 20,
                          offset: const Offset(0, 10),
                        )
                      ],
                    ),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const CircularProgressIndicator(strokeWidth: 6),
                        const SizedBox(height: 24),
                        Text(
                          _status,
                          textAlign: TextAlign.center,
                          style: const TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
                        ),
                        const SizedBox(height: 8),
                        const Text(
                          "This might take a moment depending on the video size",
                          textAlign: TextAlign.center,
                          style: TextStyle(color: Colors.white54, fontSize: 13),
                        ),
                        const SizedBox(height: 24),
                        TextButton(
                          onPressed: () {
                            FFmpegKit.cancel();
                            setState(() => _isConverting = false);
                          },
                          child: const Text("Cancel Conversion", style: TextStyle(color: Colors.redAccent)),
                        )
                      ],
                    ),
                  ),
                ).animate().fadeIn().scale(),
              ),
            ),
        ],
      ),
    );
  }

  Widget _buildHistoryCard(ConversionHistory history) {
    return Container(
      decoration: BoxDecoration(
        color: Colors.white.withOpacity(0.03),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: Colors.white.withOpacity(0.05)),
      ),
      child: ListTile(
        contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
        leading: Container(
          width: 48,
          height: 48,
          decoration: BoxDecoration(
            color: (history.format == 'mp3' ? Colors.blue : Colors.teal).withOpacity(0.15),
            borderRadius: BorderRadius.circular(12),
          ),
          child: Icon(
            history.format == 'mp3' ? Icons.audiotrack_rounded : Icons.videocam_rounded,
            color: history.format == 'mp3' ? Colors.blue : Colors.teal,
          ),
        ),
        title: Text(
          history.fileName,
          style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 14),
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
        ),
        subtitle: Text(
          DateFormat('MMM d, h:mm a').format(history.dateTime),
          style: const TextStyle(color: Colors.white38, fontSize: 12),
        ),
        trailing: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            IconButton(
              icon: const Icon(Icons.folder_open_rounded, size: 20, color: Colors.white54),
              onPressed: () {
                // Open folder logic
              },
            ),
            IconButton(
              icon: const Icon(Icons.share_rounded, size: 20, color: Colors.white54),
              onPressed: () {},
            ),
          ],
        ),
      ),
    ).animate().fadeIn(duration: 400.ms).slideX(begin: 0.1);
  }
}
