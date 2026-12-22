import 'package:flutter/material.dart';
import '../../core/app_theme.dart';
import '../../domain/batch_pick.dart';
import '../../domain/entities.dart';
import '../../domain/mobile_order_repository.dart';
import '../../domain/preparation_recovery.dart';
import '../../core/store_branch_identity_registry.dart';
import '../bloc/mobile_order_bloc.dart';
import 'picking_highlights.dart';
import 'picking_outcome_style.dart';

/// Opens only after a matching scan and a server-confirmed batch reservation.
/// The initial server response is reused: opening the form makes no network call.
class BatchPickDialog extends StatefulWidget {
  final MobileOrderItem item;
  final num? maxOfflineQty;
  final List<BatchAllocation>? batchBudget;
  final MobileOrderState workspace;
  final MobileOrderRepository repository;
  final BatchWorkspace reservation;
  final String scannedBarcode;
  final bool barcodeUnreadable;
  final bool Function()? isWorkspaceCurrent;
  final VoidCallback? onSessionArchived;
  const BatchPickDialog({
    super.key,
    required this.item,
    this.maxOfflineQty,
    this.batchBudget,
    required this.workspace,
    required this.repository,
    required this.reservation,
    required this.scannedBarcode,
    this.barcodeUnreadable = false,
    this.isWorkspaceCurrent,
    this.onSessionArchived,
  });
  @override
  State<BatchPickDialog> createState() => _BatchPickDialogState();
}

class _BatchPickDialogState extends State<BatchPickDialog> {
  bool _canEdit(BatchPick? line) =>
      line != null &&
      ((const ['confirmed', 'submitted'].contains(line.status) &&
              line.qty > 0 &&
              !line.notFound) ||
          (widget.barcodeUnreadable &&
              line.confirmed &&
              line.qty == 0 &&
              (line.notFound || line.barcodeUnreadable)));
  late final qty = TextEditingController(
    text: _canEdit(widget.reservation.line) && widget.reservation.line!.qty > 0
        ? '${widget.reservation.line!.qty}'
        : '',
  );
  late BatchWorkspace data = widget.reservation;
  late final missingBatches = {
    for (final b
        in widget.reservation.line?.missingBatches ?? <BatchAllocation>[])
      b.batchNo: b,
  };
  bool busy = false;
  bool stale = false;
  String error = '';
  num? attemptedQty;
  @override
  void dispose() {
    qty.dispose();
    super.dispose();
  }

  Future<BatchWorkspace> _request(String action, {num? amount}) {
    if (widget.isWorkspaceCurrent?.call() == false) {
      throw Exception('This section has closed. Reopen it to continue.');
    }
    return widget.repository.batchAction(
      action: action,
      branch: widget.workspace.selectedBranch,
      date: widget.workspace.date,
      category: widget.workspace.selectedCategory!,
      pickerName: widget.workspace.pickerName,
      itemCode: widget.item.itemCode,
      revision: data.revision,
      qty: amount,
      missingBatches:
          {
            'confirm_pick',
            'amend_pick',
            'not_found',
            'barcode_unreadable',
          }.contains(action)
          ? missingBatches.values.toList()
          : null,
      barcode: widget.scannedBarcode,
    );
  }

  Future<void> _confirm() async {
    if (busy || stale) return;
    FocusScope.of(context).unfocus();
    final line = data.line;
    final editing = _canEdit(line);
    if (line == null || (!editing && line.status != 'reserved')) return;
    final maxQty =
        widget.maxOfflineQty ?? (editing ? line.expectedQty : line.qty);
    final amount = num.tryParse(qty.text.trim());
    if (amount != null && amount.isFinite && amount != amount.truncate()) {
      setState(() => error = 'Enter whole BOX units only.');
      return;
    }
    if (amount == null || !amount.isFinite || amount < 0 || amount > maxQty) {
      setState(() => error = 'Enter the actual Qty from 0 up to $maxQty.');
      return;
    }
    setState(() {
      busy = true;
      error = '';
    });
    try {
      attemptedQty = amount;
      final result = await _request(
        amount == 0
            ? 'not_found'
            : widget.barcodeUnreadable
            ? 'barcode_unreadable'
            : editing
            ? 'amend_pick'
            : 'confirm_pick',
        amount: amount == 0 ? null : amount,
      );
      if (!mounted || widget.isWorkspaceCurrent?.call() == false) return;
      Navigator.pop(context, result);
    } catch (e) {
      if (e is PreparationArchived) {
        widget.onSessionArchived?.call();
        if (mounted) Navigator.pop(context);
        return;
      }
      if (mounted) {
        setState(() {
          error = _message(e);
          stale = true;
        });
      }
    } finally {
      if (mounted) {
        setState(() {
          busy = false;
        });
      }
    }
  }

