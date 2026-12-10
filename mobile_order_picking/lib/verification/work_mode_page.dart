import 'package:flutter/material.dart';

class WorkModePage extends StatelessWidget {
  final VoidCallback onPrepare, onVerify, onLogout;
  const WorkModePage({
    super.key,
    required this.onPrepare,
    required this.onVerify,
    required this.onLogout,
  });
  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      title: const Text('Store workspace'),
      actions: [
        IconButton(
          tooltip: 'Logout',
          onPressed: onLogout,
          icon: const Icon(Icons.logout),
        ),
      ],
    ),
    body: Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 650),
        child: ListView(
          shrinkWrap: true,
          padding: const EdgeInsets.all(24),
          children: [
            const Text(
              'Choose your work',
              style: TextStyle(
                color: Colors.black,
                fontSize: 30,
                fontWeight: FontWeight.w800,
              ),
            ),
            const SizedBox(height: 10),
            const Text(
              'Preparation and verification are handled by different people.',
              style: TextStyle(fontSize: 16, color: Color(0xff53677a)),
            ),
            const SizedBox(height: 30),
            _card(
              'Order Preparation',
              'Open submitted orders, scan products and prepare reserved batches.',
              Icons.inventory_2_outlined,
              const Color(0xff196be1),
              onPrepare,
            ),
            const SizedBox(height: 22),
            _card(
              'Verification Scanning',
              'Independently scan prepared products and enter your counted quantities.',
              Icons.fact_check_outlined,
              const Color(0xff087e8b),
              onVerify,
            ),
          ],
        ),
      ),
    ),
  );
  Widget _card(
    String title,
    String text,
    IconData icon,
    Color color,
    VoidCallback tap,
  ) => Container(
    decoration: BoxDecoration(
      borderRadius: BorderRadius.circular(26),
      boxShadow: [
        BoxShadow(
          color: color.withValues(alpha: .18),
          blurRadius: 20,
          offset: const Offset(0, 9),
        ),
      ],
    ),
    child: Material(
      color: Colors.white,
      borderRadius: BorderRadius.circular(26),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: tap,
        child: Container(
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(26),
            border: Border.all(color: color.withValues(alpha: .25)),
            gradient: LinearGradient(
              colors: [Colors.white, color.withValues(alpha: .06)],
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
            ),
          ),
          padding: const EdgeInsets.all(23),
          child: Row(
            children: [
              Container(
                padding: const EdgeInsets.all(16),
                decoration: BoxDecoration(
                  color: color.withValues(alpha: .12),
                  borderRadius: BorderRadius.circular(20),
                ),
                child: Icon(icon, color: color, size: 32),
              ),
              const SizedBox(width: 18),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      style: const TextStyle(
                        color: Colors.black,
                        fontSize: 21,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                    const SizedBox(height: 8),
                    Text(
                      text,
                      style: const TextStyle(
                        color: Color(0xff526677),
                        height: 1.45,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              Icon(Icons.arrow_forward, color: color),
            ],
          ),
        ),
      ),
    ),
  );
}
