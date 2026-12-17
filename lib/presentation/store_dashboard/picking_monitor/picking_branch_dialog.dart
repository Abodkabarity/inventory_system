import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import '../../widgets/dashboard_theme.dart';
import '../../../core/utils/store_branch_identity_registry.dart';
import 'picking_monitor_controller.dart';
import 'picking_monitor_models.dart';
import 'picking_monitor_page.dart';
import 'picking_export_folders.dart';
import 'picking_depth_surface.dart';
import 'picking_work_cycle.dart';
import 'correction_save_controller.dart';
import 'picking_correction_history_dialog.dart';
import 'verification_review.dart';

class PickingBranchDialog extends StatefulWidget {
  final String branchName;
  final PickingMonitorController controller;
  final String? initialVerificationCategory;
  final PickingExportFolders? exportFolders;
  const PickingBranchDialog({
    super.key,
    required this.branchName,
    required this.controller,
    this.initialVerificationCategory,
    this.exportFolders,
  });
  @override
  State<PickingBranchDialog> createState() => _PickingBranchDialogState();
}

class _PickingBranchDialogState extends State<PickingBranchDialog> {
  List<MonitorItem> items = [];
  bool loading = true, _reading = false, _again = false;
  String error = '', category = 'All', scope = 'Uploaded', signature = '';
  final search = TextEditingController();
  @override
  void initState() {
    super.initState();
    signature = branch?.signature ?? '';
    widget.controller.addListener(_changed);
    unawaited(_start());
  }

  Future<void> _start() async {
    await load();
    if (!mounted || error.isNotEmpty) return;
    final section = branch?.sections
        .where(
          (s) =>
              s.category == widget.initialVerificationCategory &&
              s.verificationNeedsReview,
        )
        .firstOrNull;
    if (section != null) await reviewVerification(section);
  }

