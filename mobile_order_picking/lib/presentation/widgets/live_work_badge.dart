import 'package:flutter/material.dart';

class LiveWorkBadge extends StatelessWidget {
  static const activeForeground = Color(0xff166534);
  final String text;
  final bool active;
  final bool compact;
  final String? detail;
  final bool completed;
  final bool partial;
  final IconData? icon;
  const LiveWorkBadge({
    super.key,
    required this.text,
    this.active = true,
    this.compact = false,
    this.detail,
    this.completed = false,
    this.partial = false,
    this.icon,
  });
  @override
  Widget build(BuildContext context) {
    final foreground = partial
        ? const Color(0xff9a3412)
        : completed
        ? const Color(0xff1d4ed8)
        : active
        ? activeForeground
        : Colors.blueGrey.shade700;
    final fill = partial
        ? const Color(0xfffff7ed)
        : completed
        ? const Color(0xffeff6ff)
        : active
        ? const Color(0xffdcfce7)
        : const Color(0xffedf3fa);
    final border = partial
        ? const Color(0xfffdba74)
        : completed
        ? const Color(0xff93c5fd)
        : active
        ? const Color(0xff86efac)
        : const Color(0xffdae4ef);
    final badge = Container(
      padding: EdgeInsets.symmetric(
        horizontal: compact ? 7 : 10,
        vertical: compact ? 4 : 7,
      ),
      decoration: BoxDecoration(
        color: fill,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: border),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (!compact) ...[
            Icon(
              icon ??
                  (partial
                      ? Icons.pie_chart_outline
                      : completed
                      ? Icons.task_alt
                      : active
                      ? Icons.timelapse_rounded
                      : Icons.sync_rounded),
              size: 15,
              color: foreground,
            ),
            const SizedBox(width: 6),
          ],
          Flexible(
            child: Text(
              text,
              maxLines: compact ? 2 : null,
              overflow: compact ? TextOverflow.ellipsis : null,
              style: TextStyle(
                fontSize: compact ? 11 : 12,
                fontWeight: FontWeight.w800,
                color: foreground,
              ),
            ),
          ),
        ],
      ),
    );
    if (detail == null || detail!.isEmpty) return badge;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        badge,
        const SizedBox(width: 7),
        Flexible(
          child: Text(
            detail!,
            style: const TextStyle(color: Colors.black, fontSize: 12),
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
          ),
        ),
      ],
    );
  }
}
