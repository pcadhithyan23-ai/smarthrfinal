import 'dart:typed_data';
import 'package:share_plus/share_plus.dart';

Future<void> saveCsv(Uint8List bytes, String filename) async {
  // UTF-8 BOM makes multilingual CSV exports readable in Microsoft Excel.
  // Preserve original CSV values, columns and quoting unchanged.
  if (!(bytes.length >= 3 && bytes[0] == 0xEF && bytes[1] == 0xBB && bytes[2] == 0xBF)) {
    bytes = Uint8List.fromList(<int>[0xEF, 0xBB, 0xBF, ...bytes]);
  }
  await Share.shareXFiles(
    [XFile.fromData(bytes, mimeType: 'text/csv', name: filename)],
    fileNameOverrides: [filename],
  );
}