  Future<void> reviewVerification(MonitorSection section) async {
    final repository = widget.controller.repository;
    if (repository is! VerificationReviewRepository) return;
    final result = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (_) => VerificationReviewDialog(
        repository: repository as VerificationReviewRepository,
        branch: widget.branchName,
        date: widget.controller.date,
        category: section.category,
        onCorrect: (code) async {
          final item = items
              .where((i) => i.code == code && i.category == section.category)
              .firstOrNull;
          if (item != null) await edit(item);
        },
      ),
    );
    if (!mounted) return;
    await load();
    if (result == true) {
      await widget.controller.refresh();
      if (!mounted) return;
      final ready = branch?.canExport(section.category) == true;
      pickingNotice(
        context,
        ready
            ? '${section.category} approved. Excel is ready for this section.'
            : 'Review saved. Check the updated section status before exporting.',
      );
    }
  }

  MonitorBranch? get branch {
    for (final b in widget.controller.branches) {
      if (b.branch == widget.branchName) return b;
    }
    return null;
  }

  void _changed() {
    if (!mounted) return;
    final next = branch?.signature ?? '';
    if (next != signature) {
      signature = next;
      unawaited(load());
    } else {
      setState(() {});
    }
  }

  @override
  void dispose() {
    widget.controller.removeListener(_changed);
    search.dispose();
    super.dispose();
  }

  Future<void> load() async {
    if (_reading) {
      _again = true;
      return;
    }
    _reading = true;
    final date = widget.controller.date;
    if (mounted) setState(() => loading = items.isEmpty);
    try {
      final result = await widget.controller.repository.items(
        widget.branchName,
        date,
      );
      if (!mounted || widget.controller.date != date) return;
      setState(() {
        items = result;
        error = '';
      });
    } catch (e) {
      if (mounted) {
        setState(() {
          error = pickingError(e);
          if (e is PostgrestException && e.code == '42501') items = [];
        });
      }
    } finally {
      _reading = false;
      if (mounted) {
        setState(() => loading = false);
        if (_again) {
          _again = false;
          unawaited(load());
        }
      }
    }
  }

  Future<void> edit(MonitorItem item) async {
    final changed = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (_) =>
          _CorrectQtyDialog(item: item, controller: widget.controller),
    );
    if (changed == true && mounted) {
      await load();
      unawaited(widget.controller.refresh());
    }
  }

  @override
  Widget build(BuildContext context) {
    final size = MediaQuery.sizeOf(context);
    final wide = size.width > 950;
    final query = search.text.trim().toLowerCase();
    final filtered = items
        .where(
          (i) =>
              (category == 'All' || i.category == category) &&
              (scope == 'All items' ||
                  scope == 'Uploaded' && i.uploaded ||
                  scope == 'Needs review' && i.needsReview) &&
              '${i.code} ${i.name} ${i.supplier} ${i.preparedBy}'
                  .toLowerCase()
                  .contains(query),
        )
        .toList();
    final compact = filtered.isEmpty && !loading;
    final maximum = (size.height - (size.width < 600 ? 20 : 48)).clamp(
      250.0,
      820.0,
    );
    final height = wide && compact ? maximum.clamp(250.0, 650.0) : maximum;
    final header = _header(wide);
    final controls = _controls(wide, filtered.length);
    final content = loading
        ? const SizedBox(
            height: 150,
            child: Center(child: CircularProgressIndicator()),
          )
        : filtered.isEmpty
        ? _empty(wide, query)
        : _products(filtered, wide);
    return SelectionArea(
      child: Dialog(
        backgroundColor: Colors.white,
        insetPadding: EdgeInsets.all(size.width < 600 ? 10 : 24),
        clipBehavior: Clip.antiAlias,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(25)),
        child: SizedBox(
          key: const ValueKey('branch-workspace-content'),
          width: 1120,
          height: height,
          child: wide && size.height >= 700
              ? Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    header,
                    controls,
                    Expanded(
                      child: Padding(
                        padding: const EdgeInsets.fromLTRB(22, 0, 22, 18),
                        child: Container(
                          clipBehavior: Clip.antiAlias,
                          decoration: BoxDecoration(
                            color: Colors.white,
                            border: Border.all(color: const Color(0xffe5e7ef)),
                            borderRadius: BorderRadius.circular(17),
                          ),
                          child: content,
                        ),
                      ),
                    ),
                    _footer(),
                  ],
                )
              : SingleChildScrollView(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      header,
                      controls,
                      if (filtered.isEmpty || loading)
                        Padding(
                          padding: const EdgeInsets.fromLTRB(14, 0, 14, 16),
                          child: content,
                        )
                      else
                        SizedBox(
                          height: (size.height * .48).clamp(250, 480),
                          child: content,
                        ),
                      _footer(),
                    ],
                  ),
                ),
        ),
      ),
    );
  }

  Widget _header(bool wide) {
    final b = branch;
    return DashboardWaveHeader(
      palette: pickingPalette,
      modal: true,
      child: Padding(
        padding: EdgeInsets.fromLTRB(wide ? 24 : 17, 18, 13, 18),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [
            if (wide) ...[
              PickingRaisedIcon(
                color: pickingPalette.accent,
                icon: Icons.storefront_rounded,
                size: 43,
              ),
              const SizedBox(width: 17),
            ],
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text(
                    'BRANCH WORKSPACE',
                    style: TextStyle(
                      color: Colors.white70,
                      fontSize: 10,
                      fontWeight: FontWeight.w700,
                      letterSpacing: 1.6,
                    ),
                  ),
                  const SizedBox(height: 6),
                  Text(
                    StoreBranchIdentityRegistry.displayName(widget.branchName),
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: Colors.white,
                      fontWeight: FontWeight.w800,
                      fontSize: wide ? 24 : 20,
                      height: 1.15,
                    ),
                  ),
                  const SizedBox(height: 8),
                  Text(
                    PickingWorkCycle.forOrderDate(widget.controller.date).label,
                    style: const TextStyle(color: Colors.white70, fontSize: 11),
                  ),
                ],
              ),
            ),
            if (wide && b != null) ...[
              const SizedBox(width: 16),
              Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 8,
                ),
                decoration: BoxDecoration(
                  color: Colors.white.withValues(alpha: .13),
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(
                    color: Colors.white.withValues(alpha: .20),
                  ),
                ),
                child: Text(
                  preparationLabel(b.status),
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            ],
            const SizedBox(width: 12),
            SelectionContainer.disabled(
              child: IconButton(
                tooltip: 'Close branch',
                onPressed: () => Navigator.pop(context),
                style: IconButton.styleFrom(
                  foregroundColor: Colors.white,
                  backgroundColor: Colors.white.withValues(alpha: .09),
                ),
                icon: const Icon(Icons.close_rounded, size: 21),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _controls(bool wide, int shown) {
    final uploaded = items.where((i) => i.uploaded).length,
        issues = items.where((i) => i.needsReview).length;
    return Container(
      color: const Color(0xfff8f9fd),
      padding: EdgeInsets.fromLTRB(wide ? 22 : 14, 17, wide ? 22 : 14, 14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (widget.controller.repository is VerificationReviewRepository) ...[
            Wrap(
              spacing: 10,
              runSpacing: 8,
              children: [
                for (final s in branch?.sections ?? <MonitorSection>[])
                  if (s.completed ||
                      s.verification['phase'] == 'working' ||
                      s.verification['phase'] == 'stale')
                    SelectionContainer.disabled(
                      child: OutlinedButton.icon(
                        onPressed: () => reviewVerification(s),
                        style: OutlinedButton.styleFrom(
                          backgroundColor: s.verificationNeedsReview
                              ? const Color(0xffb3261e)
                              : Colors.white,
                          foregroundColor: s.verificationNeedsReview
                              ? Colors.white
                              : const Color(0xff183952),
                          padding: const EdgeInsets.symmetric(
                            horizontal: 16,
                            vertical: 17,
                          ),
                        ),
                        icon: Icon(
                          s.verificationExportAllowed
                              ? Icons.verified_outlined
                              : Icons.fact_check_outlined,
                          size: 18,
                        ),
                        label: Text(
                          s.verificationNeedsReview
                              ? s.missing > 0 || s.unreadable > 0
                                    ? '${s.category}: Review preparation issues'
                                    : '${s.category}: Review scan differences'
                              : '${s.category}: ${s.verificationLabel}',
                        ),
                      ),
                    ),
              ],
            ),
            const SizedBox(height: 14),
          ],
          Row(
            children: [
              Expanded(
                child: _BranchStat(
                  label: 'Order items',
                  count: loading ? null : items.length,
                  icon: Icons.layers_outlined,
                  color: const Color(0xff7354bd),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: _BranchStat(
                  label: 'Uploaded',
                  count: loading ? null : uploaded,
                  icon: Icons.cloud_done_outlined,
                  color: const Color(0xff258566),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: _BranchStat(
                  label: 'Needs review',
                  count: loading ? null : issues,
                  icon: Icons.fact_check_outlined,
                  color: const Color(0xffb77712),
                ),
              ),
            ],
          ),
          const SizedBox(height: 17),
          Container(
            padding: const EdgeInsets.all(4),
            decoration: BoxDecoration(
              color: const Color(0xffeaeef6),
              borderRadius: BorderRadius.circular(14),
            ),
            child: Row(
              children: [
                for (final name in ['All', 'Medicine', 'General'])
                  Expanded(
                    child: SelectionContainer.disabled(
                      child: _BranchTab(
                        name: name,
                        count: items
                            .where((i) => name == 'All' || i.category == name)
                            .length,
                        selected: category == name,
                        onTap: () => setState(() => category = name),
                      ),
                    ),
                  ),
              ],
            ),
          ),
          const SizedBox(height: 13),
          LayoutBuilder(
            builder: (context, box) {
              final input = SelectionContainer.disabled(
                child: TextField(
                  controller: search,
                  onChanged: (_) => setState(() {}),
                  decoration: InputDecoration(
                    hintText: 'Find a product, code or preparer',
                    hintStyle: const TextStyle(
                      fontSize: 12,
                      color: Color(0xff8a94a8),
                    ),
                    prefixIcon: const Icon(Icons.search_rounded, size: 20),
                    suffixIcon: search.text.isEmpty
                        ? null
                        : SelectionContainer.disabled(
                            child: IconButton(
                              tooltip: 'Clear search',
                              onPressed: () {
                                search.clear();
                                setState(() {});
                              },
                              icon: const Icon(Icons.close, size: 17),
                            ),
                          ),
                    filled: true,
                    fillColor: Colors.white,
                    isDense: true,
                    contentPadding: const EdgeInsets.symmetric(
                      horizontal: 14,
                      vertical: 15,
                    ),
                    enabledBorder: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(12),
                      borderSide: const BorderSide(color: Color(0xffdce1eb)),
                    ),
                    focusedBorder: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(12),
                      borderSide: BorderSide(
                        color: pickingPalette.accent,
                        width: 1.5,
                      ),
                    ),
                  ),
                ),
              );
              final selector = SizedBox(
                width: wide ? 177 : 160,
                child: SelectionContainer.disabled(
                  child: DropdownButtonFormField<String>(
                    key: ValueKey('scope-$scope'),
                    initialValue: scope,
                    isExpanded: true,
                    decoration: InputDecoration(
                      filled: true,
                      fillColor: Colors.white,
                      isDense: true,
                      contentPadding: const EdgeInsets.symmetric(
                        horizontal: 13,
                        vertical: 14,
                      ),
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(12),
                        borderSide: const BorderSide(color: Color(0xffdce1eb)),
                      ),
                    ),
                    items: ['Uploaded', 'Needs review', 'All items']
                        .map(
                          (name) => DropdownMenuItem(
                            value: name,
                            child: Text(
                              name,
                              style: const TextStyle(fontSize: 12),
                            ),
                          ),
                        )
                        .toList(),
                    onChanged: (v) {
                      if (v != null) setState(() => scope = v);
                    },
                  ),
                ),
              );
              final actions = Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  SelectionContainer.disabled(
                    child: IconButton(
                      tooltip: 'Refresh products',
                      onPressed: load,
                      style: IconButton.styleFrom(
                        foregroundColor: Colors.black,
                        backgroundColor: Colors.white,
                        side: const BorderSide(color: Color(0xffdce1eb)),
                      ),
                      icon: const Icon(Icons.refresh_rounded, size: 21),
                    ),
                  ),
                  if (branch != null) ...[
                    const SizedBox(width: 8),
                    BranchExportButton(
                      branch: branch!,
                      controller: widget.controller,
                      exportFolders: widget.exportFolders,
                    ),
                  ],
                ],
              );
              if (wide) {
                return Row(
                  children: [
                    Expanded(child: input),
                    const SizedBox(width: 10),
                    selector,
                    const SizedBox(width: 10),
                    actions,
                  ],
                );
              }
              return Column(
                children: [
                  input,
                  const SizedBox(height: 10),
                  Row(children: [selector, const Spacer(), actions]),
                ],
              );
            },
          ),
          if (error.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 12),
              child: Text(
                error,
                style: const TextStyle(color: Color(0xffb3261e), fontSize: 12),
              ),
            ),
          const SizedBox(height: 15),
          Row(
            children: [
              Container(
                width: 3,
                height: 18,
                decoration: BoxDecoration(
                  color: pickingPalette.accent,
                  borderRadius: BorderRadius.circular(3),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  scope == 'Uploaded'
                      ? 'Uploaded products'
                      : scope == 'Needs review'
                      ? 'Products to review'
                      : 'All order products',
                  style: const TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w800,
                    color: Color(0xff25324c),
                  ),
                ),
              ),
              Text(
                '$shown shown',
                style: const TextStyle(fontSize: 11, color: Color(0xff8a94a8)),
              ),
            ],
          ),
        ],
      ),
    );
  }

  void _showAll() {
    setState(() {
      scope = 'All items';
      search.clear();
    });
  }

  Widget _empty(bool wide, String query) {
    final failed = error.isNotEmpty;
    final noUpload = scope == 'Uploaded' && query.isEmpty;
    final title = failed
        ? 'Products could not be loaded'
        : noUpload
        ? 'Nothing uploaded yet'
        : scope == 'Needs review' && query.isEmpty
        ? 'No products need review'
        : 'No products match this view';
    final description = failed
        ? 'Refresh to check the latest saved results.'
        : noUpload
        ? 'Products appear here after the preparer uploads them. You can still view the full order.'
        : scope == 'Needs review' && query.isEmpty
        ? 'There are no uploaded shortages, missing products or unreadable barcodes in this view.'
        : 'Try another section or clear your search and filters.';
    final graphic = SizedBox(
      width: 94,
      height: 106,
      child: Stack(
        alignment: Alignment.center,
        children: [
          Transform.rotate(
            angle: -.13,
            child: Container(
              width: 69,
              height: 82,
              decoration: BoxDecoration(
                color: const Color(0xffe8e0f7),
                borderRadius: BorderRadius.circular(14),
              ),
            ),
          ),
          Transform.translate(
            offset: const Offset(5, -3),
            child: Container(
              width: 69,
              height: 82,
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(14),
                border: Border.all(color: const Color(0xffd8cbe9)),
                boxShadow: [
                  BoxShadow(
                    color: pickingPalette.accent.withValues(alpha: .14),
                    offset: const Offset(3, 8),
                    blurRadius: 16,
                  ),
                ],
              ),
              child: Icon(
                failed
                    ? Icons.sync_problem_rounded
                    : noUpload
                    ? Icons.cloud_upload_outlined
                    : Icons.manage_search_rounded,
                color: pickingPalette.accent,
                size: 34,
              ),
            ),
          ),
        ],
      ),
    );
    final message = Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: wide
          ? CrossAxisAlignment.start
          : CrossAxisAlignment.center,
      children: [
        Text(
          title,
          textAlign: wide ? TextAlign.left : TextAlign.center,
          style: const TextStyle(
            fontSize: 19,
            fontWeight: FontWeight.w800,
            color: Color(0xff29344b),
          ),
        ),
        const SizedBox(height: 8),
        ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 450),
          child: Text(
            description,
            textAlign: wide ? TextAlign.left : TextAlign.center,
            style: const TextStyle(
              color: Color(0xff76829a),
              fontSize: 12,
              height: 1.5,
            ),
          ),
        ),
        const SizedBox(height: 15),
        SelectionContainer.disabled(
          child: FilledButton.icon(
            onPressed: failed
                ? load
                : noUpload
                ? _showAll
                : () {
                    setState(() {
                      search.clear();
                      category = 'All';
                      scope = scope == 'Needs review'
                          ? 'Uploaded'
                          : 'All items';
                    });
                  },
            style: FilledButton.styleFrom(
              foregroundColor: Colors.white,
              backgroundColor: pickingPalette.accent,
              padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 14),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(12),
              ),
            ),
            icon: Icon(
              failed ? Icons.refresh_rounded : Icons.view_list_rounded,
              size: 18,
            ),
            label: Text(
              failed
                  ? 'Try again'
                  : noUpload
                  ? 'Show all order items'
                  : 'Reset view',
              style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 12),
            ),
          ),
        ),
      ],
    );
    return LayoutBuilder(
      builder: (context, constraints) => SingleChildScrollView(
        child: ConstrainedBox(
          constraints: BoxConstraints(
            minHeight: constraints.hasBoundedHeight ? constraints.maxHeight : 0,
          ),
          child: Container(
            width: double.infinity,
            padding: EdgeInsets.all(wide ? 28 : 20),
            decoration: BoxDecoration(
              gradient: const LinearGradient(
                colors: [Color(0xfffcfbff), Color(0xfff7f9ff)],
              ),
              borderRadius: BorderRadius.circular(17),
            ),
            child: Center(
              child: wide
                  ? Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        graphic,
                        const SizedBox(width: 28),
                        Flexible(child: message),
                      ],
                    )
                  : Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [graphic, const SizedBox(height: 7), message],
                    ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _footer() => Container(
    padding: const EdgeInsets.symmetric(horizontal: 22, vertical: 12),
    decoration: const BoxDecoration(
      color: Colors.white,
      border: Border(top: BorderSide(color: Color(0xffedf0f6))),
    ),
    child: const Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Icon(Icons.description_outlined, size: 15, color: Color(0xff8a94a8)),
        SizedBox(width: 8),
        Expanded(
          child: Text(
            'Transfer Excel includes positive prepared Qty only.',
            style: TextStyle(fontSize: 11, color: Color(0xff8a94a8)),
          ),
        ),
      ],
    ),
  );

  Widget _products(List<MonitorItem> filtered, bool wide) => wide
      ? SingleChildScrollView(
          child: SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: DataTable(
              headingRowColor: WidgetStateProperty.all(const Color(0xff4b356f)),
              headingTextStyle: const TextStyle(
                color: Colors.white,
                fontWeight: FontWeight.w700,
                fontSize: 12,
              ),
              dataRowMinHeight: 72,
              dataRowMaxHeight: 86,
              columnSpacing: 22,
              columns: const [
                DataColumn(label: Text('Product')),
                DataColumn(label: Text('Section')),
                DataColumn(label: Text('Required'), numeric: true),
                DataColumn(label: Text('Prepared'), numeric: true),
                DataColumn(label: Text('Result')),
                DataColumn(label: Text('Prepared by')),
                DataColumn(label: Text('Review')),
              ],
              rows: filtered
                  .map(
                    (i) => DataRow(
                      color: WidgetStateProperty.all(
                        _itemColor(i).withValues(alpha: .035),
                      ),
                      cells: [
                        DataCell(SizedBox(width: 310, child: _ProductName(i))),
                        DataCell(
                          Text(
                            i.category,
                            style: const TextStyle(fontSize: 12),
                          ),
                        ),
                        DataCell(
                          Text(
                            '${i.expected}',
                            style: const TextStyle(fontWeight: FontWeight.w800),
                          ),
                        ),
                        DataCell(
                          Text(
                            i.status == 'reserved' ? '—' : '${i.qty}',
                            style: const TextStyle(fontWeight: FontWeight.w800),
                          ),
                        ),
                        DataCell(PickingBadge(i.outcome, _itemColor(i))),
                        DataCell(
                          SizedBox(
                            width: 125,
                            child: Column(
                              mainAxisAlignment: MainAxisAlignment.center,
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  i.preparedBy.isEmpty ? '—' : i.preparedBy,
                                  style: const TextStyle(
                                    color: Colors.black,
                                    fontSize: 12,
                                  ),
                                ),
                                if (i.correctedBy.isNotEmpty)
                                  Text(
                                    'Edited: ${i.correctedBy}',
                                    style: const TextStyle(
                                      fontSize: 10,
                                      color: Colors.black54,
                                    ),
                                  ),
                              ],
                            ),
                          ),
                        ),
                        DataCell(_editButton(i)),
                      ],
                    ),
                  )
                  .toList(),
            ),
          ),
        )
      : ListView.separated(
          padding: const EdgeInsets.fromLTRB(18, 0, 18, 18),
          itemCount: filtered.length,
          separatorBuilder: (_, _) => const SizedBox(height: 10),
          itemBuilder: (context, n) {
            final i = filtered[n];
            return Container(
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                color: _itemColor(i).withValues(alpha: .04),
                border: Border.all(color: _itemColor(i).withValues(alpha: .22)),
                borderRadius: BorderRadius.circular(15),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  _ProductName(i),
                  const SizedBox(height: 10),
                  Wrap(
                    spacing: 10,
                    runSpacing: 8,
                    children: [
                      PickingBadge(i.outcome, _itemColor(i)),
                      Text(
                        'Required ${i.expected} · Prepared ${i.status == 'reserved' ? '—' : i.qty}',
                        style: const TextStyle(fontWeight: FontWeight.w700),
                      ),
                    ],
                  ),
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          '${i.category} · ${i.preparedBy.isEmpty ? 'No preparer' : i.preparedBy}',
                          style: const TextStyle(fontSize: 12),
                        ),
                      ),
                      _editButton(i),
                    ],
                  ),
                ],
              ),
            );
          },
        );

  Widget _editButton(MonitorItem i) => Row(
    mainAxisSize: MainAxisSize.min,
    children: [
      if (i.uploaded && i.lineId != null)
        SelectionContainer.disabled(
          child: IconButton(
            tooltip: 'Correction history',
            onPressed: () => showDialog<void>(
              context: context,
              builder: (_) => PickingCorrectionHistoryDialog(
                item: i,
                branch: widget.branchName,
                repository: widget.controller.repository,
              ),
            ),
            style: IconButton.styleFrom(foregroundColor: Colors.black),
            icon: const Icon(Icons.history_rounded, size: 19),
          ),
        ),
      Tooltip(
        message: i.sourceChanged
            ? 'The source order changed. Reload the picking order.'
            : i.status == 'reconciled' && i.qty > 0
            ? 'Transfer settled. Open to check an earlier save.'
            : !i.uploaded
            ? 'Upload this product from the picking app first.'
            : 'Review prepared Qty',
        child: SelectionContainer.disabled(
          child: OutlinedButton.icon(
            key: ValueKey('review-${i.code}'),
            onPressed: i.uploaded && i.lineId != null ? () => edit(i) : null,
            style: OutlinedButton.styleFrom(
              foregroundColor: Colors.black,
              backgroundColor: Colors.white,
            ),
            icon: const Icon(Icons.edit_outlined, size: 16),
            label: Text(
              i.editable ? 'Edit Qty' : 'Review Qty',
              style: const TextStyle(fontSize: 11),
            ),
          ),
        ),
      ),
    ],
  );
}

