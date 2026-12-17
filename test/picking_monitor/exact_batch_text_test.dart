import 'dart:convert';
import 'dart:io';
import 'package:archive/archive.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:xml/xml.dart';
import 'package:daily_order/presentation/store_dashboard/picking_monitor/picking_transfer_workbook.dart';
import 'package:daily_order/presentation/store_dashboard/picking_monitor/transfer_export_row.dart';

void main() {
  test('ERP workbook preserves exact outer and internal batch spaces', () {
    final template = File(
      'assets/templates/TransferItemsPage.xlsx',
    ).readAsBytesSync();
    final rows = ['55125 A ', '55125A', ' 000042  '].indexed
        .map(
          (e) => TransferExportRow(
            itemCode: 'TEST${e.$1}',
            quantity: 1,
            description: 'Test',
            batchNo: e.$2,
            expiryDate: DateTime.utc(2028, 12, 1),
            batchQty: 1,
          ),
        )
        .toList();
    final bytes = PickingTransferWorkbook.encodeTemplate(template, rows);
    final zip = ZipDecoder().decodeBytes(bytes, verify: true);
    final xml = XmlDocument.parse(
      utf8.decode(zip.findFile('xl/worksheets/sheet1.xml')!.content),
    );
    final cells = {
      for (final c in xml.descendants.whereType<XmlElement>().where(
        (e) => e.name.local == 'c',
      ))
        c.getAttribute('r'): c.innerText,
    };
    expect(cells['D2'], '55125 A ');
    expect(cells['D3'], '55125A');
    expect(cells['D4'], ' 000042  ');
    expect(cells['F2'], '1');
    expect(cells['F3'], '1');
    expect(cells['F4'], '1');
    Directory('outputs/exact_erp_batch_text').createSync(recursive: true);
    File('outputs/exact_erp_batch_text/workbook.xlsx').writeAsBytesSync(bytes);
  });
}
