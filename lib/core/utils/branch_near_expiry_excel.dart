import 'dart:convert';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:crypto/crypto.dart';
import 'package:intl/intl.dart';
import 'package:syncfusion_flutter_xlsio/xlsio.dart' as xlsio;
import 'package:xml/xml.dart';

import '../../domain/entities/branch_near_expiry.dart';
import '../config/data_batch_config.dart';
import 'store_branch_identity_registry.dart';

typedef NearExpiryExcelIssue = ({int row, String column, String message});
typedef NearExpiryExcelChange = ({
  int row,
  BranchExpiryEntry entry,
  bool delete,
  num quantity,
  DateTime expiry,
  bool add,
  num existingQuantity,
});

class NearExpiryExcelPreview {
  final List<NearExpiryExcelChange> changes;
  final List<NearExpiryExcelIssue> issues;
  const NearExpiryExcelPreview(this.changes, this.issues);
}

class BranchNearExpiryExcel {
  static const maxChanges = DataBatchConfig.batchSize;
  static const _sheetName = 'Near Expiry';
  static const _firstRow = 6;
  static const _lastExcelRow = 1048576;
  static const _headers = [
    'Project',
    'Product',
    'Item Code',
    'Unit',
    'Quantity',
    'Expiry Month',
    'Expiry Year',
    'Action',
    'Status',
    '_ENTRY_ID',
    '_ROW_VERSION',
    '_ORIGINAL_VALUES',
  ];
  static const _months = [
    'January',
    'February',
    'March',
    'April',
    'May',
    'June',
    'July',
    'August',
    'September',
    'October',
    'November',
    'December',
  ];
  static const _version = 'Near Expiry Excel v1';
  static final _format = DateFormat('yyyy-MM-dd');

  static String date(DateTime value) => _format.format(value);
  static String _hash(List<Object?> parts) =>
      sha256.convert(utf8.encode(jsonEncode(parts))).toString();
  static String _scope(String branch, BranchExpirySnapshot s) =>
      _hash([_version, branch, date(s.month)]);
  static String _rowVersion(BranchExpiryEntry e) => _hash([
    e.id,
    e.sessionId,
    e.itemCode,
    e.unit,
    e.quantity.toString(),
    date(e.expiry),
    e.data['updated_at'],
  ]);

  static BranchExpiryDatePolicy _datePolicy(
    BranchExpirySnapshot snapshot,
    DateTime? currentMonth,
  ) => BranchExpiryDatePolicy(
    currentMonth ?? DateTime.now().toUtc().add(const Duration(hours: 4)),
    snapshot.entries,
  );

