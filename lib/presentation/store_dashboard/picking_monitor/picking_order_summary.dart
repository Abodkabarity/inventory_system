import 'package:flutter/material.dart';

enum OrderAlert { reviews, disconnected }

/// Alert totals always cover the selected date. Only the results line is filtered.
class PickingOrderSummary extends StatelessWidget {
  final int reviewCount, visibleCount, totalCount;
  final List<String> disconnected;
  final String cycle;
  final String? filterLabel;
  final Color filterColor;
  final OrderAlert? selected;
  final ValueChanged<OrderAlert> onSelect;
  final VoidCallback onClear;
  final VoidCallback? onCurrentCycle;

  const PickingOrderSummary({
    super.key,
    required this.reviewCount,
    required this.disconnected,
    required this.visibleCount,
    required this.totalCount,
    required this.cycle,
    required this.filterLabel,
    required this.filterColor,
    required this.selected,
    required this.onSelect,
    required this.onClear,
    required this.onCurrentCycle,
  });

  @override
  Widget build(BuildContext context) {
    const purple = Color(0xff65459d);
    return LayoutBuilder(
      builder: (context, constraints) {
        final width = constraints.maxWidth;
        final scale = MediaQuery.textScalerOf(context).scale(14) / 14;
        final split =
            reviewCount > 0 && disconnected.isNotEmpty && width >= 1160 * scale;
        final alerts = [
          if (reviewCount > 0)
            _Notice(
              review: true,
              inline: split || width >= 610 * scale,
              title: reviewCount == 1
                  ? '1 section needs scan review'
                  : '$reviewCount sections need scan review',
              detail: reviewCount == 1
                  ? 'Review and approve this section to unlock its Excel export.'
                  : 'Review and approve each flagged section to unlock its Excel export.',
              action: 'Show scan reviews',
              selected: selected == OrderAlert.reviews,
              onTap: () => onSelect(OrderAlert.reviews),
            ),
          if (disconnected.isNotEmpty)
            _Notice(
              review: false,
              inline: split || width >= 460 * scale,
              title: 'Picker connection lost',
              detail: disconnected.length == 1
                  ? disconnected.first
                  : '${disconnected.length} branches affected',
              action: disconnected.length == 1
                  ? 'Show branch'
                  : 'Show branches',
              selected: selected == OrderAlert.disconnected,
              onTap: () => onSelect(OrderAlert.disconnected),
            ),
        ];

        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (alerts.isNotEmpty) ...[
              const SizedBox(height: 12),
              if (split)
                IntrinsicHeight(
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Expanded(flex: 3, child: alerts.first),
                      const SizedBox(width: 14),
                      Expanded(flex: 2, child: alerts.last),
                    ],
                  ),
                )
              else ...[
                alerts.first,
                if (alerts.length == 2) ...[
                  const SizedBox(height: 10),
                  alerts.last,
                ],
              ],
            ],
            const SizedBox(height: 16),
            Wrap(
              alignment: WrapAlignment.spaceBetween,
              crossAxisAlignment: WrapCrossAlignment.center,
              spacing: 16,
              runSpacing: 6,
              children: [
                Wrap(
                  spacing: 12,
                  runSpacing: 6,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    const Text(
                      'Branch orders',
                      style: TextStyle(
                        fontWeight: FontWeight.w800,
                        fontSize: 19,
                        color: Color(0xff27223f),
                      ),
                    ),
                    Text(
                      visibleCount == totalCount
                          ? '$totalCount total'
                          : '$visibleCount of $totalCount',
                      style: const TextStyle(
                        fontSize: 14,
                        fontWeight: FontWeight.w600,
                        color: Color(0xff58647d),
                      ),
                    ),
                    if (filterLabel != null)
                      SelectionContainer.disabled(
                        child: InputChip(
                          label: Text(filterLabel!),
                          labelStyle: Theme.of(context).textTheme.labelLarge!
                              .copyWith(
                                color: Color.lerp(
                                  filterColor,
                                  Colors.black,
                                  .24,
                                ),
                                fontSize: 13,
                                fontWeight: FontWeight.w700,
                              ),
                          backgroundColor: Color.lerp(
                            Colors.white,
                            filterColor,
                            .09,
                          ),
                          side: BorderSide(
                            color: Color.lerp(Colors.white, filterColor, .28)!,
                          ),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(9),
                          ),
                          deleteIcon: const Icon(Icons.close_rounded, size: 17),
                          deleteIconColor: filterColor,
                          deleteButtonTooltipMessage: 'Clear filter',
                          onDeleted: onClear,
                        ),
                      ),
                  ],
                ),
                Wrap(
                  spacing: 10,
                  runSpacing: 4,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const Icon(
                          Icons.date_range_outlined,
                          color: purple,
                          size: 18,
                        ),
                        const SizedBox(width: 7),
                        Flexible(
                          child: Text(
                            cycle,
                            style: const TextStyle(
                              fontSize: 13,
                              fontWeight: FontWeight.w600,
                              color: Color(0xff505a73),
                            ),
                          ),
                        ),
                      ],
                    ),
                    if (onCurrentCycle != null)
                      SelectionContainer.disabled(
                        child: TextButton.icon(
                          style: TextButton.styleFrom(foregroundColor: purple),
                          onPressed: onCurrentCycle,
                          icon: const Icon(Icons.today_outlined, size: 18),
                          label: const Text('Current cycle'),
                        ),
                      ),
                  ],
                ),
              ],
            ),
          ],
        );
      },
    );
  }
}

