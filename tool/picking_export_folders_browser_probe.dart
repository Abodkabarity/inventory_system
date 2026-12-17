import 'dart:convert';
import 'dart:js_interop';
import 'dart:typed_data';
import 'package:daily_order/presentation/store_dashboard/picking_monitor/picking_export_folder_web.dart';

@JS('pickingFolderDartResult')
external set result(JSString value);

Future<void> main() async {
  try {
    final backend = createExportFolderBackend();
    final restored = await backend.load();
    if (!restored.supported || restored.name != 'Chosen root') {
      throw StateError('Native handle not restored');
    }
    final destination = await backend.begin('2026-12-17', 'Dart interop');
    final saved = await backend.save(
      destination.ticket,
      Uint8List.fromList([80, 75, 3, 4, 0, 255]),
      'Interop Medicine 17-12-2026.xlsx',
    );
    await backend.end(destination.ticket);
    result = jsonEncode({'passed': true, 'path': saved.path}).toJS;
  } catch (error) {
    result = jsonEncode({'passed': false, 'error': '$error'}).toJS;
  }
}