  static Uint8List build(
    String branch,
    BranchExpirySnapshot s, {
    DateTime? currentMonth,
  }) {
    final policy = _datePolicy(s, currentMonth);
    final book = xlsio.Workbook();
    try {
      final sheet = book.worksheets[0]..name = _sheetName;
      sheet.showGridlines = false;
      sheet.getRangeByName('A1').setText('Near Expiry Excel edits');
      sheet.getRangeByName('A1').cellStyle
        ..bold = true
        ..fontSize = 14;
      sheet
          .getRangeByName('A2')
          .setText(
            '${StoreBranchIdentityRegistry.exportValue('Branch', branch)}'
            '  •  ${DateFormat('MMMM yyyy', 'en').format(s.month)}',
          );
      sheet
          .getRangeByName('A3')
          .setText(
            'Edit Quantity or expiry. ${policy.guidance} Choose Delete in Action to remove a row.',
          );
      sheet
          .getRangeByName('A4')
          .setText(
            'For duplicates, keep the row you need and mark the extra rows Delete. '
            'For new rows, enter Project, Item Code, Unit, Quantity and expiry, then choose Add in Action.',
          );
      sheet.getRangeByName('J1').setText(_version);
      sheet.getRangeByName('J2').setText(_scope(branch, s));
      const widths = <double>[28, 53, 17, 12, 14, 18, 15, 14, 20, 12, 12, 12];
      for (var i = 0; i < _headers.length; i++) {
        sheet.getRangeByIndex(1, i + 1).columnWidth = widths[i];
        sheet.getRangeByIndex(5, i + 1)
          ..setText(_headers[i])
          ..cellStyle.backColor = '#122D40'
          ..cellStyle.fontColor = '#FFFFFF'
          ..cellStyle.bold = true;
      }
      sheet.getRangeByName('A5').rowHeight = 23;
      final groups = s.groups;
      final entries = groups.expand((group) => group.entries).toList();
      final duplicates = {
        for (final group in groups)
          if (group.duplicate) group.key,
      };
      for (final (index, entry) in entries.indexed) {
        final values = <Object>[
          entry.projectName,
          entry.itemName,
          entry.itemCode,
          entry.unit,
          entry.quantity,
          _months[entry.expiry.month - 1],
          entry.expiry.year,
          'Keep',
          duplicates.contains(entry.duplicateKey) ? 'Duplicate group' : '',
          entry.id,
          _rowVersion(entry),
          jsonEncode(entry.data),
        ];
        for (final (column, value) in values.indexed) {
          final cell = sheet.getRangeByIndex(index + _firstRow, column + 1);
          if (value is num) {
            cell.setNumber(value.toDouble());
          } else {
            cell.setText(value as String);
          }
        }
      }
      if (entries.isNotEmpty) {
        final last = entries.length + _firstRow - 1;
        sheet.getRangeByIndex(_firstRow, 5, last, 8).cellStyle.backColor =
            '#FFF4D7';
        sheet.autoFilters.filterRange = sheet.getRangeByIndex(
          5,
          1,
          last,
          _headers.length,
        );
        final years = {
          ...policy.generated.map((m) => m.year),
          ...entries.map((e) => e.expiry.year),
        }.toList()..sort();
        final monthNumbers = {
          ...policy.generated.map((m) => m.month),
          ...entries.map((e) => e.expiry.month),
        }.toList()..sort();
        final monthNames = monthNumbers.map((m) => _months[m - 1]).toList();
        for (final (index, month) in monthNames.indexed) {
          sheet.getRangeByIndex(index + 1, 13).setText(month);
        }
        for (final (index, year) in years.indexed) {
          sheet.getRangeByIndex(index + 1, 14).setNumber(year.toDouble());
        }
        sheet.getRangeByName('O1').setText('Keep');
        sheet.getRangeByName('O2').setText('Delete');
        sheet.getRangeByName('O3').setText('Add');
        for (final (column, count) in [
          (6, monthNames.length),
          (7, years.length),
          (8, 3),
        ]) {
          // Keep the choices available below the exported records without
          // including blank rows in the filter or formatting them as records.
          sheet
              .getRangeByIndex(_firstRow, column, _lastExcelRow, column)
              .dataValidation
            ..dataRange = sheet.getRangeByIndex(
              1,
              column + 7,
              count,
              column + 7,
            )
            ..showErrorBox = true
            ..errorBoxTitle = 'Choose a value'
            ..errorBoxText = 'Select a value from the drop-down list.';
        }
      }
      sheet.getRangeByName('A6').freezePanes();
      for (final column in [10, 11, 12, 13, 14, 15]) {
        sheet.getRangeByIndex(1, column).columnWidth = 12;
        sheet.columns[column]!.isHidden = true;
      }
      final bytes = Uint8List.fromList(book.saveAsStream());
      return entries.isEmpty ? bytes : _useLocalValidationRanges(bytes);
    } finally {
      book.dispose();
    }
  }

