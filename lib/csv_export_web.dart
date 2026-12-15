import 'dart:js_interop';
import 'dart:typed_data';
import 'package:web/web.dart' as web;

Future<void> saveCsv(Uint8List bytes, String filename) async {
  // UTF-8 BOM makes multilingual CSV exports readable in Microsoft Excel.
  // Preserve original CSV values, columns and quoting unchanged.
  if (!(bytes.length >= 3 && bytes[0] == 0xEF && bytes[1] == 0xBB && bytes[2] == 0xBF)) {
    bytes = Uint8List.fromList(<int>[0xEF, 0xBB, 0xBF, ...bytes]);
  }
  final blob = web.Blob(<JSAny>[bytes.toJS].toJS, web.BlobPropertyBag(type: 'text/csv;charset=utf-8'));
  final url = web.URL.createObjectURL(blob);
  try {
    final anchor = web.HTMLAnchorElement()..href = url..download = filename;
    anchor.style.display = 'none';
    web.document.body?.append(anchor);
    anchor.click();
    anchor.remove();
  } finally {
    // Allow Chrome/Edge time to begin reading the Blob before releasing it.
    await Future<void>.delayed(const Duration(seconds: 3));
    web.URL.revokeObjectURL(url);
  }
}
