import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import '../../../core/utils/store_branch_identity_registry.dart';
import '../../../domain/entities/inventory_near_expiry.dart';
import '../../widgets/dashboard_theme.dart';
import 'inventory_near_expiry_style.dart';

Future<String?> showInventoryExpiryBranches(
  BuildContext context,
  InventoryExpiryReport report, {
  bool unfinishedOnly = false,
  Future<void> Function(InventoryExpiryBranch)? onReopen,
}) => showDialog<String>(
  context: context,
  builder: (_) => _BranchesDialog(
    report: report,
    unfinishedOnly: unfinishedOnly,
    onReopen: onReopen,
  ),
);

class _BranchesDialog extends StatefulWidget {
  const _BranchesDialog({
    required this.report,
    required this.unfinishedOnly,
    this.onReopen,
  });
  final Future<void> Function(InventoryExpiryBranch)? onReopen;
  final InventoryExpiryReport report;
  final bool unfinishedOnly;
  @override
  State<_BranchesDialog> createState() => _BranchesDialogState();
}

class _BranchesDialogState extends State<_BranchesDialog> {
  String _query = '';
  late String _filter = widget.unfinishedOnly ? 'Unfinished' : 'All';
  final _search = TextEditingController();
  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => ValueListenableBuilder(
    valueListenable: StoreBranchIdentityRegistry.groups,
    builder: (context, _, _) {
      final report = widget.report;
      final rows = report.branches
          .where(
            (b) =>
                (_filter == 'All' ||
                    (_filter == 'Unfinished'
                        ? b.status != NearExpiryBranchStatus.confirmed
                        : b.status.label == _filter)) &&
                StoreBranchIdentityRegistry.displayName(
                  b.name,
                ).toLowerCase().contains(_query),
          )
          .toList();
      return Dialog(
        key: const ValueKey('inventory-expiry-branches-dialog'),
        backgroundColor: Colors.white,
        surfaceTintColor: Colors.transparent,
        insetPadding: const EdgeInsets.all(16),
        clipBehavior: Clip.antiAlias,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
        child: SizedBox(
          width: 1000,
          height: math.min(650, MediaQuery.sizeOf(context).height - 48),
          child: Column(
            children: [
              DashboardWaveHeader(
                modal: true,
                palette: InventoryExpiryStyle.palette,
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(22, 16, 12, 16),
                  child: Row(
                    children: [
                      const Icon(
                        Icons.storefront_outlined,
                        color: Colors.white,
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            const Text(
                              'Branch status',
                              style: TextStyle(
                                color: Colors.white,
                                fontSize: 21,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                            Text(
                              '${DateFormat('MMMM yyyy').format(report.month)} · ${report.count(NearExpiryBranchStatus.confirmed)} of ${report.branches.length} confirmed',
                              style: const TextStyle(
                                color: Color(0xFFDBEDFA),
                                fontSize: 12,
                              ),
                            ),
                          ],
                        ),
                      ),
                      IconButton(
                        tooltip: 'Close',
                        onPressed: () => Navigator.pop(context),
                        icon: const Icon(Icons.close, color: Colors.white),
                      ),
                    ],
                  ),
                ),
              ),
              Padding(
                padding: const EdgeInsets.all(16),
                child: Column(
                  children: [
                    TextField(
                      key: const ValueKey('inventory-expiry-branch-search'),
                      controller: _search,
                      decoration: InventoryExpiryStyle.input(
                        'Find a branch…',
                        Icons.search,
                      ),
                      onChanged: (v) =>
                          setState(() => _query = v.trim().toLowerCase()),
                    ),
                    const SizedBox(height: 12),
                    Align(
                      alignment: Alignment.centerLeft,
                      child: Wrap(
                        spacing: 8,
                        runSpacing: 6,
                        children: [
                          for (final filter in const [
                            'All',
                            'Confirmed',
                            'Unfinished',
                            'In progress',
                            'Not started',
                          ])
                            ChoiceChip(
                              label: Text(filter),
                              selected: _filter == filter,
                              selectedColor: const Color(0xFFDEEFFB),
                              labelStyle: const TextStyle(
                                color: Colors.black,
                                fontSize: 12,
                              ),
                              onSelected: (_) =>
                                  setState(() => _filter = filter),
                            ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
              const Divider(height: 1),
              Expanded(
                child: rows.isEmpty
                    ? const Center(
                        child: Text('No branches match your search.'),
                      )
                    : ListView.separated(
                        key: const ValueKey('inventory-expiry-branch-list'),
                        itemCount: rows.length,
                        separatorBuilder: (_, _) => const Divider(height: 1),
                        itemBuilder: (context, i) {
                          final branch = rows[i];
                          final confirmed =
                              branch.status == NearExpiryBranchStatus.confirmed;
                          final color = confirmed
                              ? const Color(0xFF12805D)
                              : branch.status ==
                                    NearExpiryBranchStatus.inProgress
                              ? const Color(0xFFB47717)
                              : InventoryExpiryStyle.muted;
                          final time = branch.confirmedAt?.toUtc().add(
                            const Duration(hours: 4),
                          );
                          return ListTile(
                            key: ValueKey(
                              'inventory-expiry-branch-${branch.name}',
                            ),
                            onTap: confirmed
                                ? () => Navigator.pop(context, branch.name)
                                : null,
                            contentPadding: const EdgeInsets.symmetric(
                              horizontal: 20,
                              vertical: 5,
                            ),
                            leading: CircleAvatar(
                              radius: 19,
                              backgroundColor: color.withValues(alpha: .10),
                              child: Icon(
                                confirmed
                                    ? Icons.check_circle_outline
                                    : Icons.storefront_outlined,
                                size: 20,
                                color: color,
                              ),
                            ),
                            title: Text(
                              StoreBranchIdentityRegistry.displayName(
                                branch.name,
                              ),
                              style: const TextStyle(
                                fontSize: 14,
                                color: Colors.black,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                            subtitle: Text(
                              [
                                if (confirmed && time != null)
                                  'Confirmed ${DateFormat('dd MMM · HH:mm').format(time)} UAE'
                                else if (branch.status ==
                                    NearExpiryBranchStatus.inProgress)
                                  '${branch.projectCount} project(s) · Waiting for Confirm month'
                                else
                                  'No Near Check project for this month',
                                if (!branch.active) 'Inactive branch',
                              ].join(' · '),
                              style: const TextStyle(
                                fontSize: 11,
                                color: InventoryExpiryStyle.muted,
                              ),
                            ),
                            trailing: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                if (confirmed && widget.onReopen != null)
                                  if (MediaQuery.sizeOf(context).width < 600)
                                    IconButton(
                                      key: ValueKey(
                                        'inventory-expiry-reopen-${branch.name}',
                                      ),
                                      tooltip: 'Reopen month',
                                      onPressed: () async {
                                        Navigator.pop(context);
                                        await widget.onReopen!(branch);
                                      },
                                      icon: const Icon(
                                        Icons.lock_open_outlined,
                                        color: Colors.black,
                                        size: 20,
                                      ),
                                    )
                                  else
                                    TextButton.icon(
                                      key: ValueKey(
                                        'inventory-expiry-reopen-${branch.name}',
                                      ),
                                      onPressed: () async {
                                        Navigator.pop(context);
                                        await widget.onReopen!(branch);
                                      },
                                      style: TextButton.styleFrom(
                                        foregroundColor: Colors.black,
                                        visualDensity: VisualDensity.compact,
                                      ),
                                      icon: const Icon(
                                        Icons.lock_open_outlined,
                                        size: 17,
                                      ),
                                      label: const Text('Reopen month'),
                                    ),
                                Container(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 10,
                                    vertical: 6,
                                  ),
                                  decoration: BoxDecoration(
                                    color: color.withValues(alpha: .09),
                                    borderRadius: BorderRadius.circular(8),
                                  ),
                                  child: Text(
                                    branch.status.label,
                                    style: TextStyle(
                                      color: color,
                                      fontWeight: FontWeight.w600,
                                      fontSize: 11,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          );
                        },
                      ),
              ),
              const Divider(height: 1),
              const Padding(
                padding: EdgeInsets.all(14),
                child: Text(
                  'Select a confirmed branch to view its products. Other branches remain pending until Confirm month.',
                  style: TextStyle(
                    fontSize: 11,
                    color: InventoryExpiryStyle.muted,
                  ),
                ),
              ),
            ],
          ),
        ),
      );
    },
  );
}
