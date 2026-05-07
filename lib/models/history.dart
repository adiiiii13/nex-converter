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

  ConversionHistory({
    required this.fileName,
    required this.filePath,
    required this.format,
    required this.dateTime,
  });
}
