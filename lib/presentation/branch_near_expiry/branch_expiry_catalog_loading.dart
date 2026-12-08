import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import '../../domain/entities/branch_near_expiry.dart';
import 'branch_expiry_style.dart';

class BranchExpiryCatalogLoading extends StatelessWidget {
  final BranchExpiryCatalogProgress? progress;
  const BranchExpiryCatalogLoading({super.key, required this.progress});

  @override
  Widget build(BuildContext context) {
    final current = progress ?? const BranchExpiryCatalogProgress();
    final format = NumberFormat.decimalPattern('en');
    final label = current.total == null
        ? 'Getting product total…'
        : current.checking
        ? 'Checking products…'
        : 'Loading products…';
    return Semantics(
      liveRegion: true,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  '$label${current.total == null ? '' : ' ${format.format(current.loaded)} / ${format.format(current.total)}'}',
                  style: const TextStyle(color: ExpiryStyle.ink, fontSize: 12),
                ),
              ),
              if (current.percent != null)
                Text(
                  '${current.percent}%',
                  key: const ValueKey('expiry-catalog-percent'),
                  style: const TextStyle(
                    color: ExpiryStyle.ink,
                    fontWeight: FontWeight.w700,
                  ),
                ),
            ],
          ),
          const SizedBox(height: 7),
          LinearProgressIndicator(
            value: current.fraction,
            color: ExpiryStyle.primary,
            backgroundColor: ExpiryStyle.primary.withValues(alpha: .13),
            minHeight: 5,
            borderRadius: BorderRadius.circular(5),
          ),
        ],
      ),
    );
  }
}
