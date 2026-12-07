import 'dart:typed_data';
import 'package:flutter/services.dart' show rootBundle;
import 'package:syncfusion_flutter_xlsio/xlsio.dart' as xlsio;

import '../../domain/entities/doh_drug.dart';
import 'doh_drug_workbook.dart';
import 'stock_excel_export.dart';

class DohDrugExport {
  static Future<void> download(
    List<DohDrug> rows,
    Map<String, dynamic> summary,
  ) async => saveStockExcelBytes(
    await DohDrugWorkbook.build(
      rows: rows,
      releaseDate: summary['release_date'] as String,
      effectiveDate: summary['effective_date'] as String,
    ),
    'DOH_Drugs.xlsx',
  );

  static Future<void> template() async => saveStockExcelBytes(
    (await rootBundle.load(DohDrugWorkbook.templateAsset)).buffer.asUint8List(),
    'DOH_Drugs_Template.xlsx',
  );

  static Future<Uint8List> reportBytes(
    DohDrugImport job,
    List<DohDrugChange> changes,
  ) async {
    final workbook = xlsio.Workbook();
    try {
      final summary = workbook.worksheets[0]..name = 'Import summary';
      final entries = <String, Object?>{
        'File': job.fileName,
        'Status': job.status,
        'Created': job.values['created_at'],
        'Applied': job.values['applied_at'],
        'New drugs': job.count('added'),
        'Updated drugs': job.count('updated'),
        'Unchanged drugs': job.count('unchanged'),
        if (job.replacesCatalog) ...{
          'Removed drugs': job.count('removed'),
          'Drug Code changes': job.count('code_changed'),
          'Import mode': 'Complete catalog replacement',
        } else
          'Absent from file (retained)': job.count('not_in_file'),
        'Rows before': job.count('before_total'),
        'Rows after': job.count('after_total'),
        'Release date before': job.summary['before_release_date'],
        'Release date after': job.summary['after_release_date'],
        'Effective date before': job.summary['before_effective_date'],
        'Effective date after': job.summary['after_effective_date'],
        'File SHA-256': job.values['file_hash'],
      };
      var index = 1;
      for (final entry in entries.entries) {
        summary.getRangeByIndex(index, 1).setText(entry.key);
        summary
            .getRangeByIndex(index++, 2)
            .setText(entry.value?.toString() ?? '');
      }
      summary.getRangeByName('A1').columnWidth = 35;
      summary.getRangeByName('B1').columnWidth = 75;
      final sheet = workbook.worksheets.addWithName('Before and after');
      const headers = [
        'Drug Code',
        'Package Name',
        'Change',
        'Field',
        'Before',
        'After',
      ];
      for (var c = 0; c < headers.length; c++) {
        sheet.getRangeByIndex(1, c + 1)
          ..setText(headers[c])
          ..columnWidth = c == 1
              ? 55
              : c >= 3
              ? 40
              : 22;
      }
      sheet.getRangeByName('A1:F1').cellStyle
        ..bold = true
        ..backColor = '#1C3A71'
        ..fontColor = '#FFFFFF';
      var row = 2;
      for (final change in changes) {
        final fields = change.kind == 'not_in_file'
            ? const ['Record']
            : change.fields;
        final before = change.before, after = change.after;
        for (final key in fields) {
          if (row > 1048576) {
            throw StateError('The change report exceeds the Excel row limit.');
          }
          final label =
              dohDrugFields
                  .where((field) => field.key == key)
                  .firstOrNull
                  ?.label ??
              key;
          final values = [
            change.codeLabel,
            change.name,
            change.label,
            label,
            key == 'Record' ? 'Existing drug' : before[key]?.toString() ?? '',
            key == 'Record' ? 'Retained' : after[key]?.toString() ?? '',
          ];
          for (var c = 0; c < values.length; c++) {
            sheet.getRangeByIndex(row, c + 1).setText(values[c]);
          }
          row++;
          if (row % 500 == 0) await Future<void>.delayed(Duration.zero);
        }
      }
      sheet.getRangeByName('B2').freezePanes();
      sheet.autoFilters.filterRange = sheet.getRangeByIndex(1, 1, row - 1, 6);
      return Uint8List.fromList(await workbook.save());
    } finally {
      workbook.dispose();
    }
  }

  static Future<void> report(
    DohDrugImport job,
    List<DohDrugChange> changes,
  ) async => saveStockExcelBytes(
    await reportBytes(job, changes),
    'DOH_Import_Report.xlsx',
  );
}
