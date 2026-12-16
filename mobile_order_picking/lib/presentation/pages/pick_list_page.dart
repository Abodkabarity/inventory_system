import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';

import '../../core/app_theme.dart';
import '../../core/store_branch_identity_registry.dart';
import '../../domain/batch_pick.dart';
import '../../domain/entities.dart';
import '../../domain/offline_picking.dart';
import '../../domain/preparation_recovery.dart';
import '../../domain/scanner_result.dart';
import '../bloc/mobile_order_bloc.dart';
import '../widgets/batch_pick_dialog.dart';
import '../widgets/picking_highlights.dart';
import '../widgets/picking_outcome_style.dart';
import '../widgets/picking_snack_bar.dart';
import 'scanner_page.dart';

enum _ProductFilter {
  all('All', 'All', null),
  unreadable('Barcode unreadable', 'Unreadable', PickOutcome.barcodeUnreadable),
  notFound('Not found', 'Not found', PickOutcome.notFound);

  const _ProductFilter(this.label, this.shortLabel, this.outcome);
  final String label;
  final String shortLabel;
  final PickOutcome? outcome;
}

class PickListPage extends StatefulWidget {
  final Widget Function(MobileOrderItem item)? scannerBuilder;
  const PickListPage({super.key, this.scannerBuilder});

  @override
  State<PickListPage> createState() => _PickListPageState();
}

class _PickListPageState extends State<PickListPage> {
  final query = TextEditingController();
  _ProductFilter productFilter = _ProductFilter.all;
  bool scanning = false;
  bool working = false;
  bool uploadConfirming = false;

