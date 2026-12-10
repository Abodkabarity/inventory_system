import 'package:flutter/material.dart';
import '../../core/app_theme.dart';
import '../../domain/batch_pick.dart';

class PickingQtyHighlight extends StatelessWidget {
  final num qty;
  final bool compact;
  const PickingQtyHighlight({
    super.key,
    required this.qty,
    this.compact = false,
  });
  @override
  Widget build(BuildContext context) => Container(
    padding: EdgeInsets.symmetric(
      horizontal: compact ? 8 : 16,
      vertical: compact ? 6 : 14,
    ),
    decoration: BoxDecoration(
      color: const Color(0xffe7faff),
      borderRadius: BorderRadius.circular(16),
      border: Border.all(color: const Color(0xff53d7f2), width: 1.5),
      boxShadow: [
        BoxShadow(
          color: const Color(0xff18bde6).withValues(alpha: .30),
          blurRadius: 18,
          spreadRadius: 1,
          offset: const Offset(0, 3),
        ),
      ],
    ),
    child: compact
        ? Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Text(
                'Required Qty',
                style: TextStyle(
                  color: AppTheme.navy,
                  fontSize: 11,
                  fontWeight: FontWeight.w800,
                ),
              ),
              Text(
                '$qty',
                style: const TextStyle(
                  color: AppTheme.navy,
                  fontSize: 24,
                  fontWeight: FontWeight.w900,
                ),
              ),
            ],
          )
        : Row(
            children: [
              const Icon(
                Icons.inventory_2_outlined,
                color: AppTheme.navy,
                size: 28,
              ),
              const SizedBox(width: 12),
              const Expanded(
                child: Text(
                  'Required Qty',
                  style: TextStyle(
                    color: AppTheme.navy,
                    fontSize: 18,
                    fontWeight: FontWeight.w800,
                  ),
                ),
              ),
              Text(
                '$qty',
                style: const TextStyle(
                  color: AppTheme.navy,
                  fontSize: 34,
                  fontWeight: FontWeight.w900,
                ),
              ),
            ],
          ),
  );
}

class BatchAllocationPanel extends StatelessWidget {
  final List<BatchAllocation> allocations;
  final bool compact;
  const BatchAllocationPanel({
    super.key,
    required this.allocations,
    this.compact = false,
  });
  @override
  Widget build(BuildContext context) => Column(
    children: [
      for (final batch in allocations)
        Container(
          width: double.infinity,
          margin: const EdgeInsets.symmetric(vertical: 6),
          padding: EdgeInsets.all(compact ? 10 : 14),
          decoration: BoxDecoration(
            color: const Color(0xfff0f3ff),
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: const Color(0xffa4b9ff), width: 1.5),
            boxShadow: [
              BoxShadow(
                color: const Color(0xff648aff).withValues(alpha: .25),
                blurRadius: 16,
                spreadRadius: 1,
                offset: const Offset(0, 3),
              ),
            ],
          ),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                flex: 2,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text(
                      'BATCH',
                      style: TextStyle(
                        color: AppTheme.navy,
                        fontSize: 11,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      batch.batchNo,
                      style: TextStyle(
                        color: AppTheme.navy,
                        fontSize: compact ? 17 : 24,
                        fontWeight: FontWeight.w900,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 10),
              Flexible(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    const Text(
                      'TAKE QTY',
                      style: TextStyle(
                        color: AppTheme.navy,
                        fontSize: 11,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                    Text(
                      '${batch.qty}',
                      style: TextStyle(
                        color: AppTheme.navy,
                        fontSize: compact ? 21 : 28,
                        fontWeight: FontWeight.w900,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
    ],
  );
}

class PickingHeaderWaves extends CustomPainter {
  const PickingHeaderWaves();
  @override
  void paint(Canvas canvas, Size size) {
    final p = Path()
      ..moveTo(size.width * .65, 0)
      ..cubicTo(
        size.width * .9,
        size.height * .2,
        size.width * .48,
        size.height * .8,
        size.width,
        size.height,
      )
      ..lineTo(size.width, 0)
      ..close();
    canvas.drawPath(p, Paint()..color = const Color(0x2232c9ff));
    canvas.drawPath(
      Path()
        ..moveTo(size.width * .8, 0)
        ..cubicTo(
          size.width,
          size.height * .25,
          size.width * .65,
          size.height * .8,
          size.width,
          size.height * .9,
        ),
      Paint()
        ..color = const Color(0x5553e5ff)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2,
    );
  }

  @override
  bool shouldRepaint(covariant PickingHeaderWaves oldDelegate) => false;
}
