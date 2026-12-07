import 'dart:typed_data';
import 'upp_csv_download_native.dart'
    if (dart.library.html) 'upp_csv_download_web.dart'
    as platform;

Future<void> saveUppCsv(Uint8List bytes, String fileName) =>
    platform.saveUppCsv(bytes, fileName);