class _BranchStat extends StatelessWidget {
  final String label;
  final int? count;
  final IconData icon;
  final Color color;
  const _BranchStat({
    required this.label,
    required this.count,
    required this.icon,
    required this.color,
  });
  @override
  Widget build(BuildContext context) => SizedBox(
    height: 77,
    child: PickingDepthSurface(
      color: color,
      radius: 14,
      depth: 3,
      animate: false,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
        child: LayoutBuilder(
          builder: (context, box) => Row(
            children: [
              if (box.maxWidth > 160) ...[
                Container(
                  padding: const EdgeInsets.all(9),
                  decoration: BoxDecoration(
                    color: color.withValues(alpha: .10),
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Icon(icon, color: color, size: 23),
                ),
                const SizedBox(width: 12),
              ],
              Expanded(
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      count == null ? '—' : '$count',
                      style: TextStyle(
                        color: color,
                        fontSize: 23,
                        fontWeight: FontWeight.w800,
                        height: 1.05,
                      ),
                    ),
                    const SizedBox(height: 5),
                    Text(
                      label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 10,
                        fontWeight: FontWeight.w600,
                        color: Color(0xff65758b),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    ),
  );
}

class _BranchTab extends StatelessWidget {
  final String name;
  final int count;
  final bool selected;
  final VoidCallback onTap;
  const _BranchTab({
    required this.name,
    required this.count,
    required this.selected,
    required this.onTap,
  });
  @override
  Widget build(BuildContext context) => Material(
    color: Colors.transparent,
    child: InkWell(
      key: ValueKey('branch-tab-$name'),
      onTap: onTap,
      borderRadius: BorderRadius.circular(11),
      child: AnimatedContainer(
        duration: MediaQuery.disableAnimationsOf(context)
            ? Duration.zero
            : const Duration(milliseconds: 180),
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 12),
        decoration: BoxDecoration(
          color: selected ? Colors.white : Colors.transparent,
          borderRadius: BorderRadius.circular(11),
          boxShadow: selected
              ? [
                  const BoxShadow(
                    color: Color(0x0c303c65),
                    blurRadius: 6,
                    offset: Offset(0, 2),
                  ),
                ]
              : [],
          border: Border(
            bottom: BorderSide(
              color: selected ? pickingPalette.accent : Colors.transparent,
              width: 2,
            ),
          ),
        ),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Flexible(
              child: Text(
                name,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: selected ? FontWeight.w800 : FontWeight.w500,
                  color: Colors.black,
                ),
              ),
            ),
            const SizedBox(width: 7),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
              decoration: BoxDecoration(
                color: selected
                    ? pickingPalette.accent.withValues(alpha: .10)
                    : const Color(0xffdfe4ef),
                borderRadius: BorderRadius.circular(6),
              ),
              child: Text(
                '$count',
                style: TextStyle(
                  fontSize: 10,
                  fontWeight: FontWeight.w700,
                  color: selected
                      ? pickingPalette.accent
                      : const Color(0xff7c88a0),
                ),
              ),
            ),
          ],
        ),
      ),
    ),
  );
}

