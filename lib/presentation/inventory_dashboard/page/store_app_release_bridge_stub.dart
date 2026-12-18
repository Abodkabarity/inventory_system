import 'dart:typed_data';

Future<String> inspectReleaseApk(Uint8List bytes) async =>
    throw UnsupportedError('Use the browser to manage app releases.');

Future<String> uploadReleaseApk(
  Uint8List bytes,
  String config,
  void Function(int) progress,
) async => throw UnsupportedError('Use the browser to manage app releases.');

Future<String> verifyStoredReleaseApk(String config, String url) async =>
    throw UnsupportedError('Use the browser to manage app releases.');
