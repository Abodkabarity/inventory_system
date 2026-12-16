import 'dart:async';

import 'package:flutter/material.dart';
import 'package:mobile_scanner/mobile_scanner.dart';

import '../../core/app_theme.dart';
import '../../core/scan_utils.dart';
import '../../domain/entities.dart';
import '../../domain/scanner_result.dart';
import '../widgets/picking_snack_bar.dart';
import '../widgets/manual_barcode_dialog.dart';
import '../widgets/scanner_camera_error.dart';

class ScannerPage extends StatefulWidget {
  final MobileOrderItem item;
  final Widget Function(ValueChanged<List<String>> onCodes)? cameraBuilder;

  const ScannerPage({super.key, required this.item, this.cameraBuilder});

  @override
  State<ScannerPage> createState() => _ScannerPageState();
}

class _ScannerPageState extends State<ScannerPage> {
  final controller = MobileScannerController();
  final _messages = GlobalKey<ScaffoldMessengerState>();
  final _itemPanel = GlobalKey();
  String? _lastMismatch;
  bool returned = false;
  bool confirmingIssue = false;
  bool restartingCamera = false;

  Future<void> _retryCamera() async {
    if (restartingCamera || returned || confirmingIssue) return;
    setState(() => restartingCamera = true);
    try {
      await controller.stop();
      if (mounted && !returned) await controller.start();
    } catch (_) {
      if (mounted) {
        final messenger = _messages.currentState;
        if (messenger != null) {
          showPickingSnackBar(
            messenger,
            'Camera could not start. Close and reopen the scanner.',
          );
        }
      }
    } finally {
      if (mounted) setState(() => restartingCamera = false);
    }
  }

  Future<void> _toggleTorch() async {
    if (returned ||
        confirmingIssue ||
        !controller.value.isRunning ||
        controller.value.torchState == TorchState.unavailable) {
      return;
    }
    try {
      await controller.toggleTorch();
    } catch (_) {
      final messenger = _messages.currentState;
      if (mounted && messenger != null) {
        showPickingSnackBar(messenger, 'Flashlight is not available.');
      }
    }
  }

  Future<void> _confirmIssue(ScannerResult result) async {
    if (returned || confirmingIssue) return;
    _messages.currentState?.removeCurrentSnackBar();
    setState(() => confirmingIssue = true);
    final confirmed = await _askIssue(result);
    if (!mounted) return;
    setState(() => confirmingIssue = false);
    if (confirmed == true) _return(result);
  }

