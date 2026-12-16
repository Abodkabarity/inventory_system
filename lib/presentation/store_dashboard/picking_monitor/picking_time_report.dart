import 'dart:typed_data';
import 'package:intl/intl.dart';
import 'package:syncfusion_flutter_xlsio/xlsio.dart' as xlsio;
import 'picking_monitor_models.dart';
import 'picking_report_style.dart';

/// Uses the already loaded Store snapshot. Report generation makes no RPC and
/// never calls the stock-allocating ERP transfer export.
Uint8List buildPickingTimeReport({
  required String orderDate,
  required List<MonitorBranch> branches,
  required DateTime asOf,
}) {
  final book = xlsio.Workbook();
  try {
    final sheet = book.worksheets[0]..name = 'Section times';
    const headers = [
      'Order date',
      'Branch',
      'Section',
      'Order products',
      'Uploaded products',
      'Prepared by',
      'Preparation start (UAE)',
      'Preparation finish (UAE)',
      'Preparation minutes',
      'Preparation status',
      'Scanned by',
      'Synced scanned products',
      'Scan start (UAE)',
      'Scan finish (UAE)',
      'Scan minutes',
      'Scanning status',
    ];
    sheet.getRangeByName('A1:P1').merge();
    sheet.getRangeByName('A1').setText('Preparation and scanning time report');
    sheet.getRangeByName('A1:P1').cellStyle
      ..bold = true
      ..fontSize = 16
      ..fontColor = '#FFFFFF'
      ..backColor = '#302044';
    sheet.getRangeByName('A2:P2').merge();
    sheet
        .getRangeByName('A2')
        .setText('Order date: $orderDate | Snapshot: ${_uae(asOf)} UAE');
    sheet.getRangeByName('A3:P3').merge();
    sheet
        .getRangeByName('A3')
        .setText(
          'Elapsed time includes pauses, offline work and upload wait. Overlapping preparation and scanning are measured separately.',
        );
    sheet.getRangeByName('A4:P4').merge();
    sheet
        .getRangeByName('A4')
        .setText(
          'Not recorded means no reliable start timestamp. Synced scan counts exclude work still saved only on a device. Ongoing times are as of this snapshot.',
        );
    for (var i = 0; i < headers.length; i++) {
      sheet.getRangeByIndex(6, i + 1).setText(headers[i]);
    }
    sheet.getRangeByName('A6:P6').cellStyle
      ..bold = true
      ..fontColor = '#FFFFFF'
      ..backColor = '#635082'
      ..wrapText = true;
    sheet.getRangeByName('A6:P6').rowHeight = 32;
    styleReportHeader(sheet.getRangeByName('A6:F6'));
    styleReportHeader(sheet.getRangeByName('G6:J6'), color: '#155F75');
    styleReportHeader(sheet.getRangeByName('K6:P6'), color: '#6B4896');
    final sorted = [...branches]
      ..sort((a, b) => a.displayName.compareTo(b.displayName));
    var row = 7;
    for (final branch in sorted) {
      final sections = branch.sections.where((s) => s.required > 0).toList()
        ..sort((a, b) => a.category.compareTo(b.category));
      for (final section in sections) {
        final time = section.timing;
        final prep = time.preparationDuration(asOf);
        final scan = time.scanDuration(asOf);
        final prepStarted = time.preparationStartedAt != null;
        final scanPhase = section.verification['phase'];
        final values = <Object>[
          orderDate,
          branch.displayName,
          section.category,
          section.required,
          section.uploaded,
          section.names.isEmpty ? 'Not recorded' : section.names.join(', '),
          _uae(time.preparationStartedAt),
          _uae(time.preparationCompletedAt),
          prep == null
              ? (section.started || section.uploaded > 0
                    ? 'Not recorded'
                    : 'Not started')
              : prep.inMilliseconds / 60000,
          section.completed
              ? 'Completed'
              : prepStarted || section.started || section.uploaded > 0
              ? 'Ongoing'
              : 'Not started',
          (section.verification['verifier'] ?? '').toString(),
          time.syncedScanProducts,
          _uae(time.scanStartedAt),
          _uae(time.scanCompletedAt),
          scan == null
              ? (scanPhase == 'working' ||
                        scanPhase == 'completed' ||
                        scanPhase == 'stale' ||
                        time.syncedScanProducts > 0
                    ? 'Not recorded'
                    : 'Not started')
              : scan.inMilliseconds / 60000,
          scanPhase == 'completed'
              ? 'Completed'
              : scanPhase == 'working'
              ? 'Ongoing'
              : scanPhase == 'stale'
              ? 'Review required'
              : time.scanStartedAt != null || time.syncedScanProducts > 0
              ? 'Paused'
              : 'Not started',
        ];
        for (var col = 0; col < values.length; col++) {
          final cell = sheet.getRangeByIndex(row, col + 1);
          final value = values[col];
          if (value is num) {
            cell.setNumber(value.toDouble());
            if (col == 8 || col == 14) cell.numberFormat = '0.0';
          } else {
            // IDs, leading zeros and formula-like names remain literal strings.
            cell.setText(value.toString());
          }
        }
        final cells = sheet.getRangeByIndex(row, 1, row, headers.length);
        styleReportCells(cells);
        if (row.isEven) cells.cellStyle.backColor = '#F1F3FA';
        styleReportStatus(sheet.getRangeByIndex(row, 10), values[9].toString());
        styleReportStatus(
          sheet.getRangeByIndex(row, 16),
          values[15].toString(),
        );
        if (prep == null && (section.started || section.uploaded > 0)) {
          styleReportStatus(sheet.getRangeByIndex(row, 9), 'Not recorded');
        }
        if (scan == null && values[14] == 'Not recorded') {
          styleReportStatus(sheet.getRangeByIndex(row, 15), 'Not recorded');
        }
        cells.rowHeight = 30;
        row++;
      }
    }
    sheet.getRangeByIndex(1, 1, row, 16).columnWidth = 23;
    sheet.getRangeByIndex(1, 2, row, 2).columnWidth = 34;
    sheet.getRangeByIndex(1, 6, row, 6).columnWidth = 26;
    sheet.autoFilters.filterRange = sheet.getRangeByIndex(
      6,
      1,
      row > 7 ? row - 1 : 6,
      headers.length,
    );
    sheet.getRangeByName('A7').freezePanes();
    return Uint8List.fromList(book.saveAsStream());
  } finally {
    book.dispose();
  }
}

String _uae(DateTime? time) => time == null
    ? ''
    : DateFormat(
        'yyyy-MM-dd HH:mm:ss',
      ).format(time.toUtc().add(const Duration(hours: 4)));
