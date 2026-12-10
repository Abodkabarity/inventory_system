import 'dart:convert';
import 'dart:io';
import 'package:archive/archive.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:xml/xml.dart';
import 'package:mobile_order_picking/data/transfer_excel_exporter.dart';
import 'package:mobile_order_picking/domain/transfer_export.dart';
import 'package:mobile_order_picking/domain/entities.dart';
import 'package:mobile_order_picking/core/store_branch_identity_registry.dart';

TransferExportRow row(
  String code,
  String batch,
  num total,
  num qty, {
  DateTime? expiry,
}) => TransferExportRow(
  itemCode: code,
  quantity: total,
  description: '=A1 & <اسم المنتج>',
  batchNo: batch,
  expiryDate: expiry,
  batchQty: qty,
);

void main() {
  final template = File('assets/TransferItemsPage.xlsx').readAsBytesSync();
  test(
    'exact template parts, headers and typed cells; split Qty and blank batch',
    () {
      final bytes = TransferExcelExporter.encodeTemplate(template, [
        row('00001', '001', 7, 3, expiry: DateTime.utc(2027, 1, 31)),
        row('00001', '002', 7, 4, expiry: DateTime.utc(2027, 6, 30)),
        row('16-01-00002', '', 2.5, 2.5),
      ]);
      final original = ZipDecoder().decodeBytes(template),
          generated = ZipDecoder().decodeBytes(bytes, verify: true);
      expect(
        generated.files.map((f) => f.name),
        original.files.map((f) => f.name),
      );
      for (final part in original.files.where(
        (f) => f.name != 'xl/worksheets/sheet1.xml',
      )) {
        expect(
          generated.findFile(part.name)!.content,
          part.content,
          reason: part.name,
        );
      }
      final sheet = XmlDocument.parse(
        utf8.decode(generated.findFile('xl/worksheets/sheet1.xml')!.content),
      );
      final oldSheet = XmlDocument.parse(
        utf8.decode(original.findFile('xl/worksheets/sheet1.xml')!.content),
      );
      final rows = sheet.descendants
          .whereType<XmlElement>()
          .where((e) => e.name.local == 'row')
          .toList();
      expect(
        rows.first.toXmlString(),
        oldSheet.descendants
            .whereType<XmlElement>()
            .firstWhere((e) => e.name.local == 'row')
            .toXmlString(),
      );
      expect(rows.length, 1000);
      final cells = {
        for (final c in sheet.descendants.whereType<XmlElement>().where(
          (e) => e.name.local == 'c',
        ))
          c.getAttribute('r')!: c,
      };
      expect(cells['A2']!.innerText, '00001');
      expect(cells['A2']!.getAttribute('t'), 'str');
      expect(cells['B2']!.innerText, '7');
      expect(cells['B3']!.innerText, '7');
      expect(cells['B2']!.getAttribute('t'), 'n');
      expect(cells['F2']!.innerText, '3');
      expect(cells['D2']!.innerText, '001');
      expect(cells['D2']!.getAttribute('t'), 'str');
      expect(cells['E2']!.getAttribute('s'), '8');
      expect(cells['E2']!.getAttribute('t'), 'n');
      expect(
        cells['E2']!.innerText,
        DateTime.utc(
          2027,
          1,
          31,
        ).difference(DateTime.utc(1899, 12, 30)).inDays.toString(),
      );
      expect(cells['D4']!.innerText, '');
      expect(cells['E4']!.innerText, '');
      expect(cells['B4']!.innerText, '2.5');
      expect(cells['A4']!.innerText, '16-01-00002');
      expect(cells['C2']!.innerText, '=A1 & <اسم المنتج>');
      expect(
        sheet.descendants.whereType<XmlElement>().where(
          (e) => e.name.local == 'f',
        ),
        isEmpty,
      );
      expect(
        cells.keys
            .where((k) => int.parse(k.substring(1)) > 4)
            .any((k) => cells[k]!.innerText.isNotEmpty),
        isFalse,
      );
      final output = File('build/transfer_export_fixture.xlsx')
        ..parent.createSync(recursive: true);
      output.writeAsBytesSync(bytes);
    },
  );
  test(
    'invalid batch totals, duplicated rows and zero Qty fail before saving',
    () {
      for (final rows in <List<TransferExportRow>>[
        [],
        [row('X', 'B', 5, 3)],
        [row('X', 'B', 5, 3), row('X', 'B', 5, 2)],
        [row('X', 'B', 0, 0)],
        [row('X', 'B', double.nan, 1)],
        [row('X', 'B', 5, 3), row('X', 'C', 6, 2)],
      ]) {
        expect(
          () => TransferExcelExporter.encodeTemplate(template, rows),
          throwsFormatException,
        );
      }
    },
  );
  test('does not truncate an export exceeding original 1000 rows', () {
    final bytes = TransferExcelExporter.encodeTemplate(template, [
      for (var i = 0; i < 1100; i++) row('SKU$i', '', 1, 1),
    ]);
    final doc = XmlDocument.parse(
      utf8.decode(
        ZipDecoder()
            .decodeBytes(bytes)
            .findFile('xl/worksheets/sheet1.xml')!
            .content,
      ),
    );
    expect(
      doc.descendants
          .whereType<XmlElement>()
          .where((e) => e.name.local == 'row')
          .length,
      1101,
    );
    expect(
      doc.descendants
          .whereType<XmlElement>()
          .firstWhere((e) => e.getAttribute('r') == 'A1101')
          .innerText,
      'SKU1099',
    );
  });
  test(
    'file name uses authoritative group 71 exactly once and keeps sections separate',
    () {
      StoreBranchIdentityRegistry.groups.value = {'BRANCH': '71'};
      expect(
        TransferExcelExporter.fileName('Branch', PickCategory.medicine),
        '71 Branch Medicine.xlsx',
      );
      expect(
        TransferExcelExporter.fileName('71 Branch', PickCategory.general),
        '71 Branch General.xlsx',
      );
      expect(
        TransferExcelExporter.fileName('Other', PickCategory.general),
        'Other General.xlsx',
      );
      StoreBranchIdentityRegistry.groups.value = {};
    },
  );
  test(
    'invalid expiry rejects normalized dates instead of exporting guessed dates',
    () {
      expect(
        () => TransferExportRow.fromJson({'expiry_date': '2026-02-31'}),
        throwsFormatException,
      );
    },
  );
}
