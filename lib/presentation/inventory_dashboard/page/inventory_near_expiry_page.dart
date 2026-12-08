import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import '../../../core/utils/inventory_near_expiry_export.dart';
import '../../../core/utils/stock_excel_export.dart';
import '../../../core/utils/store_branch_identity_registry.dart';
import '../../../data/repositories/inventory_near_expiry_repository.dart';
import '../../../domain/entities/inventory_near_expiry.dart';
import '../../branch_near_expiry/branch_expiry_month_picker.dart';
import '../../widgets/dashboard_theme.dart';
import '../widgets/inventory_near_expiry_branches.dart';
import '../widgets/inventory_near_expiry_grid.dart';
import '../widgets/inventory_near_expiry_style.dart';

class InventoryNearExpiryPage extends StatefulWidget {
  const InventoryNearExpiryPage({
    super.key,
    this.repository,
    this.now,
    this.onExport,
  });
  final InventoryNearExpiryRepository? repository;
  final DateTime? now;
  final Future<void> Function(InventoryExpiryReport, List<InventoryExpiryRow>)?
  onExport;
  @override
  State<InventoryNearExpiryPage> createState() =>
      _InventoryNearExpiryPageState();
}

class _InventoryNearExpiryPageState extends State<InventoryNearExpiryPage> {
  late final InventoryNearExpiryRepository _repository;
  late DateTime _month;
  InventoryExpiryReport? _report;
  InventoryExpiryProgress? _progress;
  bool _loading = true, _exporting = false;
  String? _error, _exportError, _branch;
  String _query = '';
  int _epoch = 0;
  final _search = TextEditingController();
  final _grid = GlobalKey<InventoryNearExpiryGridState>();
  @override
  void initState() {
    super.initState();
    _month = nearExpiryUaeMonth(widget.now);
    _repository =
        widget.repository ??
        InventoryNearExpiryRepository(
          SupabaseInventoryExpiryReader(Supabase.instance.client),
        );
    _load();
  }

  @override
  void dispose() {
    _epoch++;
    _search.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    final epoch = ++_epoch;
    setState(() {
      _loading = true;
      _error = null;
      _exportError = null;
      _progress = null;
    });
    try {
      final report = await _repository.load(
        _month,
        isCurrent: () => mounted && epoch == _epoch,
        onProgress: (p) {
          if (mounted && epoch == _epoch) setState(() => _progress = p);
        },
      );
      if (!mounted || epoch != _epoch) return;
      setState(() {
        _report = report;
        if (!report.branches.any(
          (b) => b.name == _branch && b.confirmedAt != null,
        )) {
          _branch = null;
        }
      });
    } catch (error) {
      if (mounted && epoch == _epoch) {
        setState(
          () => _error = error is StateError
              ? error.message.toString()
              : 'Could not check every branch. Refresh to load the complete month.',
        );
      }
    } finally {
      if (mounted && epoch == _epoch) setState(() => _loading = false);
    }
  }

  Future<void> _chooseMonth() async {
    final current = nearExpiryUaeMonth(widget.now);
    final selected = await showDialog<DateTime>(
      context: context,
      builder: (c) => AlertDialog(
        backgroundColor: Colors.white,
        surfaceTintColor: Colors.transparent,
        title: const Text('Choose review month'),
        content: SizedBox(
          width: 336,
          child: BranchExpiryMonthPicker(
            selected: _month,
            allowedMonths: [
              for (var y = 2020; y <= current.year; y++)
                for (var m = 1; m <= 12; m++)
                  if (DateTime(y, m).compareTo(current) <= 0) DateTime(y, m),
            ],
            onSelected: (m) => Navigator.pop(c, m),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(c),
            style: TextButton.styleFrom(foregroundColor: Colors.black),
            child: const Text('Cancel'),
          ),
        ],
      ),
    );
    if (!mounted || selected == null || selected == _month) return;
    setState(() {
      _month = selected;
      _report = null;
      _branch = null;
    });
    await _load();
  }

  Future<void> _branches({bool unfinishedOnly = false}) async {
    final report = _report;
    if (report == null || _loading || _error != null) return;
    final branch = await showInventoryExpiryBranches(
      context,
      report,
      unfinishedOnly: unfinishedOnly,
    );
    if (!mounted || branch == null) return;
    setState(() {
      _branch = branch;
      _query = '';
      _search.clear();
    });
  }

