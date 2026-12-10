import 'dart:typed_data';
import 'picking_excel_save_native.dart'
    if (dart.library.html) 'picking_excel_save_web.dart'
    as platform;

Future<bool> savePickingExcel(Uint8List bytes, String name) =>
    platform.savePickingExcel(bytes, name);
