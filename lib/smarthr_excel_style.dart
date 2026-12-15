import 'package:excel/excel.dart' as xl;

/// Consistent presentation for SmartHr Excel reports. Does not alter values.
class SmartHrExcelStyle {
  static void apply(xl.Sheet sheet, {required int columns, required int rows}) {
    if (columns <= 0 || rows <= 0) return;
    final header = xl.CellStyle(
      backgroundColorHex: xl.ExcelColor.fromHexString('#092766'),
      fontColorHex: xl.ExcelColor.fromHexString('#FFFFFF'),
      bold: true,
      horizontalAlign: xl.HorizontalAlign.Center,
      verticalAlign: xl.VerticalAlign.Center,
      textWrapping: xl.TextWrapping.WrapText,
    );
    final alternate = xl.CellStyle(
      backgroundColorHex: xl.ExcelColor.fromHexString('#F0F6FF'),
      fontColorHex: xl.ExcelColor.fromHexString('#14284A'),
      verticalAlign: xl.VerticalAlign.Center,
    );
    final regular = xl.CellStyle(
      backgroundColorHex: xl.ExcelColor.fromHexString('#FFFFFF'),
      fontColorHex: xl.ExcelColor.fromHexString('#14284A'),
      verticalAlign: xl.VerticalAlign.Center,
    );
    for (var c = 0; c < columns; c++) {
      sheet.setColumnWidth(c, c == 0 ? 32 : 23);
      for (var r = 0; r < rows; r++) {
        sheet.cell(xl.CellIndex.indexByColumnRow(columnIndex: c, rowIndex: r))
            .cellStyle = r == 0 ? header : (r.isEven ? alternate : regular);
      }
    }
    sheet.setRowHeight(0, 38);
    for (var r = 1; r < rows; r++) {
      sheet.setRowHeight(r, 27);
    }
  }
}
