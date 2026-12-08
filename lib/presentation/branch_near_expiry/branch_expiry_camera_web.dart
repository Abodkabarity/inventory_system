// Browser-only conditional implementation; never loaded by native builds.
// ignore_for_file: deprecated_member_use, avoid_web_libraries_in_flutter
import 'dart:async';
import 'dart:convert';
import 'dart:html' as html;
import 'dart:ui_web' as ui_web;
import 'package:flutter/material.dart';

Future<String?> showBranchExpiryCamera(BuildContext context) =>
    showDialog<String>(
      context: context,
      builder: (_) => const _BrowserCamera(),
    );

class _BrowserCamera extends StatefulWidget {
  const _BrowserCamera();
  @override
  State<_BrowserCamera> createState() => _BrowserCameraState();
}

class _BrowserCameraState extends State<_BrowserCamera> {
  final String _channel =
      'branch-expiry-${DateTime.now().microsecondsSinceEpoch}';
  late final html.IFrameElement _frame;
  StreamSubscription<html.MessageEvent>? _messages;
  bool _detected = false;

  @override
  void initState() {
    super.initState();
    _frame = html.IFrameElement()
      ..src = Uri.base
          .resolve('near_expiry_camera.html')
          .replace(queryParameters: {'channel': _channel})
          .toString()
      ..setAttribute('allow', 'camera')
      ..setAttribute('title', 'Near Expiry barcode camera')
      ..style.border = '0'
      ..style.width = '100%'
      ..style.height = '100%';
    ui_web.platformViewRegistry.registerViewFactory(_channel, (_) => _frame);
    _messages = html.window.onMessage.listen((event) {
      if (!mounted ||
          _detected ||
          event.origin != html.window.location.origin ||
          event.source != _frame.contentWindow) {
        return;
      }
      if (event.data is! String) return;
      dynamic data;
      try {
        data = jsonDecode(event.data as String);
      } catch (_) {
        return;
      }
      if (data is! Map ||
          data['channel'] != _channel ||
          data['type'] != 'barcode') {
        return;
      }
      final value = data['value'];
      if (value is! String || value.isEmpty || value.length > 1024) return;
      _detected = true;
      Navigator.pop(context, value);
    });
  }

  @override
  void dispose() {
    _messages?.cancel();
    _frame.contentWindow?.postMessage(
      jsonEncode({'type': 'stop', 'channel': _channel}),
      html.window.location.origin,
    );
    _frame.src = 'about:blank';
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Dialog(
    child: SizedBox(
      width: 560,
      height: 510,
      child: Column(
        children: [
          Row(
            children: [
              const SizedBox(width: 16),
              const Expanded(
                child: Text(
                  'Scan product barcode',
                  style: TextStyle(fontWeight: FontWeight.w700),
                ),
              ),
              IconButton(
                onPressed: () => Navigator.pop(context),
                icon: const Icon(Icons.close),
              ),
            ],
          ),
          Expanded(child: HtmlElementView(viewType: _channel)),
        ],
      ),
    ),
  );
}