  List<InventoryExpiryRow> _filteredRows(InventoryExpiryReport report) => report
      .rows
      .where(
        (r) =>
            (_branch == null || r.branch == _branch) &&
            (_query.isEmpty ||
                '${StoreBranchIdentityRegistry.displayName(r.branch)} ${r.first.itemCode} ${r.first.itemName} ${r.first.batch} ${r.projects}'
                    .toLowerCase()
                    .contains(_query)),
      )
      .toList();

  Future<void> _export() async {
    final report = _report;
    if (report == null || _loading || _error != null || _exporting) return;
    final epoch = _epoch;
    final rows = List<InventoryExpiryRow>.of(
      _grid.currentState?.visibleRows ?? _filteredRows(report),
    );
    setState(() {
      _exporting = true;
      _exportError = null;
    });
    try {
      await _repository.reader.checkInventoryAccess();
      if (!mounted || epoch != _epoch) return;
      if (widget.onExport != null) {
        await widget.onExport!(report, rows);
      } else {
        await saveStockExcelBytes(
          buildInventoryNearExpiryExcel(report, rows),
          'inventory_near_expiry_${DateFormat('yyyy_MM').format(report.month)}.xlsx',
        );
      }
    } catch (error) {
      if (mounted && epoch == _epoch) {
        setState(
          () => _exportError = error is StateError
              ? error.message.toString()
              : 'The report could not be exported. Please try again.',
        );
      }
    } finally {
      if (mounted) setState(() => _exporting = false);
    }
  }

