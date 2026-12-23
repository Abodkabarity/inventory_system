import 'dart:typed_data';

import 'package:flutter/widgets.dart';

Future<String> inspectReleaseApk(
  Uint8List bytes, {
  String? application,
}) async => throw UnsupportedError('Use the browser to manage app releases.');

Future<String> uploadReleaseApk(
  Uint8List bytes,
  String config,
  void Function(int) progress,
) async => throw UnsupportedError('Use the browser to manage app releases.');

Future<String> verifyStoredReleaseApk(String config, String url) async =>
    throw UnsupportedError('Use the browser to manage app releases.');

Widget releaseApkDropZone(
  bool enabled,
  void Function(String, Uint8List?, String?) onDrop, {
  required Widget child,
}) => child;
