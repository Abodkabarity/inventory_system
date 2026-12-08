import 'dart:convert';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:daily_order/core/utils/branch_near_expiry_excel.dart';
import 'package:daily_order/core/utils/store_branch_identity_registry.dart';
import 'package:daily_order/domain/entities/branch_near_expiry.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:xml/xml.dart';

BranchExpirySnapshot snapshot({
  num quantity = 2,
  String expiry = '2027-02-25',
}) => BranchExpirySnapshot(
  {
    'month': '2026-11-01',
    'revision': 4,
    'total': 2,
    'unresolved_duplicates': 1,
    'projects': [],
    'reviewed_keys': [],
  },
  [
    for (var i = 1; i <= 2; i++)
      BranchExpiryEntry({
        'id': 'entry-$i',
        'session_id': 'project-$i',
        'project_name': 'Project $i',
        'item_code': '00001',
        'item_name': 'Test product',
        'unit_type': 'BOX',
        'quantity': i == 1 ? quantity : 2,
        'expiry_date': expiry,
        'duplicate_key': 'duplicate',
      }),
  ],
);

Uint8List buildWorkbook(String branch, BranchExpirySnapshot value) =>
    BranchNearExpiryExcel.build(
      branch,
      value,
      currentMonth: DateTime(2026, 11),
    );
NearExpiryExcelPreview parseWorkbook(
  Uint8List bytes,
  String branch,
  BranchExpirySnapshot value, {
  List<BranchExpiryProduct> products = const [],
}) => BranchNearExpiryExcel.parse(
  bytes,
  branch,
  value,
  products: products,
  currentMonth: DateTime(2026, 11),
);

const worksheet = 'xl/worksheets/sheet1.xml';
String xmlFile(Archive zip, String path) =>
    utf8.decode(zip.findFile(path)!.content);

Uint8List edit(
  Uint8List bytes,
  Map<String, String> values, {
  int? removeRow,
  String? formula,
}) {
  final zip = ZipDecoder().decodeBytes(bytes);
  final sheet = XmlDocument.parse(xmlFile(zip, worksheet));
  for (final ref in values.keys) {
    if (sheet
        .findAllElements('c')
        .any((cell) => cell.getAttribute('r') == ref)) {
      continue;
    }
    final rowNumber = RegExp(r'[0-9]+$').firstMatch(ref)!.group(0)!;
    var row = sheet
        .findAllElements('row')
        .where((row) => row.getAttribute('r') == rowNumber)
        .firstOrNull;
    if (row == null) {
      row = XmlElement(XmlName.parts('row'), [
        XmlAttribute(XmlName.parts('r'), rowNumber),
      ]);
      sheet.findAllElements('sheetData').single.children.add(row);
    }
    row.children.add(
      XmlElement(XmlName.parts('c'), [XmlAttribute(XmlName.parts('r'), ref)]),
    );
  }
  for (final cell in sheet.findAllElements('c')) {
    final ref = cell.getAttribute('r');
    if (!values.containsKey(ref)) continue;
    cell.setAttribute('t', 'inlineStr');
    cell.children
      ..clear()
      ..add(
        XmlElement(XmlName.parts('is'), [], [
          XmlElement(XmlName.parts('t'), [], [XmlText(values[ref]!)]),
        ]),
      );
    if (ref == formula) {
      cell.children.add(XmlElement(XmlName.parts('f'), [], [XmlText('1+1')]));
    }
  }
  if (removeRow != null) {
    sheet
        .findAllElements('row')
        .singleWhere((row) => row.getAttribute('r') == '$removeRow')
        .remove();
  }
  final modified = Archive();
  for (final file in zip.files) {
    modified.addFile(
      file.name == worksheet
          ? ArchiveFile.string(worksheet, sheet.toXmlString())
          : file,
    );
  }
  return ZipEncoder().encodeBytes(modified);
}