  static Uint8List _useLocalValidationRanges(Uint8List bytes) {
    // XlsIO prefixes list ranges with the worksheet name, even for cells
    // on the same sheet. Excel repairs the resulting validation rules.
    const path = 'xl/worksheets/sheet1.xml';
    final archive = ZipDecoder().decodeBytes(bytes);
    final sheet = _xml(archive.findFile(path)!);
    for (final rule in _elements(sheet, 'dataValidation')) {
      if (rule.getAttribute('type') != 'list') continue;
      final formula = _elements(rule, 'formula1').single;
      final source = formula.innerText;
      for (final prefix in ["'$_sheetName'!", '$_sheetName!']) {
        if (!source.startsWith(prefix)) continue;
        formula.children
          ..clear()
          ..add(XmlText(source.substring(prefix.length)));
        break;
      }
    }
    // New item codes must keep leading zeros when typed into a blank row.
    // A column default avoids materializing a million styled blank cells.
    const stylesPath = 'xl/styles.xml';
    final styles = _xml(archive.findFile(stylesPath)!);
    final formats = _elements(styles, 'cellXfs').single;
    final textStyleIndex = formats.childElements.length;
    final textStyle = formats.childElements.first.copy()
      ..setAttribute('numFmtId', '49')
      ..setAttribute('applyNumberFormat', '1');
    formats.children.add(textStyle);
    formats.setAttribute('count', '${textStyleIndex + 1}');
    _elements(sheet, 'col')
        .singleWhere(
          (column) =>
              column.getAttribute('min') == '3' &&
              column.getAttribute('max') == '3',
        )
        .setAttribute('style', '$textStyleIndex');
    archive.addFile(ArchiveFile.string(stylesPath, styles.toXmlString()));
    archive.addFile(ArchiveFile.string(path, sheet.toXmlString()));
    return ZipEncoder().encodeBytes(archive);
  }

  static NearExpiryExcelPreview parse(
    Uint8List bytes,
    String branch,
    BranchExpirySnapshot snapshot, {
    List<BranchExpiryProduct> products = const [],
    DateTime? currentMonth,
  }) {
    if (bytes.length > 15 * 1024 * 1024) {
      throw const FormatException('Choose an Excel file smaller than 15 MB.');
    }
    try {
      final zip = ZipDecoder().decodeBytes(bytes);
      if (zip.files.fold<int>(0, (sum, file) => sum + file.size) >
          50 * 1024 * 1024) {
        throw const FormatException('This Excel workbook is too large.');
      }
      final shared = zip.findFile('xl/sharedStrings.xml');
      final strings = shared == null
          ? <String>[]
          : _elements(_xml(shared), 'si').map(_richText).toList();
      for (final file in zip.files.where(
        (f) => RegExp(r'^xl/worksheets/sheet[0-9]+\.xml$').hasMatch(f.name),
      )) {
        final rows = _elements(_xml(file), 'row').iterator;
        if (!rows.moveNext() || rows.current.getAttribute('r') != '1') continue;
        if (_cells(rows.current, strings)['J']?.value != _version) continue;
        final sheetRows = <int, Map<String, ({String value, bool formula})>>{};
        while (rows.moveNext()) {
          final row = int.parse(rows.current.getAttribute('r')!);
          sheetRows[row] = _cells(rows.current, strings);
        }
        if (sheetRows[2]?['J']?.value != _scope(branch, snapshot)) {
          throw const FormatException(
            'This file belongs to another branch or review month. Export a new file from this page.',
          );
        }
        for (final (index, header) in _headers.indexed) {
          if (index == 11 && sheetRows[5]?['L'] == null) continue;
          final column = String.fromCharCode(65 + index);
          if (sheetRows[5]?[column]?.value != header) {
            throw FormatException(
              'Row 5, column $column should be "$header". Export a new file and keep the column headings.',
            );
          }
        }
        return _preview(
          sheetRows,
          snapshot,
          products,
          _datePolicy(snapshot, currentMonth),
        );
      }
      throw const FormatException(
        'This is not a Near Expiry edit workbook. Use Download edit workbook on the Near Expiry page.',
      );
    } on FormatException catch (error) {
      if (error.source == null) rethrow;
      throw const FormatException(
        'Could not read this workbook. Open it in Excel, save it as .xlsx, and try again.',
      );
    } catch (_) {
      throw const FormatException(
        'Could not read this workbook. Open it in Excel, save it as .xlsx, and try again.',
      );
    }
  }

