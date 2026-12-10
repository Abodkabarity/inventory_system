import 'dart:convert';
import 'package:archive/archive.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:xml/xml.dart';
import '../core/store_branch_identity_registry.dart';
import '../domain/entities.dart';
import '../domain/transfer_export.dart';

/// Patches only data rows in the supplied ERP workbook. All other ZIP parts,
/// including headers, sheets, styles, widths and date formats, remain verbatim.
class TransferExcelExporter {
  static String fileName(String branch, PickCategory category) {
    final name = StoreBranchIdentityRegistry.displayName(branch)
        .replaceAll(RegExp(r'[<>:"/\\|?*\x00-\x1f]'), '_')
        .replaceAll(RegExp(r'[. ]+$'), '')
        .trim();
    return '${name.isEmpty ? 'Branch' : name} ${category.label}.xlsx';
  }

  Future<Uint8List> build(List<TransferExportRow> rows) async {
    final template = await rootBundle.load('assets/TransferItemsPage.xlsx');
    return compute(_encode, (template.buffer.asUint8List(), rows));
  }

  Future<bool> save(Uint8List bytes, String name) async {
    final path = await FilePicker.saveFile(
      dialogTitle: 'Save Excel',
      fileName: name,
      bytes: bytes,
      mimeType:
          'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet',
    );
    return path != null;
  }

  static Uint8List _encode((Uint8List, List<TransferExportRow>) input) =>
      encodeTemplate(input.$1, input.$2);

  @visibleForTesting
  static Uint8List encodeTemplate(
    Uint8List template,
    List<TransferExportRow> rows,
  ) {
    if (rows.isEmpty) {
      throw const FormatException('No positive prepared Qty to export.');
    }
    if (rows.length > 1048575) {
      throw const FormatException('Too many batch rows.');
    }
    final totals = <String, num>{}, quantities = <String, num>{};
    final batches = <(String, String)>{};
    for (final row in rows) {
      if (row.itemCode.trim().isEmpty ||
          !row.quantity.isFinite ||
          !row.batchQty.isFinite ||
          row.quantity <= 0 ||
          row.batchQty <= 0 ||
          row.batchQty > row.quantity ||
          [row.itemCode, row.description, row.batchNo].any(
            (v) =>
                v.length > 32767 ||
                RegExp(r'[\x00-\x08\x0b\x0c\x0e-\x1f]').hasMatch(v),
          ) ||
          (row.expiryDate != null && row.expiryDate!.year < 1900) ||
          !batches.add((row.itemCode, row.batchNo)) ||
          (quantities.containsKey(row.itemCode) &&
              quantities[row.itemCode] != row.quantity)) {
        throw const FormatException('Prepared Qty or batch data is invalid.');
      }
      quantities[row.itemCode] = row.quantity;
      totals.update(
        row.itemCode,
        (v) => v + row.batchQty,
        ifAbsent: () => row.batchQty,
      );
    }
    for (final code in totals.keys) {
      if ((totals[code]! - quantities[code]!).abs() > 1e-9) {
        throw const FormatException('Batch Qty does not match prepared Qty.');
      }
    }
    final zip = ZipDecoder().decodeBytes(template, verify: true);
    final sheetFile = zip.findFile('xl/worksheets/sheet1.xml')!;
    final sheet = utf8.decode(sheetFile.content);
    final start = sheet.indexOf('<x:sheetData>') + '<x:sheetData>'.length;
    final end = sheet.indexOf('</x:sheetData>');
    final headerEnd = sheet.indexOf('</x:row>', start) + '</x:row>'.length;
    if (start < 13 || end < start || headerEnd < start) {
      throw const FormatException('ERP template is unavailable.');
    }
    final data = StringBuffer(sheet.substring(start, headerEnd));
    String cell(
      String col,
      int row,
      String? value, {
      int? style,
      bool number = false,
    }) {
      final node = XmlElement(
        XmlName.parts('c', prefix: 'x'),
        [
          XmlAttribute(XmlName.parts('r'), '$col$row'),
          if (style != null) XmlAttribute(XmlName.parts('s'), '$style'),
          if (value != null)
            XmlAttribute(XmlName.parts('t'), number ? 'n' : 'str'),
        ],
        [
          if (value != null)
            XmlElement(XmlName.parts('v', prefix: 'x'), [], [XmlText(value)]),
        ],
      );
      return node.toXmlString();
    }

    int index = 2;
    for (final row in rows) {
      final date = row.expiryDate;
      final serial = date == null
          ? null
          : DateTime.utc(
              date.year,
              date.month,
              date.day,
            ).difference(DateTime.utc(1899, 12, 30)).inDays.toString();
      data.write('<x:row r="$index">');
      data.write(cell('A', index, row.itemCode, style: 7));
      data.write(cell('B', index, '${row.quantity}', style: 9, number: true));
      data.write(cell('C', index, row.description));
      data.write(
        cell('D', index, row.batchNo.isEmpty ? null : row.batchNo, style: 7),
      );
      data.write(cell('E', index, serial, style: 8, number: true));
      data.write(cell('F', index, '${row.batchQty}', style: 9, number: true));
      data.write('</x:row>');
      index++;
    }
    // The original template reserves formatted batch cells through row 1000.
    for (; index <= 1000; index++) {
      data.write(
        '<x:row r="$index">${cell('D', index, null, style: 7)}'
        '${cell('E', index, null, style: 8)}${cell('F', index, null, style: 9)}</x:row>',
      );
    }
    final changed = utf8.encode(
      '${sheet.substring(0, start)}$data${sheet.substring(end)}',
    );
    final output = Archive();
    for (final entry in zip.files) {
      output.addFile(
        entry.name == sheetFile.name
            ? ArchiveFile.bytes(entry.name, changed)
            : entry,
      );
    }
    return Uint8List.fromList(ZipEncoder().encode(output));
  }
}