Color _itemColor(MonitorItem i) => i.sourceChanged
    ? const Color(0xffb3261e)
    : i.missing
    ? const Color(0xffc03838)
    : i.unreadable
    ? const Color(0xff8147b2)
    : i.uploaded
    ? (i.qty >= i.expected ? const Color(0xff218354) : const Color(0xffb77712))
    : const Color(0xff697587);

class _ProductName extends StatelessWidget {
  final MonitorItem item;
  const _ProductName(this.item);
  @override
  Widget build(BuildContext context) => Column(
    mainAxisSize: MainAxisSize.min,
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Text(
        item.name,
        maxLines: 2,
        overflow: TextOverflow.ellipsis,
        style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 13),
      ),
      const SizedBox(height: 3),
      Text(
        item.code,
        style: const TextStyle(fontSize: 11, color: Colors.black54),
      ),
      if (item.category == 'Medicine' && item.supplier.isNotEmpty)
        Tooltip(
          message: item.supplier,
          child: Text(
            'Supplier: ${item.supplier.length > 18 ? '${item.supplier.substring(0, 18)}…' : item.supplier}',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(fontSize: 10, color: Colors.black54),
          ),
        ),
    ],
  );
}

class _CorrectQtyDialog extends StatefulWidget {
  final MonitorItem item;
  final PickingMonitorController controller;
  const _CorrectQtyDialog({required this.item, required this.controller});
  @override
  State<_CorrectQtyDialog> createState() => _CorrectQtyDialogState();
}

