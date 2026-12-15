import 'dart:typed_data';
import 'package:share_plus/share_plus.dart';

Future<void> saveXlsx(Uint8List bytes, String filename) async {
  await Share.shareXFiles(
    [XFile.fromData(bytes, mimeType: 'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet', name: filename)],
    fileNameOverrides: [filename],
  );
}