  Future<void> _checkStatus() async {
    if (busy) return;
    setState(() => busy = true);
    try {
      final result = await _request('view');
      if (!mounted) return;
      final saved = result.line;
      final matchesAttempt =
          attemptedQty == null ||
          (saved?.qty == attemptedQty &&
                  (attemptedQty == 0
                      ? saved?.notFound == true
                      : saved?.notFound == false &&
                            saved?.barcodeUnreadable ==
                                widget.barcodeUnreadable)) &&
              (saved?.missingBatches.length == missingBatches.length &&
                  saved!.missingBatches.every(missingBatches.values.contains));
      if (saved?.confirmed == true && matchesAttempt) {
        Navigator.pop(context, result);
        return;
      }
      setState(() {
        data = result;
        stale = false;
        error = attemptedQty == null
            ? ''
            : 'The new Qty was not saved. Review it and save again.';
      });
    } catch (e) {
      if (e is PreparationArchived) {
        widget.onSessionArchived?.call();
        if (mounted) Navigator.pop(context);
        return;
      }
      if (mounted) setState(() => error = _message(e));
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> _more(String action) async {
    if (busy) return;
    if (action == 'transfer') {
      final reference = TextEditingController();
      final transfer = await showDialog<String>(
        context: context,
        builder: (context) => AlertDialog(
          backgroundColor: Colors.white,
          title: const Text('Record posted Transfer'),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Text(
                  'Confirm this Transfer is posted in ERP and its deduction is included in the refreshed STORE ledger.',
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: reference,
                  decoration: const InputDecoration(
                    labelText: 'Transfer reference',
                  ),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('Cancel'),
            ),
            ElevatedButton(
              onPressed: () {
                if (reference.text.trim().isNotEmpty) {
                  Navigator.pop(context, reference.text.trim());
                }
              },
              child: const Text('Transfer is posted in refreshed ledger'),
            ),
          ],
        ),
      );
      Future<void>.delayed(const Duration(seconds: 1), reference.dispose);
      if (!mounted || transfer == null) return;
      setState(() => busy = true);
      try {
        if (widget.isWorkspaceCurrent?.call() == false) {
          throw Exception('This section has closed. Reopen it to continue.');
        }
        await widget.repository.reconcileBatch(
          lineId: data.line!.id,
          revision: data.revision,
          transferReference: transfer,
          ledgerHash: data.ledgerHash,
        );
        final result = await _request('view');
        if (mounted) Navigator.pop(context, result);
      } catch (e) {
        if (mounted) {
          setState(() {
            error = _message(e);
            stale = true;
          });
        }
      } finally {
        if (mounted) setState(() => busy = false);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final line = data.line;
    final reserved = line?.status == 'reserved';
    final editing = _canEdit(line);
    final capacity = widget.maxOfflineQty ?? line?.qty ?? 0;
    final amount = num.tryParse(qty.text.trim());
    var allocations = line?.allocations ?? const <BatchAllocation>[];
    if (reserved && widget.batchBudget != null) {
      allocations = widget.batchBudget!;
    }
    if ((reserved || editing) && amount == 0) allocations = const [];
    if (widget.batchBudget != null &&
        (reserved || editing) &&
        amount != null &&
        amount.isFinite &&
        amount >= 0 &&
        amount <= (widget.maxOfflineQty ?? line!.expectedQty)) {
      var remaining = amount;
      final planned = <BatchAllocation>[];
      for (final batch in widget.batchBudget!) {
        if (remaining <= 0) break;
        final whole = batch.qty.truncate();
        final take = whole < remaining ? whole : remaining;
        if (take <= 0) continue;
        planned.add(BatchAllocation(batchNo: batch.batchNo, qty: take));
        remaining -= take;
      }
      allocations = planned;
    }
    final style = PickingOutcomeStyle.forOutcome(
      line?.outcome ?? PickOutcome.pending,
    );
    return PopScope(
      canPop: !busy,
      child: Dialog(
        insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 24),
        backgroundColor: Colors.white,
        clipBehavior: Clip.antiAlias,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(24)),
        child: ConstrainedBox(
          constraints: BoxConstraints(
            maxWidth: 520,
            maxHeight: MediaQuery.sizeOf(context).height * .88,
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: double.infinity,
                padding: const EdgeInsets.fromLTRB(18, 12, 10, 16),
                decoration: const BoxDecoration(
                  gradient: LinearGradient(
                    colors: [AppTheme.navy, AppTheme.deepBlue],
                  ),
                ),
                child: CustomPaint(
                  painter: const PickingHeaderWaves(),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          const Expanded(
                            child: Text(
                              'PREPARE ITEM',
                              style: TextStyle(
                                color: Colors.white70,
                                fontSize: 11,
                                fontWeight: FontWeight.w800,
                              ),
                            ),
                          ),
                          if (line?.status == 'submitted' && data.canReconcile)
                            PopupMenuButton<String>(
                              enabled: !busy && !stale,
                              icon: const Icon(
                                Icons.more_vert,
                                color: Colors.white,
                              ),
                              onSelected: _more,
                              itemBuilder: (_) => [
                                if (line?.status == 'submitted' &&
                                    data.canReconcile)
                                  const PopupMenuItem(
                                    value: 'transfer',
                                    child: Text(
                                      'Record posted Transfer',
                                      style: TextStyle(color: Colors.black),
                                    ),
                                  ),
                              ],
                            ),
                          IconButton(
                            tooltip: 'Close',
                            onPressed: busy
                                ? null
                                : () => Navigator.pop(context),
                            style: IconButton.styleFrom(
                              foregroundColor: Colors.white,
                              disabledForegroundColor: Colors.white54,
                            ),
                            icon: const Icon(Icons.close),
                          ),
                        ],
                      ),
                      Text(
                        widget.item.itemName,
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 22,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                      const SizedBox(height: 6),
                      Text(
                        '${StoreBranchIdentityRegistry.displayName(widget.workspace.selectedBranch)} · ${widget.item.itemCode}',
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 12,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              Flexible(
                child: SingleChildScrollView(
                  padding: const EdgeInsets.all(18),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      PickingQtyHighlight(
                        qty: line?.expectedQty ?? widget.item.expectedQty,
                      ),
                      const SizedBox(height: 18),
                      if (line != null && allocations.isNotEmpty) ...[
                        const Text(
                          'Take from these batches',
                          style: TextStyle(
                            fontSize: 16,
                            fontWeight: FontWeight.w800,
                            color: AppTheme.navy,
                          ),
                        ),
                        const SizedBox(height: 4),
                        for (final batch in allocations) ...[
                          BatchAllocationPanel(allocations: [batch]),
                          CheckboxListTile(
                            key: ValueKey('missing-batch-${batch.batchNo}'),
                            contentPadding: EdgeInsets.zero,
                            controlAffinity: ListTileControlAffinity.leading,
                            title: const Text('Batch not found'),
                            value: missingBatches.containsKey(batch.batchNo),
                            onChanged: busy || stale || !(reserved || editing)
                                ? null
                                : (checked) => setState(() {
                                    if (checked == true) {
                                      missingBatches[batch.batchNo] = batch;
                                    } else {
                                      missingBatches.remove(batch.batchNo);
                                    }
                                  }),
                          ),
                        ],
                      ],
                      if (editing) ...[
                        const SizedBox(height: 12),
                        Text(
                          'Previously prepared Qty: ${line!.qty}',
                          style: TextStyle(
                            fontWeight: FontWeight.w800,
                            color: style.foreground,
                          ),
                        ),
                      ],
                      if (reserved && capacity == 0)
                        const Padding(
                          padding: EdgeInsets.only(top: 12),
                          child: Text(
                            'No positive batch stock was found in the downloaded report. Check with Store before continuing.',
                            style: TextStyle(
                              color: Colors.deepOrange,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ),
                      if (reserved || editing) ...[
                        if (!editing && capacity < line!.expectedQty)
                          Padding(
                            padding: const EdgeInsets.only(top: 8),
                            child: Text(
                              'Planned Qty: $capacity · Short Qty ${line.expectedQty - capacity}',
                              style: const TextStyle(
                                color: Colors.deepOrange,
                                fontWeight: FontWeight.w800,
                              ),
                            ),
                          ),
                        const SizedBox(height: 16),
                        TextField(
                          key: const ValueKey('actual-picked-qty'),
                          controller: qty,
                          enabled: !busy && !stale,
                          keyboardType: const TextInputType.numberWithOptions(
                            decimal: true,
                          ),
                          textInputAction: TextInputAction.done,
                          onSubmitted: (_) => _confirm(),
                          onChanged: (_) => setState(() => error = ''),
                          style: const TextStyle(
                            fontSize: 24,
                            fontWeight: FontWeight.w800,
                          ),
                          decoration: InputDecoration(
                            labelText: editing
                                ? 'Total picked Qty'
                                : 'Actual picked Qty',
                            helperText: widget.barcodeUnreadable
                                ? 'Barcode unreadable - Store review required.'
                                : null,
                            helperMaxLines: 2,
                            hintText: '',
                            prefixIcon: Icon(Icons.numbers),
                          ),
                        ),
                        const SizedBox(height: 8),
                        if (amount == 0)
                          const Padding(
                            padding: EdgeInsets.only(bottom: 8),
                            child: Text(
                              'Saving 0 marks this item Not found. Its reserved Qty stays with this branch.',
                              style: TextStyle(
                                fontSize: 12,
                                fontWeight: FontWeight.w700,
                                color: Color(0xff9a3412),
                              ),
                            ),
                          ),
                        Text(
                          widget.maxOfflineQty != null
                              ? 'Enter only the quantity you find and prepare, up to ${widget.maxOfflineQty}. Saved on this device; internet is needed to upload.'
                              : editing
                              ? 'Enter the new TOTAL, including the previous Qty. Extra units are reserved when you save.'
                              : 'Enter the actual total. Unused reserved Qty stays with this branch.',
                          style: TextStyle(fontSize: 12, color: Colors.black54),
                        ),
                      ] else if (line?.confirmed == true) ...[
                        const SizedBox(height: 12),
                        Text(
                          '${style.label} · Qty ${line!.qty}',
                          style: TextStyle(
                            fontWeight: FontWeight.w800,
                            color: style.foreground,
                            fontSize: 18,
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
              ),
              if (error.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.fromLTRB(18, 8, 18, 8),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      ConstrainedBox(
                        constraints: const BoxConstraints(maxHeight: 100),
                        child: SingleChildScrollView(
                          child: Text(
                            error,
                            style: const TextStyle(
                              color: Colors.red,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ),
                      ),
                      if (stale)
                        TextButton.icon(
                          onPressed: busy ? null : _checkStatus,
                          icon: const Icon(Icons.refresh),
                          label: const Text('Check saved status'),
                        ),
                    ],
                  ),
                ),
              if (busy) const LinearProgressIndicator(),
              Padding(
                padding: const EdgeInsets.fromLTRB(18, 0, 18, 16),
                child: Row(
                  children: [
                    TextButton(
                      onPressed: busy ? null : () => Navigator.pop(context),
                      child: const Text('Close'),
                    ),
                    const SizedBox(width: 12),
                    if (reserved || editing)
                      Expanded(
                        child: ElevatedButton.icon(
                          onPressed: busy || stale ? null : _confirm,
                          style: ElevatedButton.styleFrom(
                            backgroundColor: AppTheme.deepBlue,
                            foregroundColor: Colors.white,
                          ),
                          icon: const Icon(Icons.check_circle_outline),
                          label: Text(
                            busy
                                ? 'Saving...'
                                : editing
                                ? 'Update Qty'
                                : 'Confirm Qty',
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  String _message(Object e) => e
      .toString()
      .replaceFirst(RegExp(r'^Exception:\s*'), '')
      .replaceFirst(RegExp(r'^PostgrestException\(message:\s*'), '')
      .split(', code:')
      .first;
}
