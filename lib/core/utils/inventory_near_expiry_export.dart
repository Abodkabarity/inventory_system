import 'dart:typed_data';
import 'package:syncfusion_flutter_xlsio/xlsio.dart' as xl;
import '../../domain/entities/inventory_near_expiry.dart';
import 'store_branch_identity_registry.dart';

/// Product filters affect the first sheet; the second always lists every branch
/// in the checked month so unfinished branches cannot disappear from follow-up.
Uint8List buildInventoryNearExpiryExcel(
  InventoryExpiryReport report,
  List<InventoryExpiryRow> rows,
) {
  if (rows.any((r) => r.quantity == null)) {
    throw StateError(
      'Some products have missing unit conversion details. Check the marked products before exporting.',
    );
  }
  final book = xl.Workbook(2);
  try {
    final products = book.worksheets[0]..name = 'Confirmed products';
    final branches = book.worksheets[1]..name = 'Branch status';
    void header(xl.Worksheet sheet, List<String> labels) {
      for (var i = 0; i < labels.length; i++) {
        sheet.getRangeByIndex(1, i + 1).setText(labels[i]);
      }
      final range = sheet.getRangeByIndex(1, 1, 1, labels.length);
      range.cellStyle.backColor = '#123E67';
      range.cellStyle.fontColor = '#FFFFFF';
      range.cellStyle.bold = true;
      range.rowHeight = 27;
      sheet.getRangeByIndex(1, 1, 1, labels.length).columnWidth = 22;
      sheet.getRangeByName('A2').freezePanes();
    }

    void text(xl.Worksheet s, int r, int c, String value) =>
        s.getRangeByIndex(r, c).setText(value);
    void date(xl.Worksheet s, int r, int c, DateTime value, String format) {
      final range = s.getRangeByIndex(r, c);
      range.setDateTime(value);
      range.numberFormat = format;
    }

    DateTime uae(DateTime time) {
      final t = time.toUtc().add(const Duration(hours: 4));
      return DateTime(t.year, t.month, t.day, t.hour, t.minute, t.second);
    }

    header(products, [
      'Branch',
      'Item Code',
      'Product',
      'Expiry Month',
      'Quantity',
      'Unit',
      'Projects',
      'Confirmed at (UAE)',
      'Review Month',
    ]);
    products.getRangeByName('C1').columnWidth = 55;
    products.getRangeByName('G1').columnWidth = 40;
    for (var i = 0; i < rows.length; i++) {
      final row = rows[i];
      final r = i + 2;
      text(products, r, 1, StoreBranchIdentityRegistry.displayName(row.branch));
      text(products, r, 2, row.first.itemCode);
      text(products, r, 3, row.first.itemName);
      date(products, r, 4, row.first.expiry, 'mmm yyyy');
      products.getRangeByIndex(r, 5)
        ..setNumber(row.quantity!.toDouble())
        ..numberFormat = '0.###';
      text(products, r, 6, row.unit);
      text(products, r, 7, row.projects);
      date(products, r, 8, uae(row.confirmedAt), 'dd mmm yyyy hh:mm');
      date(products, r, 9, report.month, 'mmm yyyy');
    }
    header(branches, [
      'Branch',
      'Status',
      'Projects',
      'Saved Entries',
      'Confirmed at (UAE)',
      'Review Month',
      'Branch Active',
    ]);
    branches.getRangeByName('A1').columnWidth = 35;
    for (var i = 0; i < report.branches.length; i++) {
      final branch = report.branches[i];
      final r = i + 2;
      text(
        branches,
        r,
        1,
        StoreBranchIdentityRegistry.displayName(branch.name),
      );
      text(branches, r, 2, branch.status.label);
      branches.getRangeByIndex(r, 3).setNumber(branch.projectCount.toDouble());
      branches.getRangeByIndex(r, 4).setNumber(branch.entryCount.toDouble());
      if (branch.confirmedAt != null) {
        date(branches, r, 5, uae(branch.confirmedAt!), 'dd mmm yyyy hh:mm');
      }
      date(branches, r, 6, report.month, 'mmm yyyy');
      text(branches, r, 7, branch.active ? 'Yes' : 'No');
    }
    products.autoFilters.filterRange = products.getRangeByIndex(
      1,
      1,
      rows.length + 1,
      9,
    );
    branches.autoFilters.filterRange = branches.getRangeByIndex(
      1,
      1,
      report.branches.length + 1,
      7,
    );
    return Uint8List.fromList(book.saveAsStream());
  } finally {
    book.dispose();
  }
}