  static NearExpiryExcelPreview _preview(
    Map<int, Map<String, ({String value, bool formula})>> rows,
    BranchExpirySnapshot snapshot,
    List<BranchExpiryProduct> products,
    BranchExpiryDatePolicy datePolicy,
  ) {
    final entries = {for (final entry in snapshot.entries) entry.id: entry};
    final changes = <NearExpiryExcelChange>[];
    final issues = <NearExpiryExcelIssue>[];
    final seen = <String, int>{};
    for (final row in rows.keys.where((row) => row >= _firstRow)) {
      final cells = rows[row]!;
      if (cells.values.every((c) => c.value.isEmpty && !c.formula)) continue;
      String value(String column) => cells[column]?.value ?? '';
      void issue(String column, String message) =>
          issues.add((row: row, column: column, message: message));
      if (cells.entries.any(
        (cell) =>
            const ['A', 'B', 'C', 'D', 'J', 'K', 'L'].contains(cell.key) &&
            cell.value.formula,
      )) {
        issue(
          'Entry',
          'Enter product and project details as values. Remove formulas from this row.',
        );
        continue;
      }
      final id = value('J');
      final add = value('H').toLowerCase() == 'add';
      final current = entries[id];
      BranchExpiryEntry? original;
      if (!add && value('L').isNotEmpty) {
        try {
          original = BranchExpiryEntry(
            Map<String, dynamic>.from(jsonDecode(value('L')) as Map),
          );
          if (original.id != id || _rowVersion(original) != value('K')) {
            throw const FormatException();
          }
        } catch (_) {
          issue(
            'Entry',
            'The original row details are damaged. Download a fresh workbook.',
          );
          continue;
        }
      }
      var entry = original ?? current;
      if (add) {
        final projects = snapshot.projects
            .where(
              (p) =>
                  ('${p['name']}'.trim() == value('A') ||
                      '${p['id']}' == value('A')) &&
                  const ['draft', 'imported'].contains(p['status']),
            )
            .toList();
        final product = products.where((p) => p.code == value('C')).firstOrNull;
        if (projects.length != 1) {
          issue(
            'Project',
            'Enter the exact name of one open project for this month.',
          );
        }
        if (product == null) {
          issue(
            'Item Code',
            'Enter a valid active item code. Keep leading zeros.',
          );
        }
        final unit = product?.units
            .where((u) => u.toLowerCase() == value('D').toLowerCase())
            .firstOrNull;
        if (product != null && unit == null) {
          issue(
            'Unit',
            'Choose a valid unit for this product. Available units are ${product.units.join(', ')}.',
          );
        }
        if (projects.length != 1 || product == null || unit == null) continue;
        entry = BranchExpiryEntry({
          'id': '',
          'session_id': projects.single['id'],
          'project_name': projects.single['name'],
          'item_code': product.code,
          'item_name': product.name,
          'unit_type': unit,
          'quantity': 0,
          'expiry_date': date(snapshot.month),
          'barcode': product.barcodes.firstOrNull,
          'duplicate_key': '',
        });
      }
      if (entry == null) {
        issue(
          'Entry',
          id.isEmpty
              ? 'This row was not in the export. Add new records in Start Near Check, or download a fresh workbook to edit saved records.'
              : 'This entry is no longer available in this month. Download a fresh workbook.',
        );
        continue;
      }
      final first = add ? null : seen[id];
      if (first != null) {
        issue(
          'Entry',
          'This entry also appears on row $first. Keep only one copy of this Excel row.',
        );
        continue;
      }
      if (!add) seen[id] = row;
      final before = issues.length;
      for (final (column, expected)
          in add
              ? <(String, String)>[]
              : [
                  ('A', entry.projectName),
                  ('B', entry.itemName),
                  ('C', entry.itemCode),
                  ('D', entry.unit),
                ]) {
        if (value(column) != expected.trim() ||
            cells[column]?.formula == true) {
          issue(
            _headers[column.codeUnitAt(0) - 65],
            'This value identifies the original entry. Restore it from the exported file.',
          );
        }
      }
      final action = value('H').toLowerCase();
      if (cells['H']?.formula == true ||
          !['', 'keep', 'delete', 'add'].contains(action)) {
        issue('Action', 'Choose Keep, Delete or Add from the drop-down list.');
      }
      final delete = action == 'delete';
      final qty = double.tryParse(value('E'));
      final monthText = value('F').toLowerCase();
      final month = _months.indexWhere((m) => m.toLowerCase() == monthText) + 1;
      final yearText = value('G');
      final year = RegExp(r'^[0-9]{4}(?:\.0+)?$').hasMatch(yearText)
          ? int.parse(yearText.substring(0, 4))
          : null;
      if (!delete) {
        if (cells['E']?.formula == true ||
            qty == null ||
            !qty.isFinite ||
            qty <= 0) {
          issue(
            'Quantity',
            'Enter a number greater than zero, such as 2 or 2.5.',
          );
        }
        if (cells['F']?.formula == true || month == 0) {
          issue('Expiry Month', 'Choose a month from January to December.');
        }
        if (cells['G']?.formula == true ||
            year == null ||
            year < 1900 ||
            year > 9999) {
          issue('Expiry Year', 'Choose a four-digit year, such as 2027.');
        }
      }
      if (issues.length != before) continue;
      final expiryChanged =
          !delete && (entry.expiry.year != year || entry.expiry.month != month);
      if (add || delete || qty != entry.quantity || expiryChanged) {
        if (!add && (current == null || value('K') != _rowVersion(current))) {
          issue(
            'Entry',
            'This row changed after export. Current quantity is ${current?.quantity ?? 'unavailable'}. Download a fresh workbook before changing this row.',
          );
          continue;
        }
        final expiry = expiryChanged ? DateTime(year!, month) : entry.expiry;
        if (!delete && !datePolicy.allows(entry.sessionId, expiry)) {
          issue('Expiry Month / Year', datePolicy.guidance);
          continue;
        }
        final existing = snapshot.entries.where(
          (e) =>
              e.sessionId == entry!.sessionId &&
              e.itemCode == entry.itemCode &&
              e.unit.toLowerCase() == entry.unit.toLowerCase() &&
              e.expiry.year == expiry.year &&
              e.expiry.month == expiry.month,
        );
        changes.add((
          row: row,
          entry: entry,
          delete: delete,
          quantity: delete ? entry.quantity : qty!,
          expiry: expiry,
          add: add,
          existingQuantity: add
              ? existing.fold<num>(0, (sum, e) => sum + e.quantity)
              : entry.quantity,
        ));
      }
    }
    if (changes.length > maxChanges) {
      issues.add((
        row: changes[maxChanges].row,
        column: 'Action',
        message:
            'This file contains more than $maxChanges changes. Keep up to $maxChanges changes and download a fresh workbook for the rest.',
      ));
    }
    return NearExpiryExcelPreview(changes, issues);
  }

  static XmlDocument _xml(ArchiveFile file) =>
      XmlDocument.parse(utf8.decode(file.content));
  static Iterable<XmlElement> _elements(XmlNode node, String name) => node
      .descendants
      .whereType<XmlElement>()
      .where((e) => e.name.local == name);
  static String _richText(XmlNode node) =>
      _elements(node, 't').map((e) => e.innerText).join();
  static Map<String, ({String value, bool formula})> _cells(
    XmlElement row,
    List<String> strings,
  ) {
    final result = <String, ({String value, bool formula})>{};
    for (final cell in row.childElements.where((e) => e.name.local == 'c')) {
      final column = RegExp(
        r'^[A-L](?=[0-9])',
      ).firstMatch(cell.getAttribute('r') ?? '')?.group(0);
      if (column == null) continue;
      var value = _elements(cell, 'v').firstOrNull?.innerText ?? '';
      switch (cell.getAttribute('t')) {
        case 's':
          value = strings[int.parse(value)];
        case 'inlineStr':
          value = _richText(cell);
      }
      result[column] = (
        value: value.trim(),
        formula: _elements(cell, 'f').isNotEmpty,
      );
    }
    return result;
  }
}
