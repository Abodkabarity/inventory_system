import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart';
import '../../core/utils/store_branch_identity_registry.dart';
import '../../domain/entities/branch_near_expiry.dart';
import '../../domain/entities/branch_expiry_duplicate_draft.dart';
import 'branch_expiry_style.dart';

class BranchExpiryConfirmationReview extends StatefulWidget {
  final String branchName;
  final BranchExpirySnapshot Function() snapshot;
  final List<BranchExpiryProduct> products;
  final bool lockMonth;
  final Future<String?> Function(
    BranchExpiryDuplicateDraft,
    ValueChanged<String>,
  )
  onConfirm;
  final Future<String?> Function() onRefresh;
  const BranchExpiryConfirmationReview({
    super.key,
    required this.branchName,
    required this.snapshot,
    required this.products,
    required this.lockMonth,
    required this.onConfirm,
    required this.onRefresh,
  });
  @override
  State<BranchExpiryConfirmationReview> createState() =>
      _BranchExpiryConfirmationReviewState();
}

class _BranchExpiryConfirmationReviewState
    extends State<BranchExpiryConfirmationReview> {
  late BranchExpiryDuplicateDraft _draft = BranchExpiryDuplicateDraft(
    widget.snapshot(),
  );
  bool _busy = false, _needsRefresh = false, _confirming = false;
  String? _error;
  String _status = 'Saving your review…';
  Future<bool> _askToConfirm() async {
    final counts = <String, int>{};
    for (final entry in _draft.entries) {
      counts.update(entry.duplicateKey, (n) => n + 1, ifAbsent: () => 1);
    }
    final duplicates = counts.values.where((n) => n > 1).length;
    return await showDialog<bool>(
          context: context,
          barrierDismissible: false,
          builder: (dialogContext) => ValueListenableBuilder(
            valueListenable: StoreBranchIdentityRegistry.groups,
            builder: (_, _, _) => AlertDialog(
              key: const ValueKey('expiry-review-final-prompt'),
              backgroundColor: Colors.white,
              surfaceTintColor: Colors.transparent,
              title: Text(
                duplicates > 0
                    ? 'Duplicates are still present'
                    : 'Confirm this month?',
              ),
              content: SizedBox(
                width: 480,
                child: SingleChildScrollView(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        '${StoreBranchIdentityRegistry.displayName(widget.branchName)} · ${DateFormat('MMMM yyyy').format(_draft.source.month)}',
                        style: _strong,
                      ),
                      const SizedBox(height: 16),
                      if (duplicates > 0) ...[
                        Text(
                          '$duplicates duplicate group${duplicates == 1 ? ' remains' : 's remain'}. Unresolved duplicates will stay separate in the Inventory report. Nothing will be removed or merged automatically.',
                          style: const TextStyle(
                            fontWeight: FontWeight.w700,
                            color: Color(0xFF9A5700),
                          ),
                        ),
                        const SizedBox(height: 12),
                        const Text(
                          'Go back to remove or merge any entries entered by mistake.',
                        ),
                        const SizedBox(height: 16),
                      ],
                      const Text(
                        'Confirming saves your review and locks this month. The branch cannot make more changes unless Inventory reopens it.',
                      ),
                    ],
                  ),
                ),
              ),
              actions: [
                TextButton(
                  key: const ValueKey('expiry-review-back'),
                  style: TextButton.styleFrom(foregroundColor: Colors.black),
                  onPressed: () => Navigator.pop(dialogContext, false),
                  child: const Text('Back to review'),
                ),
                FilledButton.icon(
                  key: const ValueKey('expiry-review-final-confirm'),
                  style: FilledButton.styleFrom(
                    backgroundColor: ExpiryStyle.primary,
                    foregroundColor: Colors.white,
                  ),
                  onPressed: () => Navigator.pop(dialogContext, true),
                  icon: const Icon(Icons.lock_outline),
                  label: Text(
                    duplicates > 0
                        ? 'Confirm with duplicates'
                        : 'Confirm month',
                  ),
                ),
              ],
            ),
          ),
        ) ==
        true;
  }

  Future<void> _confirm() async {
    if (_busy || _confirming || _needsRefresh || _draft.entries.isEmpty) return;
    if (widget.lockMonth) {
      setState(() => _confirming = true);
      final accepted = await _askToConfirm();
      if (!mounted) return;
      setState(() => _confirming = false);
      if (!accepted) return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    String? error;
    try {
      error = await widget.onConfirm(_draft, (value) {
        if (mounted) setState(() => _status = value);
      });
    } catch (_) {
      error =
          'Could not complete confirmation. Reload current entries before trying again.';
    }
    if (!mounted) return;
    if (error == null) {
      Navigator.pop(context);
    } else {
      setState(() {
        _busy = false;
        _needsRefresh = true;
        _error = error;
      });
    }
  }

  Future<void> _refresh() async {
    if (_busy || _confirming) return;
    setState(() => _busy = true);
    String? error;
    try {
      error = await widget.onRefresh();
    } catch (_) {
      error = 'Could not refresh. Check your connection and try again.';
    }
    if (!mounted) return;
    if (error == null && widget.snapshot().confirmed) {
      Navigator.pop(context);
      return;
    }
    setState(() {
      _busy = false;
      _error = error;
      _needsRefresh = error != null;
      if (error == null) _draft = BranchExpiryDuplicateDraft(widget.snapshot());
    });
  }

  num? _boxQuantity(List<BranchExpiryEntry> rows) {
    if (rows.isEmpty || rows.any((e) => !e.quantity.isFinite)) return null;
    num? value;
    if (rows.every((e) => e.unit.trim().toLowerCase() == 'box')) {
      value = rows.fold<num>(0, (sum, e) => sum + e.quantity);
    } else {
      final product = widget.products
          .where((p) => p.code == rows.first.itemCode)
          .firstOrNull;
      if (product == null) return null;
      final main = BranchExpiryUnitSummary(rows, product).mainQuantity;
      if (main == null) return null;
      if (product.unit.trim().toLowerCase() == 'box') {
        value = main;
      } else if (product.subunit.trim().toLowerCase() == 'box' &&
          product.subunitCount.isFinite &&
          product.subunitCount > 0) {
        value = main * product.subunitCount;
      }
    }
    return value != null && value.isFinite ? value : null;
  }

  String _quantity(List<BranchExpiryEntry> rows) {
    final boxes = _boxQuantity(rows);
    return boxes == null
        ? 'BOX conversion unavailable'
        : '${ExpiryStyle.qty(boxes)} BOX';
  }

  static const _body = TextStyle(
    color: ExpiryStyle.muted,
    fontSize: 12,
    height: 1.4,
  );
  static const _strong = TextStyle(
    color: ExpiryStyle.ink,
    fontWeight: FontWeight.w700,
  );
  @override
  Widget build(BuildContext context) {
    final size = MediaQuery.sizeOf(context);
    final disabled = _busy || _confirming || _needsRefresh;
    final changes = _draft.changes;
    final removed = changes.where((c) => c['action'] == 'delete').length;
    final cases = _draft.cases;
    return PopScope(
      canPop: !_busy && !_confirming,
      child: CallbackShortcuts(
        bindings: {
          const SingleActivator(LogicalKeyboardKey.escape): () {
            if (!_busy && !_confirming) Navigator.pop(context);
          },
        },
        child: Focus(
          autofocus: true,
          child: Dialog(
            key: const ValueKey('expiry-confirm-review-dialog'),
            backgroundColor: Colors.white,
            surfaceTintColor: Colors.transparent,
            insetPadding: const EdgeInsets.all(16),
            clipBehavior: Clip.antiAlias,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(22),
            ),
            child: ConstrainedBox(
              constraints: BoxConstraints(
                maxHeight: (size.height * .88).clamp(0, size.height - 32),
              ),
              child: SizedBox(
                key: const ValueKey('expiry-confirm-review-surface'),
                width: size.width >= 1000 ? size.width * .75 : size.width - 32,
                height: cases.length > 3
                    ? (size.height * .88).clamp(0, size.height - 32)
                    : null,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Container(
                      padding: const EdgeInsets.fromLTRB(22, 18, 12, 18),
                      decoration: const BoxDecoration(
                        gradient: LinearGradient(
                          colors: [
                            Color(0xFF173D56),
                            Color(0xFF286D8E),
                            ExpiryStyle.primary,
                          ],
                        ),
                      ),
                      child: Row(
                        children: [
                          const Icon(
                            Icons.fact_check_outlined,
                            color: Colors.white,
                            size: 30,
                          ),
                          const SizedBox(width: 14),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  widget.lockMonth
                                      ? 'Review & confirm'
                                      : 'Review duplicates',
                                  style: const TextStyle(
                                    color: Colors.white,
                                    fontSize: 22,
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                                const SizedBox(height: 4),
                                ValueListenableBuilder<Map<String, String>>(
                                  valueListenable:
                                      StoreBranchIdentityRegistry.groups,
                                  builder: (_, _, _) => Text(
                                    '${StoreBranchIdentityRegistry.displayName(widget.branchName)} · ${DateFormat('MMMM yyyy').format(_draft.source.month)}',
                                    style: const TextStyle(
                                      color: Color(0xFFDBEFF9),
                                      fontSize: 13,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                          IconButton(
                            tooltip: 'Close duplicate review',
                            onPressed: _busy
                                ? null
                                : () => Navigator.pop(context),
                            icon: const Icon(
                              Icons.close_rounded,
                              color: Colors.white,
                            ),
                          ),
                        ],
                      ),
                    ),
                    Padding(
                      padding: const EdgeInsets.fromLTRB(22, 16, 22, 12),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Wrap(
                            spacing: 10,
                            runSpacing: 10,
                            crossAxisAlignment: WrapCrossAlignment.center,
                            children: [
                              OutlinedButton.icon(
                                key: const ValueKey(
                                  'expiry-review-remove-identical',
                                ),
                                style: OutlinedButton.styleFrom(
                                  foregroundColor: const Color(0xFFB63742),
                                ),
                                onPressed:
                                    disabled || _draft.identicalCount == 0
                                    ? null
                                    : () => setState(_draft.removeIdentical),
                                icon: const Icon(
                                  Icons.delete_sweep_outlined,
                                  size: 19,
                                ),
                                label: Text(
                                  'Remove identical duplicates (${_draft.identicalCount})',
                                ),
                              ),
                              FilledButton.icon(
                                key: const ValueKey('expiry-review-merge-all'),
                                style: FilledButton.styleFrom(
                                  backgroundColor: ExpiryStyle.primary,
                                  foregroundColor: Colors.white,
                                ),
                                onPressed: disabled || _draft.mergeable.isEmpty
                                    ? null
                                    : () => setState(
                                        () => _draft.merge(
                                          products: widget.products,
                                        ),
                                      ),
                                icon: const Icon(Icons.merge_rounded, size: 19),
                                label: const Text('Merge all duplicates'),
                              ),
                              TextButton.icon(
                                key: const ValueKey('expiry-review-undo'),
                                style: TextButton.styleFrom(
                                  foregroundColor: Colors.black,
                                ),
                                onPressed: disabled || !_draft.canUndo
                                    ? null
                                    : () => setState(_draft.undo),
                                icon: const Icon(Icons.undo_rounded, size: 19),
                                label: const Text('Undo'),
                              ),
                            ],
                          ),
                          const SizedBox(height: 9),
                          const Text(
                            'Remove identical keeps one copy with the same product, unit, batch, expiry month and quantity. Different quantities stay for manual review.',
                            style: _body,
                          ),
                          const SizedBox(height: 8),
                          Text(
                            changes.isEmpty
                                ? 'Compare each project below. Changes are saved only when you press Confirm.'
                                : '$removed rows to remove · ${changes.length - removed} quantities to update. Changes are saved when you press Confirm.',
                            key: const ValueKey('expiry-review-plan-summary'),
                            style: _strong.copyWith(fontSize: 12),
                          ),
                        ],
                      ),
                    ),
                    if (_error != null)
                      Container(
                        margin: const EdgeInsets.fromLTRB(22, 0, 22, 12),
                        padding: const EdgeInsets.all(12),
                        decoration: BoxDecoration(
                          color: const Color(0xFFFFF0F0),
                          borderRadius: BorderRadius.circular(12),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              _error!,
                              style: const TextStyle(
                                color: Color(0xFF9B3038),
                                height: 1.4,
                              ),
                            ),
                            TextButton.icon(
                              onPressed: _busy ? null : _refresh,
                              style: TextButton.styleFrom(
                                foregroundColor: Colors.black,
                              ),
                              icon: const Icon(Icons.refresh, size: 18),
                              label: const Text('Reload current entries'),
                            ),
                          ],
                        ),
                      ),
                    const Divider(height: 1, color: ExpiryStyle.line),
                    Flexible(
                      fit: FlexFit.loose,
                      child: cases.isEmpty
                          ? const Center(
                              child: Padding(
                                padding: EdgeInsets.all(24),
                                child: Column(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Icon(
                                      Icons.task_alt_rounded,
                                      color: ExpiryStyle.teal,
                                      size: 54,
                                    ),
                                    SizedBox(height: 18),
                                    Text(
                                      'No duplicate entries to review',
                                      style: TextStyle(
                                        color: ExpiryStyle.ink,
                                        fontWeight: FontWeight.w700,
                                        fontSize: 20,
                                      ),
                                      textAlign: TextAlign.center,
                                    ),
                                    SizedBox(height: 8),
                                    Text(
                                      'Press Confirm when you are ready to lock this month.',
                                      textAlign: TextAlign.center,
                                      style: _body,
                                    ),
                                  ],
                                ),
                              ),
                            )
                          : ListView.separated(
                              shrinkWrap: cases.length <= 3,
                              key: const ValueKey('expiry-review-products'),
                              padding: const EdgeInsets.all(16),
                              itemCount: cases.length,
                              separatorBuilder: (_, _) =>
                                  const SizedBox(height: 10),
                              itemBuilder: (_, index) =>
                                  _product(cases[index], disabled),
                            ),
                    ),
                    Container(
                      padding: const EdgeInsets.fromLTRB(22, 14, 22, 18),
                      decoration: const BoxDecoration(
                        border: Border(
                          top: BorderSide(color: ExpiryStyle.line),
                        ),
                      ),
                      child: LayoutBuilder(
                        builder: (_, constraints) {
                          final note = Text(
                            _busy
                                ? _status
                                : _draft.entries.isEmpty
                                ? 'All entries were removed. Use Undo or Cancel. An empty month cannot be confirmed.'
                                : !widget.lockMonth
                                ? 'Save review saves these changes. This historical month will stay open.'
                                : 'Confirm saves your review and locks this month. Further changes require Inventory to reopen it.',
                            style: _body,
                          );
                          final actions = Wrap(
                            alignment: WrapAlignment.end,
                            spacing: 10,
                            runSpacing: 8,
                            children: [
                              TextButton(
                                onPressed: _busy
                                    ? null
                                    : () => Navigator.pop(context),
                                style: TextButton.styleFrom(
                                  foregroundColor: Colors.black,
                                ),
                                child: const Text('Cancel'),
                              ),
                              FilledButton.icon(
                                key: const ValueKey('expiry-review-confirm'),
                                style: FilledButton.styleFrom(
                                  backgroundColor: ExpiryStyle.primary,
                                  foregroundColor: Colors.white,
                                  minimumSize: const Size(142, 46),
                                ),
                                onPressed: disabled || _draft.entries.isEmpty
                                    ? null
                                    : _confirm,
                                icon: _busy
                                    ? const SizedBox(
                                        width: 18,
                                        height: 18,
                                        child: CircularProgressIndicator(
                                          color: Colors.white,
                                          strokeWidth: 2,
                                        ),
                                      )
                                    : const Icon(Icons.lock_outline, size: 20),
                                label: Text(
                                  _busy
                                      ? 'Please wait…'
                                      : widget.lockMonth
                                      ? 'Confirm'
                                      : 'Save review',
                                ),
                              ),
                            ],
                          );
                          return constraints.maxWidth >= 700
                              ? Row(
                                  children: [
                                    Expanded(child: note),
                                    const SizedBox(width: 22),
                                    actions,
                                  ],
                                )
                              : Column(
                                  crossAxisAlignment:
                                      CrossAxisAlignment.stretch,
                                  children: [
                                    note,
                                    const SizedBox(height: 12),
                                    actions,
                                  ],
                                );
                        },
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _product(List<BranchExpiryEntry> original, bool disabled) {
    final first = original.first;
    final rows = _draft.rowsFor(first);
    final projects = BranchExpiryUnitSummary.group(rows, widget.products);
    final canMerge =
        rows.map(BranchExpiryDuplicateDraft.mergeIdentity).toSet().length <
        rows.length;
    return Container(
      key: ValueKey('expiry-review-product-${first.id}'),
      decoration: BoxDecoration(
        color: Colors.white,
        border: Border.all(color: const Color(0xFFDCE7F1)),
        borderRadius: BorderRadius.circular(10),
      ),
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      child: LayoutBuilder(
        builder: (_, constraints) {
          final details = Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              SelectableText(
                first.itemName,
                style: _strong.copyWith(fontSize: 15, height: 1.35),
              ),
              const SizedBox(height: 7),
              Wrap(
                spacing: 6,
                runSpacing: 5,
                children: [
                  ExpiryBadge(first.itemCode),
                  ExpiryBadge(
                    DateFormat('MMM yyyy').format(first.expiry),
                    icon: Icons.calendar_month_outlined,
                  ),
                  if (first.batch.isNotEmpty)
                    ExpiryBadge('Batch: ${first.batch}'),
                ],
              ),
            ],
          );
          final quantities = projects.isEmpty
              ? const Text('All project quantities removed.', style: _body)
              : LayoutBuilder(
                  builder: (_, c) {
                    final columns =
                        (c.maxWidth >= 640
                                ? 3
                                : c.maxWidth >= 380
                                ? 2
                                : 1)
                            .clamp(1, projects.length);
                    final width = (c.maxWidth - (columns - 1) * 8) / columns;
                    return Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: [
                        for (final project in projects)
                          _projectQuantity(project, disabled, width),
                      ],
                    );
                  },
                );
          final result = Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      rows.isEmpty ? 'Removed' : 'Total',
                      style: _body.copyWith(fontSize: 11),
                    ),
                    const SizedBox(height: 2),
                    SelectableText(
                      rows.isEmpty ? '0 BOX' : _quantity(rows),
                      key: ValueKey('expiry-review-total-${first.id}'),
                      style: _strong.copyWith(
                        fontSize: _boxQuantity(rows) == null && rows.isNotEmpty
                            ? 13
                            : 20,
                        height: 1.2,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 10),
              Tooltip(
                message: 'Merge quantities for this product',
                child: FilledButton.icon(
                  key: ValueKey('expiry-review-merge-${first.id}'),
                  onPressed: disabled || !canMerge
                      ? null
                      : () => setState(
                          () => _draft.merge(
                            product: first,
                            products: widget.products,
                          ),
                        ),
                  style: FilledButton.styleFrom(
                    backgroundColor: ExpiryStyle.primary,
                    foregroundColor: Colors.white,
                    minimumSize: const Size(0, 36),
                    padding: const EdgeInsets.symmetric(
                      horizontal: 11,
                      vertical: 8,
                    ),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(8),
                    ),
                  ),
                  icon: Icon(
                    canMerge ? Icons.merge_rounded : Icons.check_rounded,
                    size: 16,
                  ),
                  label: Text(
                    canMerge ? 'Merge' : 'Ready',
                    style: const TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
              ),
            ],
          );
          if (constraints.maxWidth >= 880) {
            return Row(
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                SizedBox(
                  width: (constraints.maxWidth * .31).clamp(250.0, 380.0),
                  child: details,
                ),
                const SizedBox(width: 18),
                Expanded(child: quantities),
                const SizedBox(width: 18),
                SizedBox(width: 210, child: result),
              ],
            );
          }
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              details,
              const SizedBox(height: 12),
              quantities,
              const SizedBox(height: 12),
              result,
            ],
          );
        },
      ),
    );
  }

  Widget _projectQuantity(
    BranchExpiryUnitSummary project,
    bool disabled,
    double width,
  ) {
    final first = project.first;
    final boxes = _boxQuantity(project.entries);
    final label = _quantity(project.entries);
    return SizedBox(
      key: ValueKey('expiry-review-project-${first.id}'),
      width: width,
      height: 48,
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: const Color(0xFFF7FBFE),
          borderRadius: BorderRadius.circular(8),
          border: Border.all(color: const Color(0xFFC9DEEE)),
        ),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 3, vertical: 1),
          child: Row(
            children: [
              const SizedBox(width: 8),
              Expanded(
                child: Tooltip(
                  message: first.projectName,
                  child: Text(
                    first.projectName,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: _strong.copyWith(fontSize: 12, height: 1.2),
                  ),
                ),
              ),
              const SizedBox(width: 10),
              SizedBox(
                width: boxes == null ? 120 : null,
                child: SelectableText(
                  label,
                  key: ValueKey('expiry-review-quantity-${first.id}'),
                  style: _strong.copyWith(
                    fontSize: boxes == null ? 12 : 18,
                    height: 1.15,
                  ),
                ),
              ),
              const SizedBox(width: 3),
              IconButton(
                key: ValueKey('expiry-review-delete-${first.id}'),
                tooltip:
                    'Remove $label from ${first.projectName} for this product and expiry month',
                onPressed: disabled
                    ? null
                    : () => setState(
                        () => _draft.removeRows(
                          project.entries.map((entry) => entry.id),
                        ),
                      ),
                style: IconButton.styleFrom(
                  foregroundColor: const Color(0xFFBA3744),
                  minimumSize: const Size(32, 32),
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  padding: const EdgeInsets.all(6),
                ),
                icon: const Icon(Icons.delete_outline, size: 18),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
