import 'package:flutter/material.dart';
import 'package:hive_flutter/hive_flutter.dart';
import 'package:file_picker/file_picker.dart';
import 'package:path_provider/path_provider.dart';
import 'package:ffmpeg_kit_flutter_full/ffmpeg_kit.dart';
import 'package:ffmpeg_kit_flutter_full/return_code.dart';
import 'package:ffmpeg_kit_flutter_full/statistics.dart';
import 'dart:io';
import 'package:path/path.dart' as p;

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
      title: 'Pro Video Converter',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        brightness: Brightness.dark,
        primarySwatch: Colors.deepPurple,
        useMaterial3: true,
        scaffoldBackgroundColor: const Color(0xFF0F0F1E),
        cardTheme: CardTheme(
          color: const Color(0xFF1E1E2E),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        ),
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
  double _progress = 0.0;
  String _status = "Ready";

  Future<void> _pickAndConvert() async {
    FilePickerResult? result = await FilePicker.platform.pickFiles(
      type: FileType.video,
    );

    if (result != null) {
      File inputFile = File(result.files.single.path!);
      _showFormatDialog(inputFile);
    }
  }

  void _showFormatDialog(File inputFile) {
    showModalBottomSheet(
      context: context,
      backgroundColor: const Color(0xFF1E1E2E),
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (context) {
        return Padding(
          padding: const EdgeInsets.all(20.0),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Text("Select Output Format", style: TextStyle(fontSize: 20, fontWeight: FontWeight.bold)),
              const SizedBox(height: 20),
              ListTile(
                leading: const Icon(Icons.music_note, color: Colors.blue),
                title: const Text("Convert to MP3 (Audio)"),
                onTap: () {
                  Navigator.pop(context);
                  _convertVideo(inputFile, 'mp3');
                },
              ),
              ListTile(
                leading: const Icon(Icons.movie, color: Colors.green),
                title: const Text("Convert to MP4 (Video)"),
                onTap: () {
                  Navigator.pop(context);
                  _convertVideo(inputFile, 'mp4');
                },
              ),
            ],
          ),
        );
      },
    );
  }

  Future<void> _convertVideo(File inputFile, String outputFormat) async {
    final directory = await getApplicationDocumentsDirectory();
    final outputFileName = "${p.basenameWithoutExtension(inputFile.path)}_converted.$outputFormat";
    final outputPath = p.join(directory.path, outputFileName);

    setState(() {
      _isConverting = true;
      _progress = 0.0;
      _status = "Converting...";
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
        // Simple progress logic (this can be improved with total duration)
        setState(() {
          _status = "Processing frames...";
        });
      },
    );
  }

  void _showSnackBar(String message, Color color) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(message), backgroundColor: color),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text("Video Converter Pro"),
        centerTitle: true,
        elevation: 0,
        backgroundColor: Colors.transparent,
      ),
      body: ValueListenableBuilder(
        valueListenable: historyBox.listenable(),
        builder: (context, Box<ConversionHistory> box, _) {
          if (box.isEmpty) {
            return const Center(
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Icon(Icons.video_library_outlined, size: 80, color: Colors.grey),
                  SizedBox(height: 16),
                  Text("No conversions yet", style: TextStyle(color: Colors.grey)),
                ],
              ),
            );
          }

          return ListView.builder(
            padding: const EdgeInsets.all(16),
            itemCount: box.length,
            itemBuilder: (context, index) {
              final history = box.getAt(box.length - 1 - index);
              return Card(
                child: ListTile(
                  leading: Icon(
                    history!.format == 'mp3' ? Icons.audiotrack : Icons.videocam,
                    color: Colors.deepPurpleAccent,
                  ),
                  title: Text(history.fileName),
                  subtitle: Text(history.dateTime.toString().split('.')[0]),
                  trailing: IconButton(
                    icon: const Icon(Icons.share, size: 20),
                    onPressed: () {
                      // Share logic can be added here
                    },
                  ),
                ),
              );
            },
          );
        },
      ),
      bottomNavigationBar: _isConverting
          ? Container(
              padding: const EdgeInsets.all(20),
              color: const Color(0xFF1E1E2E),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(_status, style: const TextStyle(fontWeight: FontWeight.bold)),
                  const SizedBox(height: 10),
                  const LinearProgressIndicator(),
                ],
              ),
            )
          : null,
      floatingActionButton: FloatingActionButton.extended(
        onPressed: _isConverting ? null : _pickAndConvert,
        label: const Text("Convert Video"),
        icon: const Icon(Icons.add),
        backgroundColor: Colors.deepPurpleAccent,
      ),
    );
  }
}
