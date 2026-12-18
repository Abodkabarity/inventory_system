import 'dart:js_interop';
import 'dart:typed_data';

@JS('storeApkRelease')
external _BrowserReleases get _browser;

extension type _BrowserReleases._(JSObject _) implements JSObject {
  external JSPromise<JSString> inspect(JSUint8Array bytes);
  external JSPromise<JSString> upload(
    JSUint8Array bytes,
    String config,
    JSFunction progress,
  );
  external JSPromise<JSString> verifyStored(String config, String url);
}

Future<String> inspectReleaseApk(Uint8List bytes) async =>
    (await _browser.inspect(bytes.toJS).toDart).toDart;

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
