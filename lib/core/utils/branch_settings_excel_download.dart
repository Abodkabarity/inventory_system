// ignore_for_file: avoid_web_libraries_in_flutter, deprecated_member_use
import 'dart:html' as html;
import '../../domain/entities/branch_setting.dart';
import 'branch_settings_excel_exporter.dart';

Future<void> downloadBranchSettingsExcel(List<BranchSetting> rows) async {
  final bytes = buildBranchSettingsExcel(rows);
  final date = DateTime.now()
      .toUtc()
      .add(const Duration(hours: 4))
      .toIso8601String()
      .split('T')
      .first;
  final blob = html.Blob([
    bytes,
  ], 'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet');
  final url = html.Url.createObjectUrlFromBlob(blob);
  try {
    html.AnchorElement(href: url)
      ..download = 'Branch_Settings_$date.xlsx'
      ..click();
  } finally {
    Future<void>.delayed(
      const Duration(seconds: 1),
      () => html.Url.revokeObjectUrl(url),
    );
  }
}