  @override
  Widget build(BuildContext context) => ValueListenableBuilder(
    valueListenable: StoreBranchIdentityRegistry.groups,
    builder: (context, _, _) => ColoredBox(
      color: InventoryExpiryStyle.palette.surface,
      child: LayoutBuilder(
        builder: (context, constraints) {
          final narrow = constraints.maxWidth < 700;
          final report = _report;
          final rows = report == null
              ? <InventoryExpiryRow>[]
              : _filteredRows(report);
          final sections = <Widget>[
            _header(narrow),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 14, 16, 12),
              child: _metrics(narrow),
            ),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: _toolbar(rows, narrow),
            ),
            if (_exportError != null)
              Padding(
                padding: const EdgeInsets.all(12),
                child: Text(
                  _exportError!,
                  style: const TextStyle(color: Colors.red),
                ),
              ),
            const SizedBox(height: 10),
            if (report != null && report.conversionIssues > 0 && !_loading)
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
                child: Text(
                  '${report.conversionIssues} product(s) need their unit setup checked. No conversion is guessed.',
                  style: const TextStyle(
                    color: Color(0xFFB45309),
                    fontSize: 12,
                  ),
                ),
              ),
          ];
          Widget table = Container(
            margin: const EdgeInsets.fromLTRB(16, 0, 16, 14),
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(16),
              border: Border.all(color: InventoryExpiryStyle.line),
            ),
            clipBehavior: Clip.antiAlias,
            child: _table(rows),
          );
          if (narrow || constraints.maxHeight < 560) {
            return SingleChildScrollView(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  ...sections,
                  SizedBox(height: 480, child: table),
                ],
              ),
            );
          }
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              ...sections,
              Expanded(child: table),
            ],
          );
        },
      ),
    ),
  );

  Widget _header(bool narrow) => DashboardWaveHeader(
    palette: InventoryExpiryStyle.palette,
    child: Padding(
      padding: EdgeInsets.fromLTRB(narrow ? 20 : 28, 18, 20, 18),
      child: Wrap(
        alignment: WrapAlignment.spaceBetween,
        crossAxisAlignment: WrapCrossAlignment.center,
        spacing: 24,
        runSpacing: 14,
        children: [
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: Colors.white.withValues(alpha: .13),
                  borderRadius: BorderRadius.circular(14),
                ),
                child: const Icon(
                  Icons.event_available_outlined,
                  color: Colors.white,
                  size: 27,
                ),
              ),
              const SizedBox(width: 14),
              const Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Near Expiry',
                    style: TextStyle(
                      color: Colors.white,
                      fontSize: 25,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  Text(
                    'Confirmed branch submissions',
                    style: TextStyle(color: Color(0xFFDEEFFB), fontSize: 12),
                  ),
                ],
              ),
            ],
          ),
          InventoryExpiryStyle.button(
            DateFormat('MMMM yyyy').format(_month),
            Icons.calendar_month_outlined,
            _exporting ? null : _chooseMonth,
            key: const ValueKey('inventory-expiry-month'),
          ),
        ],
      ),
    ),
  );

  Widget _metrics(bool narrow) {
    final r = _report;
    final confirmed = r?.count(NearExpiryBranchStatus.confirmed) ?? 0;
    final total = r?.branches.length ?? 0;
    final metrics = [
      (
        'branches',
        'Branches',
        total,
        Icons.storefront_outlined,
        const Color(0xFF1682BF),
        false,
      ),
      (
        'confirmed',
        'Confirmed',
        confirmed,
        Icons.task_alt,
        const Color(0xFF128566),
        false,
      ),
      (
        'pending',
        'Not finished',
        total - confirmed,
        Icons.pending_actions_outlined,
        const Color(0xFFC38A24),
        true,
      ),
      (
        'products',
        'Received products',
        r?.rows.length ?? 0,
        Icons.inventory_2_outlined,
        const Color(0xFF7963C8),
        false,
      ),
    ];
    return LayoutBuilder(
      builder: (context, c) => Wrap(
        spacing: 12,
        runSpacing: 10,
        children: [
          for (final (id, label, count, icon, color, unfinished) in metrics)
            SizedBox(
              width: (c.maxWidth - (narrow ? 12 : 36)) / (narrow ? 2 : 4),
              height: 82,
              child: DashboardMetricCard(
                id: id,
                title: label,
                count: count,
                displayValue: _loading || _error != null ? '—' : null,
                icon: icon,
                color: color,
                background: [Colors.white, color.withValues(alpha: .09)],
                small: true,
                selected: false,
                onTap:
                    _loading || _error != null || r == null || id == 'products'
                    ? null
                    : () => _branches(unfinishedOnly: unfinished),
                keyPrefix: 'inventory-expiry-metric',
              ),
            ),
        ],
      ),
    );
  }

  Widget _toolbar(List<InventoryExpiryRow> rows, bool narrow) {
    final ready = !_loading && _error == null && _report != null;
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: InventoryExpiryStyle.line),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          LayoutBuilder(
            builder: (context, constraints) {
              const title = Text(
                'Confirmed products',
                style: TextStyle(
                  fontWeight: FontWeight.w700,
                  color: InventoryExpiryStyle.ink,
                  fontSize: 18,
                ),
              );
              final actions = [
                InventoryExpiryStyle.button(
                  'Branch status',
                  Icons.storefront_outlined,
                  ready ? () => _branches() : null,
                  key: const ValueKey('inventory-expiry-branches'),
                ),
                InventoryExpiryStyle.button(
                  'Refresh',
                  Icons.refresh,
                  _loading || _exporting ? null : _load,
                  key: const ValueKey('inventory-expiry-refresh'),
                ),
                Tooltip(
                  message:
                      'Exports matching products and a separate sheet with every branch status.',
                  child: InventoryExpiryStyle.button(
                    _exporting ? 'Exporting…' : 'Export Excel',
                    Icons.file_download_outlined,
                    ready && !_exporting ? _export : null,
                    primary: true,
                    key: const ValueKey('inventory-expiry-export'),
                  ),
                ),
              ];
              if (constraints.maxWidth >= 780) {
                return Row(
                  children: [
                    Expanded(child: title),
                    Wrap(spacing: 9, runSpacing: 8, children: actions),
                  ],
                );
              }
              return Wrap(
                spacing: 9,
                runSpacing: 8,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [title, ...actions],
              );
            },
          ),
          const SizedBox(height: 12),
          LayoutBuilder(
            builder: (context, c) {
              final search = TextField(
                key: const ValueKey('inventory-expiry-search'),
                controller: _search,
                enabled: ready && !_exporting,
                decoration: InventoryExpiryStyle.input(
                  'Search product, code, batch or branch…',
                  Icons.search,
                ),
                onChanged: (v) =>
                    setState(() => _query = v.trim().toLowerCase()),
              );
              final branches = DropdownButtonFormField<String>(
                key: ValueKey('inventory-expiry-filter-${_branch ?? 'all'}'),
                initialValue: _branch ?? '',
                isExpanded: true,
                decoration: InventoryExpiryStyle.input(
                  'All confirmed branches',
                  Icons.storefront_outlined,
                ),
                items: [
                  const DropdownMenuItem(
                    value: '',
                    child: Text('All confirmed branches'),
                  ),
                  for (final b
                      in _report?.branches ?? <InventoryExpiryBranch>[])
                    if (b.confirmedAt != null)
                      DropdownMenuItem(
                        value: b.name,
                        child: Text(
                          StoreBranchIdentityRegistry.displayName(b.name),
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                ],
                onChanged: ready && !_exporting
                    ? (v) => setState(() => _branch = v == '' ? null : v)
                    : null,
              );
              return narrow
                  ? Column(
                      children: [search, const SizedBox(height: 8), branches],
                    )
                  : Row(
                      children: [
                        Expanded(flex: 3, child: search),
                        const SizedBox(width: 12),
                        Expanded(flex: 2, child: branches),
                      ],
                    );
            },
          ),
          const SizedBox(height: 8),
          Text(
            'Only Confirm month results are received here. Quantities combine units for the same product, batch and expiry.',
            style: const TextStyle(
              fontSize: 11,
              color: InventoryExpiryStyle.muted,
            ),
          ),
        ],
      ),
    );
  }

  Widget _table(List<InventoryExpiryRow> rows) {
    if (_loading) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(28),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 440),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Icon(
                  Icons.cloud_download_outlined,
                  size: 36,
                  color: InventoryExpiryStyle.ink,
                ),
                const SizedBox(height: 15),
                Text(
                  _progress?.message ?? 'Checking Inventory access…',
                  textAlign: TextAlign.center,
                  style: const TextStyle(color: InventoryExpiryStyle.ink),
                ),
                const SizedBox(height: 14),
                LinearProgressIndicator(value: _progress?.fraction),
                if (_progress?.fraction != null)
                  Padding(
                    padding: const EdgeInsets.only(top: 8),
                    child: Text('${(_progress!.fraction! * 100).floor()}%'),
                  ),
              ],
            ),
          ),
        ),
      );
    }
    if (_error != null) {
      return _empty(
        Icons.cloud_off_outlined,
        'Could not load the complete month',
        _error!,
        retry: true,
      );
    }
    if (_report?.rows.isEmpty ?? true) {
      return _empty(
        Icons.inbox_outlined,
        'No confirmed submissions yet',
        'Projects stay with the branch until Confirm month. Use Branch status to see who has not finished.',
      );
    }
    if (rows.isEmpty) {
      return _empty(
        Icons.search_off,
        'No matching products',
        'Change the search or branch filter to see more results.',
      );
    }
    return InventoryNearExpiryGrid(key: _grid, rows: rows);
  }

  Widget _empty(
    IconData icon,
    String title,
    String message, {
    bool retry = false,
  }) => Center(
    child: Padding(
      padding: const EdgeInsets.all(24),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 460),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 44, color: InventoryExpiryStyle.palette.accent),
            const SizedBox(height: 14),
            Text(
              title,
              textAlign: TextAlign.center,
              style: const TextStyle(
                color: InventoryExpiryStyle.ink,
                fontSize: 19,
                fontWeight: FontWeight.w700,
              ),
            ),
            const SizedBox(height: 8),
            Text(
              message,
              textAlign: TextAlign.center,
              style: const TextStyle(
                color: InventoryExpiryStyle.muted,
                fontSize: 12,
              ),
            ),
            const SizedBox(height: 16),
            if (retry)
              InventoryExpiryStyle.button(
                'Try again',
                Icons.refresh,
                _load,
                primary: true,
              )
            else if (_report != null)
              InventoryExpiryStyle.button(
                'Branch status',
                Icons.storefront_outlined,
                () => _branches(),
              ),
          ],
        ),
      ),
    ),
  );
}