  Future<void> _upload(
    MobileOrderState workspace, {
    required bool finishing,
  }) async {
    if (uploadConfirming ||
        working ||
        scanning ||
        workspace.busyMessage.isNotEmpty ||
        workspace.leaseLost) {
      return;
    }
    final bloc = context.read<MobileOrderBloc>();
    setState(() => uploadConfirming = true);
    try {
      if (finishing) {
        final confirmed = await showDialog<bool>(
          context: context,
          builder: (ctx) => AlertDialog(
            backgroundColor: Colors.white,
            surfaceTintColor: Colors.transparent,
            title: const Text('Finish preparation?'),
            content: const Text(
              'Confirm this section is fully prepared. Upload the saved results and allow the verifier to finish scanning.',
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(ctx, false),
                child: const Text('Keep preparing'),
              ),
              FilledButton(
                style: FilledButton.styleFrom(
                  backgroundColor: AppTheme.blue,
                  foregroundColor: Colors.white,
                ),
                onPressed: () => Navigator.pop(ctx, true),
                child: const Text('Finish & upload'),
              ),
            ],
          ),
        );
        if (confirmed != true) return;
      }
      if (_currentWorkspace(workspace)) bloc.add(CategorySubmitted());
    } finally {
      if (mounted) setState(() => uploadConfirming = false);
    }
  }

  bool _currentWorkspace(MobileOrderState workspace) {
    if (!mounted) return false;
    final current = context.read<MobileOrderBloc>().state;
    return current.status == MobileOrderStatus.picking &&
        !current.leaseLost &&
        current.categoryLease?.id == workspace.categoryLease?.id &&
        current.selectedCategory == workspace.selectedCategory &&
        current.selectedBranch == workspace.selectedBranch &&
        current.date == workspace.date &&
        current.pickerName == workspace.pickerName;
  }

  Future<void> _openItem(
    MobileOrderItem item,
    MobileOrderState workspace,
  ) async {
    if (scanning ||
        working ||
        workspace.busyMessage.isNotEmpty ||
        workspace.leaseLost) {
      return;
    }
    final bloc = context.read<MobileOrderBloc>();
    scanning = true;
    try {
      final scanned = await Navigator.of(context).push<ScannerResult>(
        MaterialPageRoute(
          builder: (_) =>
              widget.scannerBuilder?.call(item) ?? ScannerPage(item: item),
        ),
      );
      if (scanned == null || !_currentWorkspace(workspace)) {
        return;
      }
      setState(() => working = true);
      BatchWorkspace response;
      if (scanned.kind == ScannerResultKind.matched) {
        response = await bloc.repository.batchAction(
          action: 'scan_reserve',
          branch: workspace.selectedBranch,
          date: workspace.date,
          category: workspace.selectedCategory!,
          pickerName: workspace.pickerName,
          itemCode: item.itemCode,
          barcode: scanned.barcode,
          revision: workspace.batchPicks[item.itemCode]?.revision ?? 0,
        );
        if (!mounted || !_currentWorkspace(workspace)) return;
        bloc.add(BatchWorkspaceChanged(workspace, response));
        setState(() => working = false);
        final confirmed = await showDialog<BatchWorkspace>(
          context: context,
          barrierDismissible: false,
          builder: (_) => BatchPickDialog(
            item: item,
            maxOfflineQty: bloc.repository is OfflinePicking
                ? (bloc.repository as OfflinePicking).offlineLimit(
                    item.itemCode,
                  )
                : null,
            batchBudget: bloc.repository is OfflinePicking
                ? (bloc.repository as OfflinePicking).offlineBatchPlan(
                    item.itemCode,
                  )
                : null,
            workspace: workspace,
            repository: bloc.repository,
            reservation: response,
            scannedBarcode: scanned.barcode,
            isWorkspaceCurrent: () => _currentWorkspace(workspace),
            onSessionArchived: () => bloc.add(
              PreparationSessionArchived(workspace.categoryLease!.id),
            ),
          ),
        );
        if (confirmed != null && mounted && _currentWorkspace(workspace)) {
          bloc.add(BatchWorkspaceChanged(workspace, confirmed));
          final saved = confirmed.line;
          final before = response.line;
          final changed =
              saved != null &&
              saved.status == 'confirmed' &&
              (saved.revision != before?.revision ||
                  saved.qty != before?.qty ||
                  saved.notFound != before?.notFound ||
                  saved.barcodeUnreadable != before?.barcodeUnreadable);
          if (changed) {
            showPickingSnackBar(
              ScaffoldMessenger.of(context),
              saved.notFound
                  ? 'Saved: Not found (Qty 0). Upload to sync.'
                  : saved.barcodeUnreadable
                  ? 'Qty saved: ${saved.qty}. Barcode unreadable - Store review required.'
                  : 'Qty saved: ${saved.qty}. Upload to sync.',
              success: true,
            );
          } else if (saved != null &&
              (saved.status != 'reconciled' || saved.qty == 0) &&
              saved.confirmed) {
            showPickingSnackBar(
              ScaffoldMessenger.of(context),
              'Qty unchanged: ${saved.qty}.',
              success: true,
            );
          }
        }
      } else {
        if (!mounted || !_currentWorkspace(workspace)) return;
        final previous = workspace.batchPicks[item.itemCode];
        response = await bloc.repository.batchAction(
          action: scanned.kind == ScannerResultKind.notFound
              ? 'not_found'
              : 'barcode_unreadable',
          branch: workspace.selectedBranch,
          date: workspace.date,
          category: workspace.selectedCategory!,
          pickerName: workspace.pickerName,
          itemCode: item.itemCode,
          revision: previous?.revision ?? 0,
        );
        if (mounted && _currentWorkspace(workspace)) {
          bloc.add(BatchWorkspaceChanged(workspace, response));
          showPickingSnackBar(
            ScaffoldMessenger.of(context),
            scanned.kind == ScannerResultKind.barcodeUnreadable
                ? 'Saved: Barcode unreadable. Store review required.'
                : 'Saved: Not found. Upload to sync.',
            success: true,
          );
        }
      }
    } catch (e) {
      if (e is PreparationArchived) {
        bloc.add(PreparationSessionArchived(workspace.categoryLease!.id));
        return;
      }
      if (mounted && _currentWorkspace(workspace)) {
        final message = e
            .toString()
            .replaceFirst(RegExp(r'^Exception:\s*'), '')
            .replaceFirst(RegExp(r'^PostgrestException\(message:\s*'), '')
            .split(', code:')
            .first;
        showPickingSnackBar(ScaffoldMessenger.of(context), message);
        bloc.add(
          BatchPicksRequested(),
        ); // Read recovery only; never blindly repeat a write.
      }
    } finally {
      scanning = false;
      if (mounted) setState(() => working = false);
    }
  }

  @override
  void dispose() {
    query.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        leading: IconButton(
          onPressed: () {
            context.read<MobileOrderBloc>().add(BackToCategorySelection());
          },
          icon: const Icon(Icons.arrow_back),
        ),
        actions: [
          IconButton(
            tooltip: 'Refresh server picks',
            onPressed: () =>
                context.read<MobileOrderBloc>().add(BatchPicksRequested()),
            icon: const Icon(Icons.refresh),
          ),
        ],
        title: BlocBuilder<MobileOrderBloc, MobileOrderState>(
          builder: (context, state) {
            return Text('${state.selectedCategory?.label ?? ''} Picking');
          },
        ),
      ),
      body: BlocBuilder<MobileOrderBloc, MobileOrderState>(
        builder: (context, state) {
          final all = state.visibleItems;
          final q = query.text.trim().toLowerCase();
          final rows = all.where((item) {
            if (productFilter != _ProductFilter.all &&
                state.batchPicks[item.itemCode]?.outcome !=
                    productFilter.outcome) {
              return false;
            }
            return q.isEmpty ||
                item.itemCode.toLowerCase().contains(q) ||
                item.itemName.toLowerCase().contains(q) ||
                item.barcode.toLowerCase().contains(q);
          }).toList();
          final counts = {
            for (final filter in _ProductFilter.values)
              filter: filter == _ProductFilter.all
                  ? all.length
                  : all
                        .where(
                          (item) =>
                              state.batchPicks[item.itemCode]?.outcome ==
                              filter.outcome,
                        )
                        .length,
          };
          final filterColor = productFilter.outcome == null
              ? AppTheme.deepBlue
              : PickingOutcomeStyle.forOutcome(
                  productFilter.outcome!,
                ).foreground;

          return Stack(
            children: [
              Column(
                children: [
                  _TopProgress(state: state),
                  if (context.read<MobileOrderBloc>().repository
                          is OfflinePicking &&
                      (context.read<MobileOrderBloc>().repository
                              as OfflinePicking)
                          .offlineReady)
                    const Padding(
                      padding: EdgeInsets.symmetric(
                        horizontal: 16,
                        vertical: 4,
                      ),
                      child: Text(
                        'Downloaded  |  Scan an d save on device  |  Internet required for upload',
                        style: TextStyle(
                          fontSize: 11,
                          color: Color(0xff526079),
                        ),
                      ),
                    ),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(14, 8, 14, 10),
                    child: Row(
                      children: [
                        Expanded(
                          child: TextField(
                            controller: query,
                            onChanged: (_) => setState(() {}),
                            decoration: const InputDecoration(
                              hintText: 'Search item, code, or barcode...',
                              prefixIcon: Icon(Icons.search),
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        PopupMenuButton<_ProductFilter>(
                          key: const ValueKey('preparation-product-filter'),
                          tooltip: 'Filter products: ${productFilter.label}',
                          initialValue: productFilter,
                          color: Colors.white,
                          surfaceTintColor: Colors.transparent,
                          position: PopupMenuPosition.under,
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(16),
                          ),
                          onSelected: (value) =>
                              setState(() => productFilter = value),
                          itemBuilder: (_) => [
                            for (final filter in _ProductFilter.values)
                              PopupMenuItem(
                                value: filter,
                                key: ValueKey(
                                  'preparation-filter-${filter.name}',
                                ),
                                child: Row(
                                  children: [
                                    Icon(
                                      filter == productFilter
                                          ? Icons.check_circle_rounded
                                          : filter.outcome == null
                                          ? Icons.list_alt_rounded
                                          : PickingOutcomeStyle.forOutcome(
                                              filter.outcome!,
                                            ).icon,
                                      color: filter.outcome == null
                                          ? AppTheme.deepBlue
                                          : PickingOutcomeStyle.forOutcome(
                                              filter.outcome!,
                                            ).foreground,
                                      size: 22,
                                    ),
                                    const SizedBox(width: 10),
                                    Expanded(child: Text(filter.label)),
                                    const SizedBox(width: 12),
                                    Text('${counts[filter]}'),
                                  ],
                                ),
                              ),
                          ],
                          child: Container(
                            width: 136,
                            constraints: const BoxConstraints(minHeight: 56),
                            padding: const EdgeInsets.symmetric(
                              horizontal: 10,
                              vertical: 14,
                            ),
                            decoration: BoxDecoration(
                              color: productFilter.outcome == null
                                  ? const Color(0xffeef7fd)
                                  : PickingOutcomeStyle.forOutcome(
                                      productFilter.outcome!,
                                    ).background,
                              borderRadius: BorderRadius.circular(18),
                              border: Border.all(
                                color: filterColor.withValues(alpha: .3),
                              ),
                            ),
                            child: Row(
                              children: [
                                Icon(
                                  Icons.filter_alt_outlined,
                                  color: filterColor,
                                  size: 20,
                                ),
                                const SizedBox(width: 6),
                                Expanded(
                                  child: Text(
                                    productFilter.shortLabel,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                      color: filterColor,
                                      fontWeight: FontWeight.w700,
                                      fontSize: 13,
                                    ),
                                  ),
                                ),
                                Icon(
                                  Icons.expand_more_rounded,
                                  color: filterColor,
                                  size: 18,
                                ),
                              ],
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                  Expanded(
                    child: rows.isEmpty
                        ? Center(
                            child: SingleChildScrollView(
                              padding: const EdgeInsets.all(24),
                              child: Column(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  const Icon(
                                    Icons.search_off_rounded,
                                    size: 36,
                                    color: AppTheme.navy,
                                  ),
                                  const SizedBox(height: 10),
                                  const Text(
                                    'No products match.',
                                    textAlign: TextAlign.center,
                                  ),
                                  if (q.isNotEmpty ||
                                      productFilter != _ProductFilter.all)
                                    TextButton.icon(
                                      onPressed: () => setState(() {
                                        query.clear();
                                        productFilter = _ProductFilter.all;
                                      }),
                                      icon: const Icon(Icons.restart_alt),
                                      label: const Text('Show all products'),
                                    ),
                                ],
                              ),
                            ),
                          )
                        : ListView.separated(
                            padding: const EdgeInsets.fromLTRB(14, 0, 14, 100),
                            itemCount: rows.length,
                            separatorBuilder: (_, _) =>
                                const SizedBox(height: 10),
                            itemBuilder: (context, index) {
                              final item = rows[index];
                              return _PickItemCard(
                                item: item,
                                key: ValueKey('pick_${item.itemCode}'),
                                batchPick: state.batchPicks[item.itemCode],
                                onTap: () => _openItem(item, state),
                              );
                            },
                          ),
                  ),
                ],
              ),
              if (working)
                Positioned.fill(
                  child: ColoredBox(
                    color: Colors.white70,
                    child: const Center(
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          CircularProgressIndicator(),
                          SizedBox(height: 12),
                          Text(
                            'Securing batch Qty...',
                            style: TextStyle(fontWeight: FontWeight.w800),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
            ],
          );
        },
      ),
      bottomNavigationBar: BlocBuilder<MobileOrderBloc, MobileOrderState>(
        builder: (context, state) {
          final sending = state.busyMessage.isNotEmpty;
          final busy = sending || working || scanning || uploadConfirming;
          final pickedCount = state.visibleItems
              .where((e) => state.batchPicks[e.itemCode]?.confirmed == true)
              .length;
          final pendingUpload = state.visibleItems.any(
            (item) => state.batchPicks[item.itemCode]?.status == 'confirmed',
          );
          final pendingCount = state.visibleItems
              .where((i) => state.batchPicks[i.itemCode]?.status == 'confirmed')
              .length;
          final finishing =
              state.visibleItems.isNotEmpty &&
              pickedCount == state.visibleItems.length;
          final updating = state.batchPicks.values.any(
            (l) => l.pendingUpdate && !l.uploaded,
          );
          return SafeArea(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(14, 8, 14, 14),
              child: ElevatedButton.icon(
                onPressed: pendingUpload && !busy
                    ? () => _upload(state, finishing: finishing)
                    : null,
                icon: sending
                    ? const SizedBox(
                        width: 18,
                        height: 18,
                        child: CircularProgressIndicator(
                          strokeWidth: 2.4,
                          color: Colors.white,
                        ),
                      )
                    : Icon(Icons.cloud_upload_outlined),
                label: Text(
                  sending
                      ? 'Submitting...'
                      : pickedCount > 0 && !pendingUpload
                      ? 'Uploaded'
                      : pickedCount > 0
                      ? finishing
                            ? 'Finish & upload ($pendingCount)'
                            : updating
                            ? 'Upload updates ($pendingCount)'
                            : 'Upload completed items ($pendingCount)'
                      : 'Complete at least one item',
                ),
              ),
            ),
          );
        },
      ),
    );
  }
}

class _TopProgress extends StatelessWidget {
  final MobileOrderState state;

  const _TopProgress({required this.state});

  @override
  Widget build(BuildContext context) {
    final total = state.visibleItems.length;
    final done = state.visibleItems
        .where((e) => state.batchPicks[e.itemCode]?.confirmed == true)
        .length;
    final progress = total == 0 ? 0.0 : done / total;

    return Container(
      margin: const EdgeInsets.fromLTRB(14, 4, 14, 8),
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        gradient: const LinearGradient(
          colors: [AppTheme.blue, AppTheme.deepBlue],
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
        ),
        borderRadius: BorderRadius.circular(24),
      ),
      child: Row(
        children: [
          Container(
            width: 54,
            height: 54,
            decoration: BoxDecoration(
              color: Colors.white.withValues(alpha: 0.18),
              borderRadius: BorderRadius.circular(18),
            ),
            child: const Icon(
              Icons.qr_code_scanner,
              color: Colors.white,
              size: 30,
            ),
          ),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '${StoreBranchIdentityRegistry.displayName(state.selectedBranch)} - ${state.selectedCategory?.label}',
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 18,
                    fontWeight: FontWeight.w900,
                  ),
                ),
                const SizedBox(height: 8),
                LinearProgressIndicator(
                  value: progress,
                  minHeight: 8,
                  borderRadius: BorderRadius.circular(20),
                  backgroundColor: Colors.white24,
                  valueColor: const AlwaysStoppedAnimation<Color>(Colors.white),
                ),
                const SizedBox(height: 6),
                Text(
                  '$done of $total completed · ${total - done} left',
                  style: const TextStyle(
                    color: Colors.white,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _PickItemCard extends StatelessWidget {
  final MobileOrderItem item;
  final BatchPick? batchPick;
  final VoidCallback onTap;

  const _PickItemCard({
    super.key,
    required this.item,
    required this.batchPick,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final outcome = batchPick?.outcome ?? PickOutcome.pending;
    final completed = outcome != PickOutcome.pending;
    final style = PickingOutcomeStyle.forOutcome(outcome);
    final supplier = item.supplier.length > 18
        ? item.supplier.substring(0, 18)
        : item.supplier;
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(22),
      child: Ink(
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          color: style.background,
          borderRadius: BorderRadius.circular(22),
          border: Border.all(color: style.border, width: completed ? 2 : 1),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Tooltip(
                        message: item.itemName,
                        child: Text(
                          item.itemName,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontSize: 19,
                            height: 1.15,
                            color: AppTheme.navy,
                            fontWeight: FontWeight.w900,
                          ),
                        ),
                      ),
                      if (item.pickCategory == PickCategory.medicine &&
                          supplier.trim().isNotEmpty) ...[
                        const SizedBox(height: 4),
                        Tooltip(
                          message: item.supplier,
                          child: Text(
                            'Supplier: $supplier',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 12,
                              color: Colors.blueGrey.shade700,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
                const SizedBox(width: 12),
                PickingQtyHighlight(qty: item.expectedQty, compact: true),
              ],
            ),
            if (batchPick != null && batchPick!.active) ...[
              const SizedBox(height: 7),
              Row(
                children: [
                  Icon(
                    completed ? style.icon : Icons.inventory_2_outlined,
                    color: style.foreground,
                    size: 17,
                  ),
                  const SizedBox(width: 5),
                  Text(
                    completed
                        ? '${style.label} · ${batchPick!.qty} / ${item.expectedQty}'
                        : 'Reserved · Qty ${batchPick!.qty}',
                    style: TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w800,
                      color: style.foreground,
                    ),
                  ),
                  if (completed && batchPick!.preparedBy.isNotEmpty) ...[
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        'Prepared by ${batchPick!.preparedBy}',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 12,
                          color: style.foreground,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                  ],
                ],
              ),
            ],
            const SizedBox(height: 5),
            Tooltip(
              message:
                  '${item.itemCode} · ${item.barcode.isEmpty ? 'No barcode' : item.barcode}',
              child: Text(
                '${item.itemCode} · ${item.barcode.isEmpty ? 'No barcode' : item.barcode}',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 12,
                  color: Colors.blueGrey.shade600,
                  fontWeight: FontWeight.w500,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
