import 'package:flutter/material.dart';
import '../../domain/picking_live.dart';

class ReservationBadge extends StatelessWidget {
  final ReservationReadiness readiness;
  final String? section;
  final bool compact;
  const ReservationBadge({
    super.key,
    required this.readiness,
    this.section,
    this.compact = false,
  });

  @override
  Widget build(BuildContext context) {
    if (readiness == ReservationReadiness.unknown ||
        readiness == ReservationReadiness.notRequired) {
      return const SizedBox.shrink();
    }
    final ready = readiness == ReservationReadiness.ready;
    final attention = readiness == ReservationReadiness.attention;
    final foreground = ready
        ? const Color(0xff166534)
        : attention
        ? const Color(0xffb91c1c)
        : const Color(0xff92400e);
    final fill = ready
        ? const Color(0xffecfdf5)
        : attention
        ? const Color(0xfffef2f2)
        : const Color(0xfffffbeb);
    final border = ready
        ? const Color(0xff86efac)
        : attention
        ? const Color(0xfffca5a5)
        : const Color(0xfffcd34d);
    return Tooltip(
      message: ready
          ? 'Batches are prepared from available stock. Check quantities in the order.'
          : attention
          ? 'This section needs Store or Inventory review.'
          : 'Batches for this section are being reserved automatically.',
      child: Container(
        constraints: BoxConstraints(maxWidth: section == null ? 150 : 210),
        padding: EdgeInsets.symmetric(
          horizontal: compact ? 7 : 10,
          vertical: compact ? 4 : 7,
        ),
        decoration: BoxDecoration(
          color: fill,
          border: Border.all(color: border),
          borderRadius: BorderRadius.circular(10),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              ready
                  ? Icons.check_circle_outline_rounded
                  : attention
                  ? Icons.error_outline_rounded
                  : Icons.hourglass_top_rounded,
              size: compact ? 13 : 16,
              color: foreground,
            ),
            const SizedBox(width: 5),
            if (section != null) ...[
              Text(
                '$section · ',
                style: TextStyle(
                  color: foreground,
                  fontSize: compact ? 10 : 12,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ],
            Flexible(
              child: Text(
                readiness.label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  color: foreground,
                  fontSize: compact ? 11 : 12,
                  fontWeight: FontWeight.w800,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
