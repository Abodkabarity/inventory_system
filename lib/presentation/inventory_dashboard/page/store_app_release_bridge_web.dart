import 'package:flutter/rendering.dart' show PlatformViewHitTestBehavior;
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
  external _DropBinding? bindDropZone(
    JSObject element,
    bool enabled,
    JSFunction onDrop,
  );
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

extension type _DropBinding._(JSObject _) implements JSObject {
  external void setEnabled(bool enabled);
  external void dispose();
}

Widget releaseApkDropZone(
  bool enabled,
  void Function(String, Uint8List?, String?) onDrop, {
  required Widget child,
}) => _ReleaseApkDropSurface(enabled: enabled, onDrop: onDrop, child: child);

class _ReleaseApkDropSurface extends StatefulWidget {
  const _ReleaseApkDropSurface({
    required this.enabled,
    required this.onDrop,
    required this.child,
  });
  final bool enabled;
  final void Function(String, Uint8List?, String?) onDrop;
  final Widget child;
  @override
  State<_ReleaseApkDropSurface> createState() => _ReleaseApkDropSurfaceState();
}

class _ReleaseApkDropSurfaceState extends State<_ReleaseApkDropSurface> {
  _DropBinding? binding;
  bool routeCurrent = true;
  bool get enabled => widget.enabled && routeCurrent;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    routeCurrent =
        (ModalRoute.of(context)?.isCurrent ?? true) &&
        TickerMode.valuesOf(context).enabled;
    if (routeCurrent) {
      binding?.setEnabled(enabled);
    } else {
      binding?.dispose();
      binding = null;
    }
  }

  @override
  void didUpdateWidget(covariant _ReleaseApkDropSurface oldWidget) {
    super.didUpdateWidget(oldWidget);
    binding?.setEnabled(enabled);
  }

  @override
  void dispose() {
    binding?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Stack(
    children: [
      widget.child,
      if (routeCurrent)
        Positioned.fill(
          child: IgnorePointer(
            child: HtmlElementView.fromTagName(
              tagName: 'div',
              hitTestBehavior: PlatformViewHitTestBehavior.transparent,
              onElementCreated: (element) {
                if (!mounted || !routeCurrent) return;
                binding?.dispose();
                binding = _browser.bindDropZone(
                  element as JSObject,
                  enabled,
                  ((JSString name, JSUint8Array? bytes, JSString? error) {
                    if (mounted && enabled) {
                      widget.onDrop(name.toDart, bytes?.toDart, error?.toDart);
                    }
                  }).toJS,
                );
              },
            ),
          ),
        ),
    ],
  );
}