class _Notice extends StatelessWidget {
  final bool review, selected, inline;
  final String title, detail, action;
  final VoidCallback onTap;
  const _Notice({
    required this.inline,
    required this.review,
    required this.selected,
    required this.title,
    required this.detail,
    required this.action,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final accent = review ? const Color(0xffb42331) : const Color(0xff995006);
    final tint = review ? const Color(0xffffe4e7) : const Color(0xffffeed1);
    final border = review ? const Color(0xffefc2c9) : const Color(0xffecd1a5);
    final prominent = review && !selected;
    final button = SelectionContainer.disabled(
      child: FilledButton.icon(
        style: FilledButton.styleFrom(
          backgroundColor: prominent ? accent : Colors.white,
          foregroundColor: prominent ? Colors.white : accent,
          side: prominent ? BorderSide.none : BorderSide(color: border),
          minimumSize: const Size(0, 42),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(10),
          ),
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
          textStyle: Theme.of(context).textTheme.labelLarge!.copyWith(
            fontSize: 14,
            fontWeight: FontWeight.w700,
          ),
        ),
        onPressed: onTap,
        iconAlignment: IconAlignment.end,
        icon: Icon(
          selected ? Icons.close_rounded : Icons.arrow_forward_rounded,
          size: 18,
        ),
        label: Text(selected ? 'Show all branches' : action),
      ),
    );
    final content = Row(
      children: [
        Container(
          width: 44,
          height: 44,
          decoration: BoxDecoration(
            color: tint,
            borderRadius: BorderRadius.circular(13),
          ),
          child: Icon(
            review ? Icons.fact_check_outlined : Icons.wifi_off_rounded,
            size: 24,
            color: accent,
          ),
        ),
        const SizedBox(width: 14),
        Expanded(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                title,
                style: TextStyle(
                  fontWeight: FontWeight.w800,
                  color: accent,
                  fontSize: 17,
                  height: 1.25,
                ),
              ),
              const SizedBox(height: 4),
              Text(
                detail,
                style: const TextStyle(
                  color: Color(0xff51566b),
                  fontSize: 14,
                  height: 1.35,
                  fontWeight: FontWeight.w500,
                ),
              ),
            ],
          ),
        ),
      ],
    );
    return DecoratedBox(
      decoration: BoxDecoration(
        color: Color.lerp(Colors.white, tint, .22),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: border),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
        child: inline
            ? Row(
                children: [
                  Expanded(child: content),
                  const SizedBox(width: 16),
                  button,
                ],
              )
            : Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [content, const SizedBox(height: 12), button],
              ),
      ),
    );
  }
}
