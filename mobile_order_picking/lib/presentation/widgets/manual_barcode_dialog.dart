import 'dart:async';

import 'package:flutter/material.dart';

import '../../core/app_theme.dart';
import '../../core/scan_utils.dart';
import '../../domain/entities.dart';
import '../../domain/scanner_result.dart';
import 'picking_snack_bar.dart';

class ManualBarcodeDialog extends StatefulWidget {
  final MobileOrderItem item;
  final Future<bool?> Function() confirmUnreadable;
  const ManualBarcodeDialog({
    super.key,
    required this.item,
    required this.confirmUnreadable,
  });

  @override
  State<ManualBarcodeDialog> createState() => _ManualBarcodeDialogState();
}

class _ManualBarcodeDialogState extends State<ManualBarcodeDialog> {
  final barcode = TextEditingController();
  final focus = FocusNode();
  Timer? noticeTimer;
  String error = '';
  bool confirming = false;

  void verify() {
    if (confirming) return;
    if (scanMatches(
      scanned: barcode.text,
      itemCode: '', // Manual entry requires a registered barcode, not an SKU.
      barcode: widget.item.barcode,
      validBarcodes: widget.item.validBarcodes,
    )) {
      setState(() => confirming = true);
      Navigator.pop(
        context,
        ScannerResult.matched(normalizeScanValue(barcode.text)),
      );
      return;
    }
    noticeTimer?.cancel();
    setState(
      () => error = barcode.text.trim().isEmpty
          ? 'Enter the full product barcode.'
          : 'Barcode does not match this product.',
    );
    focus.requestFocus();
    noticeTimer = Timer(pickingMessageDuration, () {
      if (mounted) setState(() => error = '');
    });
  }

  Future<void> unreadable() async {
    if (confirming) return;
    setState(() => confirming = true);
    final confirmed = await widget.confirmUnreadable();
    if (!mounted) return;
    if (confirmed == true) {
      Navigator.pop(context, const ScannerResult.barcodeUnreadable());
    } else {
      setState(() => confirming = false);
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) focus.requestFocus();
      });
    }
  }

  @override
  void dispose() {
    noticeTimer?.cancel();
    barcode.dispose();
    focus.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    backgroundColor: Colors.white,
    surfaceTintColor: Colors.transparent,
    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(22)),
    title: const Text('Enter product barcode'),
    content: SizedBox(
      width: 420,
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              widget.item.itemName,
              style: const TextStyle(fontWeight: FontWeight.w800),
            ),
            const SizedBox(height: 10),
            const Text('Type the full barcode printed on this product.'),
            const SizedBox(height: 18),
            TextField(
              key: const ValueKey('manual-product-barcode'),
              controller: barcode,
              focusNode: focus,
              autofocus: true,
              enabled: !confirming,
              autocorrect: false,
              enableSuggestions: false,
              textInputAction: TextInputAction.done,
              onSubmitted: (_) => verify(),
              decoration: const InputDecoration(
                labelText: 'Product barcode',
                prefixIcon: Icon(Icons.qr_code_2),
                border: OutlineInputBorder(),
              ),
            ),
            if (error.isNotEmpty) ...[
              const SizedBox(height: 12),
              Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: const Color(0xffb3261e),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Text(
                  error,
                  style: const TextStyle(
                    color: Colors.white,
                    fontWeight: FontWeight.w800,
                  ),
                ),
              ),
            ],
            const SizedBox(height: 18),
            FilledButton.icon(
              onPressed: confirming ? null : verify,
              style: FilledButton.styleFrom(
                backgroundColor: AppTheme.blue,
                foregroundColor: Colors.white,
              ),
              icon: const Icon(Icons.check_circle_outline),
              label: const Text('Verify barcode'),
            ),
            const SizedBox(height: 10),
            OutlinedButton.icon(
              key: const ValueKey('manual-barcode-unreadable'),
              onPressed: confirming ? null : unreadable,
              style: OutlinedButton.styleFrom(
                foregroundColor: const Color(0xff7539a8),
              ),
              icon: const Icon(Icons.qr_code_2),
              label: const Text('Barcode not readable'),
            ),
          ],
        ),
      ),
    ),
    actions: [
      TextButton(
        onPressed: confirming ? null : () => Navigator.pop(context),
        child: const Text('Cancel'),
      ),
    ],
  );
}
