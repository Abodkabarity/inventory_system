import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'branch_expiry_style.dart';
import 'other_expiry_month_picker.dart';

Future<DateTime?> pickExpiryMonth(
  BuildContext context, {
  required DateTime initial,
  required List<DateTime> allowedMonths,
}) => showDialog<DateTime>(
  context: context,
  builder: (context) => AlertDialog(
    scrollable: true,
    title: const Text('Choose expiry month'),
    content: SizedBox(
      width: 336,
      child: BranchExpiryMonthPicker(
        selected: initial,
        allowedMonths: allowedMonths,
        onSelected: (month) => Navigator.pop(context, month),
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Cancel'),
      ),
    ],
  ),
);

class BranchExpiryMonthPicker extends StatefulWidget {
  final DateTime selected;
  final List<DateTime> allowedMonths;
  final ValueChanged<DateTime>? onSelected;

  const BranchExpiryMonthPicker({
    super.key,
    required this.selected,
    required this.allowedMonths,
    required this.onSelected,
  });

  @override
  State<BranchExpiryMonthPicker> createState() =>
      _BranchExpiryMonthPickerState();
}

class _BranchExpiryMonthPickerState extends State<BranchExpiryMonthPicker> {
  late int _year = widget.selected.year;

  @override
  void didUpdateWidget(covariant BranchExpiryMonthPicker oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.selected != widget.selected) _year = widget.selected.year;
  }

  @override
  Widget build(BuildContext context) {
    final enabled = widget.onSelected != null;
    final years = {
      ...widget.allowedMonths.map((m) => m.year),
      widget.selected.year,
    }.toList()..sort();
    final previous = years.where((y) => y < _year).lastOrNull;
    final next = years.where((y) => y > _year).firstOrNull;
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          decoration: ExpiryStyle.card(color: ExpiryStyle.background),
          child: Row(
            children: [
              IconButton(
                tooltip: 'Previous year',
                onPressed: enabled && previous != null
                    ? () => setState(() => _year = previous)
                    : null,
                icon: const Icon(Icons.chevron_left_rounded),
              ),
              Expanded(
                child: Text(
                  '$_year',
                  textAlign: TextAlign.center,
                  style: const TextStyle(
                    fontSize: 18,
                    fontWeight: FontWeight.w700,
                    color: ExpiryStyle.ink,
                  ),
                ),
              ),
              IconButton(
                tooltip: 'Next year',
                onPressed: enabled && next != null
                    ? () => setState(() => _year = next)
                    : null,
                icon: const Icon(Icons.chevron_right_rounded),
              ),
            ],
          ),
        ),
        const SizedBox(height: 10),
        for (var first = 1; first <= 12; first += 3)
          Row(
            children: [
              for (var month = first; month < first + 3; month++) ...[
                if (month != first) const SizedBox(width: 8),
                Expanded(child: _monthButton(month)),
              ],
            ],
          ),
        TextButton.icon(
          key: const ValueKey('expiry-picker-others'),
          onPressed: !enabled
              ? null
              : () async {
                  final callback = widget.onSelected;
                  final date = await pickOtherExpiryMonth(
                    context,
                    initial: widget.selected,
                    primary: ExpiryStyle.primary,
                  );
                  if (mounted && date != null && widget.onSelected != null) {
                    callback?.call(date);
                  }
                },
          icon: const Icon(Icons.calendar_month_outlined),
          label: const Text('Others…'),
        ),
      ],
    );
  }

  Widget _monthButton(int month) {
    final date = DateTime(_year, month);
    final selected =
        _year == widget.selected.year && month == widget.selected.month;
    return Semantics(
      selected: selected,
      child: OutlinedButton(
        key: ValueKey('expiry-picker-month-$month'),
        onPressed:
            widget.onSelected == null ||
                (!widget.allowedMonths.contains(date) &&
                    date !=
                        DateTime(widget.selected.year, widget.selected.month))
            ? null
            : () => widget.onSelected!(date),
        style: OutlinedButton.styleFrom(
          padding: EdgeInsets.zero,
          minimumSize: const Size(0, 42),
          foregroundColor: ExpiryStyle.ink,
          backgroundColor: selected
              ? ExpiryStyle.primary.withValues(alpha: .2)
              : Colors.white,
          side: BorderSide(
            color: selected ? ExpiryStyle.teal : ExpiryStyle.line,
          ),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(10),
          ),
        ),
        child: Text(
          DateFormat('MMM').format(date),
          style: TextStyle(fontWeight: selected ? FontWeight.w700 : null),
        ),
      ),
    );
  }
}