void main() {
  const branch = 'Asharej Branch';

  test(
    'rejects out-of-window expiry by row but keeps saved historical months editable',
    () {
      final original = snapshot();
      final invalid = parseWorkbook(
        edit(buildWorkbook(branch, original), {'F6': 'October', 'G6': '2028'}),
        branch,
        original,
      );
      expect(invalid.changes, isEmpty);
      expect(invalid.issues.single.row, 6);
      expect(invalid.issues.single.column, 'Expiry Month / Year');
      expect(invalid.issues.single.message, contains('01/2027 to 08/2027'));
      final legacy = snapshot(expiry: '2023-02-25');
      final preserved = parseWorkbook(
        edit(buildWorkbook(branch, legacy), {'E6': '4'}),
        branch,
        legacy,
      );
      expect(preserved.issues, isEmpty);
      expect(preserved.changes.single.expiry, DateTime(2023, 2, 25));
    },
  );

  test(
    'dropdowns cover blank rows while the filter covers only saved records',
    () {
      StoreBranchIdentityRegistry.groups.value = {'ASHAREJ BRANCH': '71'};
      addTearDown(() => StoreBranchIdentityRegistry.groups.value = {});
      final original = snapshot();
      final bytes = buildWorkbook(branch, original);
      final zip = ZipDecoder().decodeBytes(bytes);
      final xml = XmlDocument.parse(xmlFile(zip, worksheet));
      final validations = xml.findAllElements('dataValidation').toList();
      expect(
        {
          for (final validation in validations)
            validation.getAttribute('sqref'): validation
                .findElements('formula1')
                .single
                .innerText,
        },
        {
          'F6:F1048576': r'$M$1:$M$8',
          'G6:G1048576': r'$N$1',
          'H6:H1048576': r'$O$1:$O$3',
        },
        reason: 'Excel requires valid local references for these drop-downs.',
      );
      expect(
        xml.findAllElements('autoFilter').single.getAttribute('ref'),
        'A5:L7',
      );
      expect(bytes.length, lessThan(50000));
      expect(
        xmlFile(zip, 'xl/sharedStrings.xml'),
        contains('71 Asharej Branch'),
      );
      final preview = parseWorkbook(bytes, branch, original);
      expect(preview.changes, isEmpty);
      expect(preview.issues, isEmpty);
    },
  );

  test(
    'imports quantity and expiry changes, and deletes only the marked copy',
    () {
      final original = snapshot();
      final bytes = buildWorkbook(branch, original);
      final preview = parseWorkbook(
        edit(bytes, {'E6': '3.5', 'F6': 'June', 'G6': '2027', 'H7': 'Delete'}),
        branch,
        original,
      );
      expect(preview.issues, isEmpty);
      expect(preview.changes.map((c) => c.entry.id), ['entry-1', 'entry-2']);
      expect(preview.changes.first.quantity, 3.5);
      expect(preview.changes.first.expiry, DateTime(2027, 6));
      expect(preview.changes.last.delete, true);
      final partial = parseWorkbook(
        edit(bytes, {'E6': '4'}, removeRow: 7),
        branch,
        original,
      );
      expect(partial.changes.single.expiry, DateTime(2027, 2, 25));
      expect(partial.issues, isEmpty);
    },
  );

  test('reports exact cells, wrong scope and stale entries', () {
    final original = snapshot();
    final bytes = buildWorkbook(branch, original);
    final preview = parseWorkbook(
      edit(bytes, {
        'E6': '2',
        'F6': 'Invalid',
        'G7': '0',
        'H7': 'Remove',
      }, formula: 'E6'),
      branch,
      original,
    );
    expect(preview.changes, isEmpty);
    expect(preview.issues.map((i) => (i.row, i.column)), [
      (6, 'Quantity'),
      (6, 'Expiry Month'),
      (7, 'Action'),
      (7, 'Expiry Year'),
    ]);
    expect(
      () => parseWorkbook(bytes, 'National', original),
      throwsFormatException,
    );
    final stale = parseWorkbook(bytes, branch, snapshot(quantity: 5));
    expect(
      stale.issues,
      isEmpty,
      reason:
          'An untouched row must not overwrite or block a newer server value.',
    );
    final conflict = parseWorkbook(
      edit(bytes, {'E6': '8'}),
      branch,
      snapshot(quantity: 5),
    );
    expect(conflict.issues.single.row, 6);
    expect(conflict.issues.single.message, contains('changed after export'));
    expect(conflict.issues.single.message, contains('5'));
  });

  test(
    'Add validates project, catalogue and unit and previews existing quantity',
    () {
      final current = snapshot();
      current.projects.add({
        'id': 'project-1',
        'name': 'Project 1',
        'status': 'draft',
      });
      final product = BranchExpiryProduct({
        'item_code': '00001',
        'item_name': 'Test product',
        'unit': 'BOX',
        'subunit': 'STRIP',
        'subunit_count': 3,
      });
      final bytes = buildWorkbook(branch, current);
      final added = edit(bytes, {
        'A8': 'Project 1',
        'C8': '00001',
        'D8': 'BOX',
        'E8': '3',
        'F8': 'February',
        'G8': '2027',
        'H8': 'Add',
      });
      final preview = parseWorkbook(
        added,
        branch,
        current,
        products: [product],
      );
      expect(preview.issues, isEmpty);
      expect(preview.changes.single.add, true);
      expect(preview.changes.single.existingQuantity, 2);
      expect(preview.changes.single.quantity, 3);
      final invalid = parseWorkbook(
        edit(added, {'D8': 'UNKNOWN'}),
        branch,
        current,
        products: [product],
      );
      expect(invalid.issues.single.column, 'Unit');
      final closed = snapshot();
      final closedPreview = parseWorkbook(
        added,
        branch,
        closed,
        products: [product],
      );
      expect(closedPreview.issues.single.column, 'Project');
    },
  );
}
