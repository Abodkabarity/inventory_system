import 'dart:async';
import 'dart:io';
import 'dart:convert';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

Future<void> testExecutable(FutureOr<void> Function() testMain) async {
  TestWidgetsFlutterBinding.ensureInitialized();
  final config = jsonPackageConfig();
  final flutter = (config['packages'] as List)
      .cast<Map<String, dynamic>>()
      .firstWhere((p) => p['name'] == 'flutter');
  final uri = File('.dart_tool/package_config.json').absolute.uri
      .resolve(
        '${(flutter['rootUri'] as String).replaceAll(RegExp(r'/$'), '')}/',
      )
      .resolve('../../bin/cache/artifacts/material_fonts/');
  final regular = FontLoader('Roboto')
    ..addFont(
      File.fromUri(
        uri.resolve('roboto-regular.ttf'),
      ).readAsBytes().then((b) => ByteData.sublistView(b)),
    );
  await regular.load();
  final icons = FontLoader('MaterialIcons')
    ..addFont(
      File.fromUri(
        uri.resolve('materialicons-regular.otf'),
      ).readAsBytes().then((b) => ByteData.sublistView(b)),
    );
  await icons.load();
  await testMain();
}

Map<String, dynamic> jsonPackageConfig() =>
    jsonDecode(File('.dart_tool/package_config.json').readAsStringSync())
        as Map<String, dynamic>;
