import 'dart:js_interop';
import 'dart:typed_data';

import 'package:flutter/widgets.dart';

@JS('storeApkRelease')
external _BrowserReleases get _browser;

extension type _BrowserReleases._(JSObject _) implements JSObject {
  external JSPromise<JSString> inspect(JSUint8Array bytes, String application);
  external JSPromise<JSString> upload(
    JSUint8Array bytes,
    String config,
    JSFunction progress,
  );
  external JSPromise<JSString> verifyStored(String config, String url);
  external void bindDropZone(JSObject element, bool enabled, JSFunction onDrop);
}

Future<String> inspectReleaseApk(
  Uint8List bytes, {
  String? application,
}) async =>
    (await _browser.inspect(bytes.toJS, application ?? 'null').toDart).toDart;

Future<String> uploadReleaseApk(
  Uint8List bytes,
  String config,
  void Function(int) progress,
) async =>
    (await _browser
            .upload(
              bytes.toJS,
              config,
              ((JSNumber bytes) => progress(bytes.toDartInt)).toJS,
            )
            .toDart)
        .toDart;

Future<String> verifyStoredReleaseApk(String config, String url) async =>
    (await _browser.verifyStored(config, url).toDart).toDart;

Widget releaseApkDropZone(
  bool enabled,
  void Function(String, Uint8List?, String?) onDrop,
) => SizedBox(
  height: 64,
  child: HtmlElementView.fromTagName(
    key: ValueKey(enabled),
    tagName: 'div',
    onElementCreated: (element) => _browser.bindDropZone(
      element as JSObject,
      enabled,
      ((JSString name, JSUint8Array? bytes, JSString? error) {
        onDrop(name.toDart, bytes?.toDart, error?.toDart);
      }).toJS,
    ),
  ),
);
