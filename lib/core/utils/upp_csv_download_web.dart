// ignore_for_file: deprecated_member_use, avoid_web_libraries_in_flutter
import 'dart:html' as html;
import 'dart:typed_data';

Future<void> saveUppCsv(Uint8List bytes, String fileName) async {
  final url = html.Url.createObjectUrlFromBlob(
    html.Blob([bytes], 'text/csv;charset=utf-8'),
  );
  try {
    final link = html.AnchorElement(href: url)..download = fileName;
    html.document.body?.append(link);
    link.click();
    link.remove();
    await Future<void>.delayed(const Duration(seconds: 1));
  } finally {
    html.Url.revokeObjectUrl(url);
  }
}
