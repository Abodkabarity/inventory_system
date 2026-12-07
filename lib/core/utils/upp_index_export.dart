import 'dart:typed_data';

import 'package:syncfusion_flutter_xlsio/xlsio.dart' as xlsio;

import '../../domain/entities/upp_index.dart';
import 'stock_excel_export.dart';

class UppIndexExport {
  static Future<Uint8List> build(List<UppIndexEntry> rows) async {
    final workbook = xlsio.Workbook();
    try {
      final sheet = workbook.worksheets[0]..name = 'UPP Index';
      const headers = ['Item Code', 'Item Name', 'Drug Code', 'Linked Codes'];
      const widths = [22.0, 64.0, 24.0, 18.0];
      for (var c = 0; c < headers.length; c++) {
        sheet.getRangeByIndex(1, c + 1)
          ..setText(headers[c])
          ..columnWidth = widths[c];
      }
      final header = sheet.getRangeByName('A1:D1');
      header.cellStyle
        ..bold = true
        ..fontColor = '#FFFFFF'
        ..backColor = '#16354A';
      header.rowHeight = 30;
      for (var i = 0; i < rows.length; i++) {
        final row = rows[i];
        sheet.getRangeByIndex(i + 2, 1).setText(row.itemCode);
        sheet.getRangeByIndex(i + 2, 2).setText(row.itemName);
        sheet.getRangeByIndex(i + 2, 3).setText(row.drugCode);
        sheet.getRangeByIndex(i + 2, 4).setNumber(row.linkedCodes.toDouble());
        if (i.isOdd) {
          sheet.getRangeByIndex(i + 2, 1, i + 2, 4).cellStyle.backColor =
              '#F2F8F8';
        }
        if (i % 500 == 0) await Future<void>.delayed(Duration.zero);
      }
      sheet.autoFilters.filterRange = sheet.getRangeByIndex(
        1,
        1,
        rows.length + 1,
        4,
      );
      sheet.getRangeByName('B2').freezePanes();
      return Uint8List.fromList(await workbook.save());
    } finally {
      workbook.dispose();
    }
  }

  static Future<void> download(List<UppIndexEntry> rows) async =>
      saveStockExcelBytes(await build(rows), 'UPP_Index.xlsx');
}
