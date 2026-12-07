import 'dart:typed_data';

import 'stock_excel_report.dart';
import 'stock_excel_export_stub.dart'
    if (dart.library.html) 'stock_excel_export_web.dart'
    as platform;

Future<void> saveStockExcel(List<Map<String, dynamic>> rows, String fileName) =>
    platform.saveExcel(
      StockExcelReport(rows, fileName),
      StockExcelReport.fileName(fileName),
    );
Future<void> saveStockExcelBytes(Uint8List bytes, String fileName) =>
    platform.saveExcelBytes(bytes, StockExcelReport.fileName(fileName));
