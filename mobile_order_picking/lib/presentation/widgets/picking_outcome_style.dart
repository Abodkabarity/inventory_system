import 'package:flutter/material.dart';
import '../../domain/batch_pick.dart';

class PickingOutcomeStyle {
  final Color background;
  final Color border;
  final Color foreground;
  final IconData icon;
  final String label;
  const PickingOutcomeStyle(
    this.background,
    this.border,
    this.foreground,
    this.icon,
    this.label,
  );
  static PickingOutcomeStyle forOutcome(PickOutcome outcome) =>
      switch (outcome) {
        PickOutcome.full => const PickingOutcomeStyle(
          Color(0xffe6f8ec),
          Color(0xff26a65b),
          Color(0xff126b35),
          Icons.check_circle,
          'Full Qty',
        ),
        PickOutcome.short => const PickingOutcomeStyle(
          Color(0xfffff0d9),
          Color(0xffed8b19),
          Color(0xff9a4e00),
          Icons.warning_amber_rounded,
          'Short Qty',
        ),
        PickOutcome.notFound => const PickingOutcomeStyle(
          Color(0xffffe8e8),
          Color(0xffdb4141),
          Color(0xffa61f26),
          Icons.cancel,
          'Not found',
        ),
        PickOutcome.barcodeUnreadable => const PickingOutcomeStyle(
          Color(0xfff1e8ff),
          Color(0xff8c4dcc),
          Color(0xff622a96),
          Icons.qr_code_2,
          'Barcode unreadable',
        ),
        PickOutcome.pending => const PickingOutcomeStyle(
          Colors.white,
          Color(0xffd6e4f2),
          Colors.black,
          Icons.inventory_2_outlined,
          'Pending',
        ),
      };
}