class _CorrectQtyDialogState extends State<_CorrectQtyDialog> {
  late final TextEditingController qty;
  final note = TextEditingController();
  String error = '', outcome = 'not_found';
  late final CorrectionSaveController saver;
  String? restoredRequest;
  bool refreshed = false;
  bool get busy => saver.busy;
  Map<String, dynamic>? get receipt => saver.receipt;
  bool get changed => receipt != null || saver.uncertain || saver.conflict;
  @override
  void initState() {
    super.initState();
    qty = TextEditingController(
      text: widget.item.qty > 0 ? '${widget.item.qty}' : '',
    );
    outcome = widget.item.unreadable ? 'barcode_unreadable' : 'not_found';
    saver = CorrectionSaveController(widget.controller.repository, widget.item)
      ..addListener(_saveChanged);
    unawaited(saver.initialize());
  }

  void _saveChanged() {
    if (!mounted) return;
    final a = saver.attempt;
    if (a != null && restoredRequest != a.requestId) {
      restoredRequest = a.requestId;
      qty.text = '${a.qty}';
      note.text = a.note;
      outcome = a.outcome;
    }
    if (receipt != null && !refreshed) {
      refreshed = true;
      unawaited(widget.controller.refresh());
    }
    setState(() {});
  }

  @override
  void dispose() {
    saver.removeListener(_saveChanged);
    saver.dispose();
    qty.dispose();
    note.dispose();
    super.dispose();
  }