  Future<bool?> _askIssue(ScannerResult result) async {
    final unreadable = result.kind == ScannerResultKind.barcodeUnreadable;
    return await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        backgroundColor: Colors.white,
        surfaceTintColor: Colors.transparent,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(22)),
        title: Text(unreadable ? 'Barcode unreadable?' : 'Product not found?'),
        content: Text(
          unreadable
              ? 'Mark this item as Barcode unreadable for Store review? No quantity will be entered.'
              : 'Mark this item as Not found and move it to the end of the list?',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          ElevatedButton(
            onPressed: () => Navigator.pop(context, true),
            style: ElevatedButton.styleFrom(
              backgroundColor: unreadable
                  ? const Color(0xff7539a8)
                  : const Color(0xffb3261e),
              foregroundColor: Colors.white,
            ),
            child: const Text('Confirm'),
          ),
        ],
      ),
    );
  }

  Future<void> _enterBarcode() async {
    if (returned || confirmingIssue) return;
    _messages.currentState?.removeCurrentSnackBar();
    setState(() => confirmingIssue = true);
    final result = await showDialog<ScannerResult>(
      context: context,
      barrierDismissible: false,
      builder: (_) => ManualBarcodeDialog(
        item: widget.item,
        confirmUnreadable: () =>
            _askIssue(const ScannerResult.barcodeUnreadable()),
      ),
    );
    if (!mounted) return;
    setState(() => confirmingIssue = false);
    if (result != null) _return(result);
  }

  void _return(ScannerResult result) {
    if (!mounted || returned || confirmingIssue) return;
    returned = true;
    _messages.currentState?.removeCurrentSnackBar();
    Navigator.pop(context, result);
  }

  void _onCodes(List<String> codes) {
    if (!mounted || returned || confirmingIssue) return;
    for (final code in codes) {
      if (scanMatches(
        scanned: code,
        itemCode: widget.item.itemCode,
        barcode: widget.item.barcode,
        validBarcodes: widget.item.validBarcodes,
      )) {
        _return(ScannerResult.matched(normalizeScanValue(code)));
        return;
      }
    }
    final detected = codes
        .map(normalizeScanValue)
        .where((code) => code.isNotEmpty)
        .toList();
    if (detected.isEmpty) {
      _lastMismatch = null;
      return;
    }
    if (_lastMismatch == detected.first) return;
    _lastMismatch = detected.first;
    unawaited(_showBarcodeMismatch());
  }

  Future<void> _showBarcodeMismatch() async {
    if (!mounted || returned || confirmingIssue) return;
    _messages.currentState?.removeCurrentSnackBar();
    setState(() => confirmingIssue = true);
    var acknowledged = false;
    try {
      await showDialog<void>(
        context: context,
        barrierDismissible: false,
        builder: (ctx) => AlertDialog(
          backgroundColor: Colors.white,
          surfaceTintColor: Colors.transparent,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(22),
          ),
          title: const Text('Check barcode'),
          content: const SingleChildScrollView(
            child: Text('Barcode read, but it does not match this product.'),
          ),
          actions: [
            FilledButton(
              style: FilledButton.styleFrom(
                backgroundColor: AppTheme.deepBlue,
                foregroundColor: Colors.white,
              ),
              onPressed: () {
                if (acknowledged) return;
                acknowledged = true;
                Navigator.pop(ctx);
              },
              child: const Text('OK'),
            ),
          ],
        ),
      );
    } finally {
      if (mounted) setState(() => confirmingIssue = false);
    }
  }

  @override
  void dispose() {
    unawaited(controller.dispose().catchError((Object _) {}));
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return ScaffoldMessenger(
      key: _messages,
      child: Scaffold(
        backgroundColor: Colors.black,
        appBar: AppBar(
          backgroundColor: Colors.black,
          foregroundColor: Colors.white,
          leading: const BackButton(color: Colors.white),
          title: const Text('Scan barcode'),
          actions: [
            IconButton(
              onPressed: _toggleTorch,
              style: IconButton.styleFrom(foregroundColor: Colors.white),
              icon: const Icon(Icons.flashlight_on),
            ),
          ],
        ),
        body: Stack(
          fit: StackFit.expand,
          children: [
            if (widget.cameraBuilder != null)
              widget.cameraBuilder!(_onCodes)
            else
              MobileScanner(
                controller: controller,
                errorBuilder: (context, error) => LayoutBuilder(
                  builder: (context, constraints) {
                    final panelHeight =
                        _itemPanel.currentContext?.size?.height ?? 300;
                    return Align(
                      alignment: Alignment.topCenter,
                      child: SizedBox(
                        height: (constraints.maxHeight - panelHeight - 40)
                            .clamp(0.0, constraints.maxHeight),
                        child: Center(
                          child: ScannerCameraError(
                            code: error.errorCode,
                            onRetry: _retryCamera,
                            retrying: restartingCamera,
                          ),
                        ),
                      ),
                    );
                  },
                ),
                onDetect: (capture) {
                  _onCodes(
                    capture.barcodes.map((b) => b.rawValue ?? '').toList(),
                  );
                },
              ),
            Positioned(
              left: 18,
              right: 18,
              bottom: 28,
              child: Container(
                key: _itemPanel,
                padding: const EdgeInsets.all(18),
                decoration: BoxDecoration(
                  color: Colors.white,
                  borderRadius: BorderRadius.circular(22),
                ),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text(
                      'Scan this item only',
                      style: TextStyle(
                        color: AppTheme.navy,
                        fontSize: 18,
                        fontWeight: FontWeight.w900,
                      ),
                    ),
                    const SizedBox(height: 8),
                    Text(
                      widget.item.itemName,
                      style: const TextStyle(
                        fontWeight: FontWeight.w800,
                        fontSize: 20,
                      ),
                    ),
                    const SizedBox(height: 8),
                    Text('Code: ${widget.item.itemCode}'),
                    Text(
                      'Barcode: ${widget.item.barcode.isEmpty ? 'not available' : widget.item.barcode}',
                    ),
                    const SizedBox(height: 16),
                    SizedBox(
                      height: 68,
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Expanded(
                            child: ElevatedButton.icon(
                              key: const ValueKey('barcode-unreadable-button'),
                              onPressed: confirmingIssue ? null : _enterBarcode,
                              style: ElevatedButton.styleFrom(
                                backgroundColor: const Color(0xff7539a8),
                                foregroundColor: Colors.white,
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 10,
                                  vertical: 14,
                                ),
                              ),
                              icon: const Icon(Icons.qr_code_2),
                              label: const Text('Barcode Unreadable'),
                            ),
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: ElevatedButton.icon(
                              key: const ValueKey('not-found-button'),
                              onPressed: confirmingIssue
                                  ? null
                                  : () => _confirmIssue(
                                      const ScannerResult.notFound(),
                                    ),
                              style: ElevatedButton.styleFrom(
                                backgroundColor: const Color(0xffb3261e),
                                foregroundColor: Colors.white,
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 10,
                                  vertical: 14,
                                ),
                              ),
                              icon: const Icon(Icons.search_off),
                              label: const Text('Not found'),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
