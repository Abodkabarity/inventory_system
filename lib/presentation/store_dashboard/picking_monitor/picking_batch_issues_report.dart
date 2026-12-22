import 'dart:typed_data';
import 'package:syncfusion_flutter_xlsio/xlsio.dart' as x;
import '../../../core/utils/store_branch_identity_registry.dart';
import 'picking_report_style.dart';

Uint8List buildPickingBatchIssuesReport({
  required String orderDate,
  required List<Map<String, dynamic>> rows,
}) {
  final book = x.Workbook();
  try {
    final sheet = book.worksheets[0]..name = 'Batch issues';
    const titles = [
      'Order date',
      'Branch',
      'Section',
      'Item code',
      'Product',
      'Batch',
      'Batch Qty',
      'Order Qty',
      'Prepared Qty',
      'Prepared by',
      'Status',
    ];
    for (var i = 0; i < titles.length; i++) {
      sheet.getRangeByIndex(1, i + 1).setText(titles[i]);
    }
    styleReportHeader(sheet.getRangeByName('A1:K1'));
    sheet.getRangeByName('A1:K1').rowHeight = 30;
    final sorted = [...rows]
      ..sort((a, b) {
        for (final key in ['branch', 'category', 'item_code', 'batch_no']) {
          final comparison = '${a[key]}'.compareTo('${b[key]}');
          if (comparison != 0) return comparison;
        }
        return 0;
      });
    for (var i = 0; i < sorted.length; i++) {
      final item = sorted[i];
      final values = <Object>[
        orderDate,
        StoreBranchIdentityRegistry.displayName('${item['branch']}'),
        '${item['category']}',
        '${item['item_code']}',
        '${item['description']}',
        '${item['batch_no']}',
        item['batch_qty'] as num,
        item['expected_qty'] as num,
        item['qty'] as num,
        '${item['prepared_by'] ?? ''}',
        'Batch not found',
      ];
      final row = i + 2;
      final range = sheet.getRangeByIndex(row, 1, row, titles.length);
      styleReportCells(range);
      range.rowHeight = 34;
      if (i.isOdd) range.cellStyle.backColor = '#F1F3FA';
      for (var col = 0; col < values.length; col++) {
        final value = values[col];
        final cell = sheet.getRangeByIndex(row, col + 1);
        if (value is num) {
          cell.setNumber(value.toDouble());
        } else {
          cell.setText(value.toString());
        }
      }
      final status = sheet.getRangeByIndex(row, 11);
      status.cellStyle.backColor = '#FFF2DE';
      status.cellStyle.fontColor = '#854D0E';
      status.cellStyle.bold = true;
    }
    sheet.getRangeByIndex(1, 1, rows.length + 1, 11).columnWidth = 20;
    sheet.getRangeByIndex(1, 2, rows.length + 1, 2).columnWidth = 32;
    sheet.getRangeByIndex(1, 5, rows.length + 1, 5).columnWidth = 52;
    sheet.getRangeByIndex(1, 11, rows.length + 1, 11).columnWidth = 24;
    sheet.autoFilters.filterRange = sheet.getRangeByIndex(
      1,
      1,
      rows.length + 1,
      titles.length,
    );
    sheet.getRangeByName('A2').freezePanes();
    return Uint8List.fromList(book.saveAsStream());
  } finally {
    book.dispose();
  }
}
