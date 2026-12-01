import 'package:flutter/material.dart';

import '../../../core/config/additional_order_closure.dart';

class StoreClosedDialog extends StatelessWidget {
  const StoreClosedDialog({super.key});

  @override
  Widget build(BuildContext context) {
    const purple = Color(0xFF6741B5);
    const ink = Color(0xFF202536);
    return Dialog(
      backgroundColor: Colors.white,
      surfaceTintColor: Colors.transparent,
      insetPadding: const EdgeInsets.symmetric(horizontal: 20, vertical: 24),
      constraints: const BoxConstraints(maxWidth: 460),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(24)),
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Container(
                  width: 48,
                  height: 48,
                  decoration: BoxDecoration(
                    color: purple,
                    borderRadius: BorderRadius.circular(15),
                  ),
                  child: const Icon(
                    Icons.storefront_outlined,
                    color: Colors.white,
                    size: 27,
                  ),
                ),
                const SizedBox(width: 14),
                const Expanded(
                  child: Text(
                    AdditionalOrderClosure.title,
                    style: TextStyle(
                      color: purple,
                      fontSize: 26,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 16),
            const Text(
              'Additional orders are temporarily unavailable.',
              style: TextStyle(
                fontSize: 15,
                height: 1.5,
                color: Color(0xFF62697A),
              ),
            ),
            const SizedBox(height: 20),
            Container(
              padding: const EdgeInsets.all(16),
              decoration: BoxDecoration(
                color: const Color(0xFFF7F8FB),
                borderRadius: BorderRadius.circular(16),
                border: Border.all(color: const Color(0xFFE8EBF1)),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text(
                    'STORE CLOSED ON',
                    style: TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.w700,
                      letterSpacing: 1,
                      color: Color(0xFF737B8D),
                    ),
                  ),
                  for (final day in AdditionalOrderClosure.closedDays) ...[
                    const SizedBox(height: 10),
                    Text(
                      day,
                      style: const TextStyle(
                        fontSize: 15,
                        height: 1.4,
                        color: ink,
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                  ],
                ],
              ),
            ),
            const SizedBox(height: 12),
            Container(
              padding: const EdgeInsets.all(16),
              decoration: BoxDecoration(
                color: const Color(0xFFEDF8F2),
                borderRadius: BorderRadius.circular(16),
                border: Border.all(color: const Color(0xFFCCE8D8)),
              ),
              child: const Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Icon(
                        Icons.event_available_outlined,
                        size: 18,
                        color: Color(0xFF237B50),
                      ),
                      SizedBox(width: 7),
                      Expanded(
                        child: Text(
                          'ADDITIONAL ORDERS REOPEN',
                          style: TextStyle(
                            fontSize: 11,
                            fontWeight: FontWeight.w700,
                            letterSpacing: 0.6,
                            color: Color(0xFF237B50),
                          ),
                        ),
                      ),
                    ],
                  ),
                  SizedBox(height: 9),
                  Text(
                    AdditionalOrderClosure.reopeningDate,
                    style: TextStyle(
                      fontSize: 20,
                      height: 1.4,
                      fontWeight: FontWeight.w800,
                      color: Color(0xFF165E3B),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 22),
            Align(
              alignment: Alignment.centerRight,
              child: FilledButton(
                style: FilledButton.styleFrom(
                  backgroundColor: purple,
                  foregroundColor: Colors.white,
                  padding: const EdgeInsets.symmetric(
                    horizontal: 28,
                    vertical: 16,
                  ),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(12),
                  ),
                ),
                onPressed: () => Navigator.pop(context),
                child: const Text('Got it'),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
