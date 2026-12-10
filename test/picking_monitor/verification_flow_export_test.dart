import 'dart:convert';
import 'dart:io';
import 'package:archive/archive.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:xml/xml.dart';
import 'package:daily_order/presentation/store_dashboard/picking_monitor/picking_transfer_workbook.dart';
import 'package:daily_order/presentation/store_dashboard/picking_monitor/transfer_export_row.dart';

void main() {
  test(
    'end-to-end server exports produce exact ERP workbooks with final approved quantities',
    () {
      final folder = Directory('outputs/verification_full_flow_20261210');
      final result = jsonDecode(
        File('${folder.path}/database_result.json').readAsStringSync(),
      );
      expect(result['success'], true);
      final template = File(
        'assets/templates/TransferItemsPage.xlsx',
      ).readAsBytesSync();
      final original = ZipDecoder().decodeBytes(template, verify: true);
      final measurements = <String, Object>{};
      for (final category in ['Medicine', 'General', 'Both']) {
        final source =
            jsonDecode(File('${folder.path}/$category.json').readAsStringSync())
                as Map;
        final rows = (source['rows'] as List)
            .map(
              (x) => TransferExportRow.fromJson(Map<String, dynamic>.from(x)),
            )
            .toList();
        final timer = Stopwatch()..start();
        final bytes = PickingTransferWorkbook.encodeTemplate(template, rows);
        timer.stop();
        measurements[category] = {
          'encode_ms': timer.elapsedMicroseconds / 1000,
          'batch_rows': rows.length,
          'bytes': bytes.length,
        };
        File(
          '${folder.path}/Test Branch $category.xlsx',
        ).writeAsBytesSync(bytes);
        final saved = ZipDecoder().decodeBytes(bytes, verify: true);
        expect(
          saved.files.map((x) => x.name).toSet(),
          original.files.map((x) => x.name).toSet(),
        );
        for (final file in original.files.where(
          (x) => x.name != 'xl/worksheets/sheet1.xml',
        )) {
          expect(
            saved.findFile(file.name)!.content,
            file.content,
            reason: 'Preserve ${file.name}',
          );
        }
        final xml = XmlDocument.parse(
          utf8.decode(saved.findFile('xl/worksheets/sheet1.xml')!.content),
        );
        final sourceXml = XmlDocument.parse(
          utf8.decode(original.findFile('xl/worksheets/sheet1.xml')!.content),
        );
        final xmlRows = xml.findAllElements('row', namespaceUri: '*').toList();
        final templateHeader = sourceXml
            .findAllElements('row', namespaceUri: '*')
            .first;
        expect(xmlRows.first.toXmlString(), templateHeader.toXmlString());
        final dataRows = xmlRows
            .skip(1)
            .where(
              (row) => row
                  .findElements('c', namespaceUri: '*')
                  .any(
                    (cell) =>
                        (cell.getAttribute('r') ?? '').startsWith('A') &&
                        cell
                            .findElements('v', namespaceUri: '*')
                            .any((value) => value.innerText.isNotEmpty),
                  ),
            )
            .toList();
        expect(dataRows.length, rows.length);
        expect(
          dataRows
              .map((r) => r.findElements('c', namespaceUri: '*').length)
              .every((n) => n == 6),
          true,
        );
        final quantities = <String, num>{};
        final batchTotals = <String, num>{};
        for (final row in dataRows) {
          final cells = row.findElements('c', namespaceUri: '*').toList();
          String value(int col) => cells[col]
              .findElements('v', namespaceUri: '*')
              .map((e) => e.innerText)
              .join();
          final code = value(0), quantity = num.parse(value(1));
          expect(code, isNot('V2'));
          quantities[code] = quantity;
          batchTotals[code] = (batchTotals[code] ?? 0) + num.parse(value(5));
          expect(cells[1].getAttribute('t'), 'n');
          expect(cells[5].getAttribute('t'), 'n');
          if (value(4).isNotEmpty) expect(cells[4].getAttribute('t'), 'n');
        }
        expect(batchTotals, quantities);
        if (category != 'General') expect(quantities['V1'], 3);
        if (category != 'Medicine') expect(quantities['GENERAL'], 1);
      }
      // A representative bigger export exercises the same encoder without any
      // extra server reads, within the 4,000-product download limit.
      final large = [
        for (var i = 0; i < 4000; i++)
          TransferExportRow(
            itemCode: 'LOAD${i.toString().padLeft(5, '0')}',
            quantity: 1,
            description: 'Performance fixture $i',
            batchNo: '0001',
            expiryDate: DateTime.utc(2027, 1, 1),
            batchQty: 1,
          ),
      ];
      final timer = Stopwatch()..start();
      final bytes = PickingTransferWorkbook.encodeTemplate(template, large);
      timer.stop();
      measurements['4000_rows'] = {
        'encode_ms': timer.elapsedMicroseconds / 1000,
        'bytes': bytes.length,
      };
      File('${folder.path}/workbook_result.json').writeAsStringSync(
        const JsonEncoder.withIndent('  ').convert(measurements),
      );
      expect(timer.elapsed, lessThan(const Duration(seconds: 5)));
    },
    skip:
        !File(
          'outputs/verification_full_flow_20261210/database_result.json',
        ).existsSync()
        ? 'Run mobile_order_picking/test/verification_full_flow_db_test.py to create the isolated export fixtures first.'
        : false,
  );
}
