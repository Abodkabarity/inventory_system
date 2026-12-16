import 'package:flutter/material.dart';

// This value is a menu action only. It must never become a saved expiry date.
final otherExpiryMonthOption = DateTime(0);

bool isSupportedOtherExpiryMonth(DateTime month) =>
    month.year >= 1900 && month.year <= 9999;

Future<DateTime?> pickOtherExpiryMonth(
  BuildContext context, {
  required DateTime initial,
  required Color primary,
}) {
  var year = initial.year.clamp(1900, 9999);
  var choosingYear = false;
  const months = [
    'Jan',
    'Feb',
    'Mar',
    'Apr',
    'May',
    'Jun',
    'Jul',
    'Aug',
    'Sep',
    'Oct',
    'Nov',
    'Dec',
  ];
  return showDialog<DateTime>(
    context: context,
    builder: (dialogContext) => StatefulBuilder(
      builder: (context, update) => AlertDialog(
        key: const ValueKey('other-expiry-dialog'),
        backgroundColor: Colors.white,
        surfaceTintColor: Colors.transparent,
        scrollable: true,
        title: const Text('Other expiry month'),
        content: SizedBox(
          width: 336,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Text('Choose a month and year for this special case.'),
              const SizedBox(height: 12),
              Row(
                children: [
                  IconButton(
                    key: const ValueKey('other-expiry-previous-year'),
                    tooltip: 'Previous year',
                    onPressed: year > 1900 ? () => update(() => year--) : null,
                    icon: const Icon(Icons.chevron_left),
                  ),
                  Expanded(
                    child: TextButton.icon(
                      key: const ValueKey('other-expiry-year'),
                      onPressed: () =>
                          update(() => choosingYear = !choosingYear),
                      style: TextButton.styleFrom(
                        foregroundColor: Colors.black,
                      ),
                      icon: const Icon(Icons.calendar_month_outlined),
                      label: Text('$year'),
                    ),
                  ),
                  IconButton(
                    key: const ValueKey('other-expiry-next-year'),
                    tooltip: 'Next year',
                    onPressed: year < 9999 ? () => update(() => year++) : null,
                    icon: const Icon(Icons.chevron_right),
                  ),
                ],
              ),
              if (choosingYear)
                SizedBox(
                  height: 240,
                  child: YearPicker(
                    firstDate: DateTime(1900),
                    lastDate: DateTime(9999, 12),
                    selectedDate: DateTime(year),
                    onChanged: (value) => update(() {
                      year = value.year;
                      choosingYear = false;
                    }),
                  ),
                )
              else
                for (var first = 1; first <= 12; first += 3)
                  Row(
                    children: [
                      for (var month = first; month < first + 3; month++)
                        Expanded(
                          child: Padding(
                            padding: const EdgeInsets.all(3),
                            child: OutlinedButton(
                              key: ValueKey('other-expiry-month-$month'),
                              style: OutlinedButton.styleFrom(
                                padding: EdgeInsets.zero,
                                minimumSize: const Size(0, 42),
                                foregroundColor: Colors.black,
                                side: BorderSide(color: primary),
                              ),
                              onPressed: () => Navigator.pop(
                                dialogContext,
                                DateTime(year, month),
                              ),
                              child: Text(months[month - 1]),
                            ),
                          ),
                        ),
                    ],
                  ),
            ],
          ),
        ),
        actions: [
          TextButton(
            key: const ValueKey('other-expiry-cancel'),
            style: TextButton.styleFrom(foregroundColor: Colors.black),
            onPressed: () => Navigator.pop(dialogContext),
            child: const Text('Cancel'),
          ),
        ],
      ),
    ),
  );
}
