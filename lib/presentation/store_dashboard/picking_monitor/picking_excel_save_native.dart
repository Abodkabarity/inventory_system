import 'dart:io';
import 'dart:typed_data';
import 'package:file_picker/file_picker.dart';

Future<bool> savePickingExcel(Uint8List bytes, String name) async {
  final path = await FilePicker.platform.saveFile(
    dialogTitle: 'Save Transfer Excel',
    fileName: name,
    type: FileType.custom,
    allowedExtensions: ['xlsx'],
    bytes: Platform.isMacOS ? null : bytes,
  );
  if (path == null) return false;
  if (Platform.isWindows || Platform.isLinux || Platform.isMacOS) {
    await File(path).writeAsBytes(bytes, flush: true);
  }
  return true;
}
