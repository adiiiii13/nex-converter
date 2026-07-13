import 'package:hive/hive.dart';

part 'history.g.dart';

@HiveType(typeId: 0)
class ConversionHistory extends HiveObject {
  @HiveField(0)
  final String fileName;

  @HiveField(1)
  final String filePath;

  @HiveField(2)
  final String format;

  @HiveField(3)
  final DateTime dateTime;

  @HiveField(4, defaultValue: 0)
  int fileSize;

  @HiveField(5, defaultValue: false)
  bool favorite;

  @HiveField(6, defaultValue: '')
  String sourceType;

  ConversionHistory({
    required this.fileName,
    required this.filePath,
    required this.format,
    required this.dateTime,
    this.fileSize = 0,
    this.favorite = false,
    this.sourceType = 'convert',
  });
}
