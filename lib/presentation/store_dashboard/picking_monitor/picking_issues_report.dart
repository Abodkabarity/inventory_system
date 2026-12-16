import 'dart:typed_data';
import 'package:syncfusion_flutter_xlsio/xlsio.dart' as x;
import '../../../core/utils/store_branch_identity_registry.dart';
import 'picking_report_style.dart';

Uint8List buildPickingIssuesReport({
  required String orderDate,
  required List<Map<String, dynamic>> rows,
}) {
  final book = x.Workbook();
  try {
    final sheet = book.worksheets[0]..name = 'Preparation issues';
    const titles = [
      'Order date',
      'Branch',
      'Section',
      'Item code',
      'Product',
      'Status',
      'Order Qty',
      'Prepared Qty',
      'Short Qty',
      'Prepared by',
      'Order changed',
      'Note',
    ];
    sheet.getRangeByName('A1:L1').merge();
    sheet.getRangeByName('A1').setText('Preparation issues report');
    styleReportHeader(sheet.getRangeByName('A1:L1'));
    sheet.getRangeByName('A1').cellStyle.fontSize = 16;
    sheet.getRangeByName('A1:L1').rowHeight = 32;
    sheet.getRangeByName('A2:L2').merge();
    sheet
        .getRangeByName('A2')
        .setText(
          'Order date: $orderDate | ${rows.length} products with preparation issues',
        );
    sheet.getRangeByName('A3:L3').merge();
    sheet
        .getRangeByName('A3')
        .setText(
          'Uploaded server results only. Not found / Partially prepared / Barcode unreadable. Device-only work is not included.',
        );
    for (var i = 0; i < titles.length; i++) {
      sheet.getRangeByIndex(5, i + 1).setText(titles[i]);
    }
    styleReportHeader(sheet.getRangeByName('A5:L5'));
    sheet.getRangeByName('A5:L5').rowHeight = 30;
    final sorted = [...rows]
      ..sort((a, b) {
        for (final key in [
          'branch',
          'category',
          'issue',
          'description',
          'item_code',
        ]) {
          final order = '${a[key]}'.compareTo('${b[key]}');
          if (order != 0) return order;
        }
        return 0;
      });
    for (var i = 0; i < sorted.length; i++) {
      final item = sorted[i];
      final expected = item['expected_qty'] as num;
      final qty = item['qty'] as num;
      final values = <Object>[
        orderDate,
        StoreBranchIdentityRegistry.displayName('${item['branch']}'),
        '${item['category']}',
        '${item['item_code']}',
        '${item['description']}',
        '${item['issue']}',
        expected,
        qty,
        (expected - qty).clamp(0, expected),
        '${item['prepared_by'] ?? ''}',
        item['source_changed'] == true ? 'Yes - review' : 'No',
        '',
      ];
      final row = i + 6;
      final range = sheet.getRangeByIndex(row, 1, row, titles.length);
      styleReportCells(range);
      if (i.isOdd) range.cellStyle.backColor = '#F1F3FA';
      range.rowHeight = 34;
      for (var col = 0; col < values.length; col++) {
        final cell = sheet.getRangeByIndex(row, col + 1);
        final value = values[col];
        if (value is num) {
          cell.setNumber(value.toDouble());
        } else {
          cell.setText(value.toString());
        }
      }
      styleReportStatus(sheet.getRangeByIndex(row, 6), '${item['issue']}');
      if (item['source_changed'] == true) {
        styleReportStatus(sheet.getRangeByIndex(row, 11), 'Review required');
      }
    }
    sheet.getRangeByIndex(1, 1, rows.length + 6, 12).columnWidth = 20;
    sheet.getRangeByIndex(1, 2, rows.length + 6, 2).columnWidth = 32;
    sheet.getRangeByIndex(1, 5, rows.length + 6, 5).columnWidth = 52;
    sheet.getRangeByIndex(1, 6, rows.length + 6, 6).columnWidth = 25;
    sheet.getRangeByIndex(1, 12, rows.length + 6, 12).columnWidth = 45;
    sheet.autoFilters.filterRange = sheet.getRangeByIndex(
      5,
      1,
      rows.isEmpty ? 5 : rows.length + 5,
      titles.length,
    );
    sheet.getRangeByName('A6').freezePanes();
    return Uint8List.fromList(book.saveAsStream());
  } finally {
    book.dispose();
  }
}
