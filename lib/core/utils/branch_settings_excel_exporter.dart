import 'dart:typed_data';
import 'package:syncfusion_flutter_xlsio/xlsio.dart' as xlsio;
import '../../domain/entities/branch_setting.dart';
import 'store_branch_identity_registry.dart';
import 'branch_setting_display.dart';

/// One row per supplied branch, including every configured setting.
Uint8List buildBranchSettingsExcel(List<BranchSetting> rows) {
  const headers = [
    'Branch',
    'Email',
    'Status',
    'Zone',
    'Zone Manager',
    'Zone Manager Email',
    'Area',
    'Branch Type',
    'Order Days',
    'Orders / Week',
    'Submit Start Hour',
    'Submit End Hour',
    'Max Adjustment Limit',
    'Order Increase Limit',
    'Order Edit Limit',
    'Additional Order Limit',
    'Submission Tracking Start',
    'Company',
  ];
  final workbook = xlsio.Workbook();
  try {
    final sheet = workbook.worksheets[0]..name = 'Branch Settings';
    for (var c = 0; c < headers.length; c++) {
      final cell = sheet.getRangeByIndex(1, c + 1)..setText(headers[c]);
      cell.cellStyle
        ..bold = true
        ..fontColor = '#FFFFFF'
        ..backColor = '#2563A4'
        ..wrapText = true
        ..vAlign = xlsio.VAlignType.center;
      cell.columnWidth = [0, 1, 4, 5, 8].contains(c) ? (c == 8 ? 48 : 30) : 21;
    }
    sheet.getRangeByIndex(1, 1, 1, headers.length).rowHeight = 32;
    for (var r = 0; r < rows.length; r++) {
      final b = rows[r];
      final values = <Object?>[
        branchSettingDisplayName(b),
        b.email,
        b.isActive ? 'Active' : 'Inactive',
        b.zone,
        b.zoneManager,
        b.zoneManagerEmail,
        b.area,
        b.branchType,
        b.orderDays.join(', '),
        b.ordersPerWeek,
        b.submitStartHour,
        b.submitEndHour,
        b.maxAdjLimit,
        b.orderIncreaseLimit,
        b.orderEditLimit,
        b.additionalOrderLimit,
        b.submissionTrackingStartedOn,
        b.branchGroup?.trim() ??
            StoreBranchIdentityRegistry.groups.value[b.branchName
                .trim()
                .toUpperCase()] ??
            '',
      ];
      for (var c = 0; c < values.length; c++) {
        final cell = sheet.getRangeByIndex(r + 2, c + 1);
        final value = values[c];
        if (value is num) {
          cell.setNumber(value.toDouble());
          cell.numberFormat = '0';
        } else if (value is DateTime) {
          cell.setDateTime(DateTime(value.year, value.month, value.day));
          cell.numberFormat = 'dd/mm/yyyy';
        } else {
          cell.setText(value?.toString() ?? '');
        }
        cell.cellStyle
          ..backColor = r.isEven ? '#FFFFFF' : '#F4F8FD'
          ..vAlign = xlsio.VAlignType.center;
      }
      sheet.getRangeByIndex(r + 2, 1, r + 2, headers.length).rowHeight = 26;
    }
    final range = sheet.getRangeByIndex(1, 1, rows.length + 1, headers.length);
    range.cellStyle.borders.all
      ..lineStyle = xlsio.LineStyle.thin
      ..color = '#C7D5E6';
    sheet.autoFilters.filterRange = range;
    sheet.getRangeByName('B2').freezePanes();
    return Uint8List.fromList(workbook.saveAsStream());
  } finally {
    workbook.dispose();
  }
}