  Future<void> save() async {
    if (saver.locked) return;
    final amount = num.tryParse(qty.text.trim());
    if (amount == null ||
        !amount.isFinite ||
        amount < 0 ||
        amount > widget.item.expected) {
      setState(
        () => error = 'Enter a total Qty from 0 to ${widget.item.expected}.',
      );
      return;
    }
    setState(() => error = '');
    await saver.save(
      amount,
      amount > 0
          ? (outcome == 'barcode_unreadable' ? outcome : 'prepared')
          : (outcome == 'prepared' ? 'not_found' : outcome),
      false,
      note.text.trim(),
    );
  }

  @override
  Widget build(BuildContext context) {
    final item = saver.originalItem, amount = num.tryParse(qty.text.trim());
    final old = {
      for (final b in item.batches) b['batch_no'] as String: b['qty'] as num,
    };
    final batches = List<Map<String, dynamic>>.from(
      receipt?['batches'] as List? ?? item.batches,
    );
    final additions = [
      for (final b in batches)
        if ((b['qty'] as num) > (old[b['batch_no']] ?? 0))
          {
            'batch_no': b['batch_no'],
            'qty': (b['qty'] as num) - (old[b['batch_no']] ?? 0),
          },
    ];
    return PopScope(
      canPop: !busy,
      child: SelectionArea(
        child: Dialog(
          backgroundColor: Colors.white,
          insetPadding: const EdgeInsets.all(16),
          clipBehavior: Clip.antiAlias,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(23),
          ),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 580, maxHeight: 760),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                DashboardWaveHeader(
                  palette: pickingPalette,
                  modal: true,
                  child: Padding(
                    padding: const EdgeInsets.all(22),
                    child: Row(
                      children: [
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                receipt == null
                                    ? 'REVIEW UPLOADED QTY'
                                    : 'QTY SAVED',
                                style: const TextStyle(
                                  color: Colors.white70,
                                  fontSize: 10,
                                  letterSpacing: 1.4,
                                ),
                              ),
                              const SizedBox(height: 8),
                              Text(
                                item.name,
                                style: const TextStyle(
                                  color: Colors.white,
                                  fontSize: 21,
                                  fontWeight: FontWeight.w800,
                                ),
                              ),
                              const SizedBox(height: 7),
                              Text(
                                item.code,
                                style: const TextStyle(
                                  color: Colors.white70,
                                  fontSize: 12,
                                ),
                              ),
                            ],
                          ),
                        ),
                        SelectionContainer.disabled(
                          child: IconButton(
                            onPressed: busy
                                ? null
                                : () => Navigator.pop(context, changed),
                            style: IconButton.styleFrom(
                              foregroundColor: Colors.white,
                              disabledForegroundColor: Colors.white54,
                            ),
                            icon: const Icon(Icons.close),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                Flexible(
                  child: SingleChildScrollView(
                    padding: const EdgeInsets.all(23),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Container(
                          padding: const EdgeInsets.all(16),
                          decoration: BoxDecoration(
                            color: pickingPalette.surface,
                            border: Border.all(color: pickingPalette.border),
                            borderRadius: BorderRadius.circular(15),
                          ),
                          child: Row(
                            children: [
                              const Expanded(
                                child: Text(
                                  'Required Qty',
                                  style: TextStyle(fontWeight: FontWeight.w700),
                                ),
                              ),
                              Text(
                                '${item.expected}',
                                style: const TextStyle(
                                  fontWeight: FontWeight.w800,
                                  fontSize: 26,
                                ),
                              ),
                              const SizedBox(width: 16),
                              Text(
                                'Previous: ${item.qty}',
                                style: const TextStyle(
                                  fontSize: 12,
                                  color: Colors.black54,
                                ),
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(height: 18),
                        if (receipt == null) ...[
                          SelectionContainer.disabled(
                            child: TextField(
                              key: const ValueKey('store-correct-qty'),
                              controller: qty,
                              autofocus: true,
                              enabled: !saver.locked,
                              keyboardType:
                                  const TextInputType.numberWithOptions(
                                    decimal: true,
                                  ),
                              inputFormatters: [
                                FilteringTextInputFormatter.allow(
                                  RegExp(r'[0-9.]'),
                                ),
                              ],
                              onChanged: (_) => setState(() {}),
                              decoration: const InputDecoration(
                                labelText: 'Prepared Qty (total)',
                                hintText: 'Enter actual prepared Qty',
                                border: OutlineInputBorder(),
                              ),
                            ),
                          ),
                          const SizedBox(height: 12),
                          if (amount != null && amount > 0)
                            SelectionContainer.disabled(
                              child: CheckboxListTile(
                                contentPadding: EdgeInsets.zero,
                                title: const Text('Barcode unreadable'),
                                subtitle: const Text(
                                  'Keep the prepared quantity and send this product for Store review.',
                                ),
                                value: outcome == 'barcode_unreadable',
                                onChanged: saver.locked
                                    ? null
                                    : (v) => setState(
                                        () => outcome = v == true
                                            ? 'barcode_unreadable'
                                            : 'prepared',
                                      ),
                              ),
                            ),
                          if (amount == 0)
                            SelectionContainer.disabled(
                              child: DropdownButtonFormField<String>(
                                initialValue: outcome == 'prepared'
                                    ? 'not_found'
                                    : outcome,
                                decoration: const InputDecoration(
                                  labelText: 'Why Qty is zero',
                                  border: OutlineInputBorder(),
                                ),
                                items: const [
                                  DropdownMenuItem(
                                    value: 'not_found',
                                    child: Text('Not found'),
                                  ),
                                  DropdownMenuItem(
                                    value: 'barcode_unreadable',
                                    child: Text('Barcode unreadable'),
                                  ),
                                ],
                                onChanged: saver.locked
                                    ? null
                                    : (v) {
                                        if (v != null) {
                                          setState(() => outcome = v);
                                        }
                                      },
                              ),
                            ),
                          if (amount != null && amount > item.qty)
                            const Padding(
                              padding: EdgeInsets.only(top: 12),
                              child: Text(
                                'Additional Qty is reserved from the earliest-expiry batches. After saving, take only the additional units shown below.',
                                style: TextStyle(
                                  fontSize: 12,
                                  color: Colors.black54,
                                ),
                              ),
                            ),
                          const SizedBox(height: 12),
                          SelectionContainer.disabled(
                            child: TextField(
                              controller: note,
                              enabled: !saver.locked,
                              maxLength: 500,
                              maxLines: 2,
                              decoration: const InputDecoration(
                                labelText: 'Note (optional)',
                                border: OutlineInputBorder(),
                              ),
                            ),
                          ),
                        ] else ...[
                          PickingBadge(
                            'Saved · Prepared Qty ${receipt!['qty']}',
                            const Color(0xff218354),
                          ),
                          const SizedBox(height: 18),
                          if (saver.superseded)
                            const Text(
                              'This save succeeded. A newer update exists. Close to see the latest Qty and batches.',
                            ),
                          if (!saver.superseded && additions.isNotEmpty) ...[
                            const Text(
                              'Additional units to take',
                              style: TextStyle(
                                fontWeight: FontWeight.w800,
                                fontSize: 17,
                              ),
                            ),
                            const SizedBox(height: 9),
                            for (final b in additions) _batch(b),
                            const SizedBox(height: 12),
                          ],
                          if (!saver.superseded && batches.isNotEmpty) ...[
                            const Text(
                              'Total prepared batches',
                              style: TextStyle(fontWeight: FontWeight.w700),
                            ),
                            const SizedBox(height: 8),
                            for (final b in batches) _batch(b),
                          ],
                          if (!saver.superseded && batches.isEmpty)
                            const Text(
                              'No stock remains reserved for this item.',
                            ),
                        ],
                        if (saver.uncertain)
                          Padding(
                            padding: const EdgeInsets.only(top: 12),
                            child: Wrap(
                              spacing: 8,
                              runSpacing: 8,
                              children: [
                                SelectionContainer.disabled(
                                  child: OutlinedButton.icon(
                                    onPressed: busy ? null : saver.check,
                                    style: OutlinedButton.styleFrom(
                                      foregroundColor: Colors.black,
                                    ),
                                    icon: const Icon(Icons.sync),
                                    label: const Text('Check saved status'),
                                  ),
                                ),
                                SelectionContainer.disabled(
                                  child: OutlinedButton.icon(
                                    onPressed: busy ? null : saver.retry,
                                    style: OutlinedButton.styleFrom(
                                      foregroundColor: Colors.black,
                                    ),
                                    icon: const Icon(Icons.replay),
                                    label: const Text('Retry same save'),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        if (error.isNotEmpty || saver.error.isNotEmpty)
                          Padding(
                            padding: const EdgeInsets.only(top: 12),
                            child: Text(
                              saver.error.isNotEmpty ? saver.error : error,
                              style: const TextStyle(
                                color: Color(0xffb3261e),
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ),
                      ],
                    ),
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(23, 8, 23, 20),
                  child: LayoutBuilder(
                    builder: (context, constraints) {
                      final actions = <Widget>[
                        if (receipt == null && !saver.conflict)
                          SelectionContainer.disabled(
                            child: TextButton(
                              onPressed: busy
                                  ? null
                                  : () => Navigator.pop(context, changed),
                              style: TextButton.styleFrom(
                                foregroundColor: Colors.black,
                              ),
                              child: const Text('Cancel'),
                            ),
                          ),
                        const SizedBox(width: 12),
                        SelectionContainer.disabled(
                          child: FilledButton.icon(
                            key: const ValueKey('store-save-qty'),
                            onPressed: busy || saver.uncertain
                                ? null
                                : receipt == null && !saver.conflict
                                ? save
                                : () => Navigator.pop(context, true),
                            style: FilledButton.styleFrom(
                              foregroundColor: Colors.white,
                              backgroundColor: pickingPalette.accent,
                            ),
                            icon: busy
                                ? const SizedBox(
                                    width: 16,
                                    height: 16,
                                    child: CircularProgressIndicator(
                                      strokeWidth: 2,
                                      color: Colors.white,
                                    ),
                                  )
                                : Icon(
                                    receipt == null
                                        ? Icons.save_outlined
                                        : Icons.check,
                                  ),
                            label: Text(
                              saver.conflict
                                  ? 'Close & refresh'
                                  : receipt == null
                                  ? 'Reserve & save Qty'
                                  : 'Done',
                            ),
                          ),
                        ),
                      ];
                      return constraints.maxWidth < 450
                          ? Wrap(
                              alignment: WrapAlignment.end,
                              runSpacing: 8,
                              children: actions,
                            )
                          : Row(
                              mainAxisAlignment: MainAxisAlignment.end,
                              children: actions,
                            );
                    },
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _batch(Map<String, dynamic> b) => Container(
    margin: const EdgeInsets.only(bottom: 7),
    padding: const EdgeInsets.all(13),
    decoration: BoxDecoration(
      color: pickingPalette.surface,
      borderRadius: BorderRadius.circular(12),
      border: Border.all(color: pickingPalette.border),
    ),
    child: Row(
      children: [
        const Text(
          'Batch ',
          style: TextStyle(fontSize: 11, color: Colors.black54),
        ),
        Expanded(
          child: Text(
            '${b['batch_no']}',
            style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 17),
          ),
        ),
        Text(
          '${b['qty']}',
          style: const TextStyle(fontSize: 23, fontWeight: FontWeight.w800),
        ),
      ],
    ),
  );
}
