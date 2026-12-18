import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../../core/config/all_branches_trial_config.dart';
import '../../../core/utils/online_master_trial_workbook.dart';
import '../../../core/utils/stock_excel_export.dart';
import '../widgets/online_master_trial_grid.dart';

const _ranks = ['A', 'B', 'C', 'N', 'M', 'T', 'S', 'REVIEW'];
const _pageSize = 50;
const _navy = masterInk;
const _teal = masterTeal;
final _integer = NumberFormat.decimalPattern();

String _pct(Object? value) =>
    value is num ? '${(value * 100).toStringAsFixed(1)}%' : '—';

class OnlineMasterTrialPage extends StatefulWidget {
  const OnlineMasterTrialPage({super.key, this.client, this.saveFile});
  final SupabaseClient? client;
  final Future<void> Function(Uint8List, String)? saveFile;
  @override
  State<OnlineMasterTrialPage> createState() => _OnlineMasterTrialPageState();
}

class _OnlineMasterTrialPageState extends State<OnlineMasterTrialPage> {
  late final _client = widget.client ?? Supabase.instance.client;
  late final _user = _client.auth.currentUser?.id;
  final _search = TextEditingController();
  final _tables = <OnlineMasterSheet, OnlineMasterTable>{};
  final _sheetLoads = <OnlineMasterSheet, Future<OnlineMasterTable>>{};
  final _columns = {
    for (final sheet in OnlineMasterSheet.values) sheet: sheet.displayOrder,
  };
  OnlineMasterSheet _sheet = OnlineMasterSheet.products;
  Map<String, dynamic>? _state;
  Future<Uint8List>? _file;
  List<List<Object?>> _filtered = [], _pageRows = [];
  String _branch = '', _rank = '';
  int _page = 0, _request = 0;
  int? _progress, _sort;
  bool _ascending = true, _busy = true, _exporting = false, _error = false;
  Timer? _searchTimer;

  @override
  void initState() {
    super.initState();
    _load(refresh: true);
  }

  @override
  void dispose() {
    _searchTimer?.cancel();
    _search.dispose();
    super.dispose();
  }

  void _checkAccess() {
    if (!mounted ||
        !AllBranchesTrialConfig.canAccess(_user) ||
        _client.auth.currentUser?.id != _user) {
      throw StateError('Sign in with your Inventory account.');
    }
  }

  Future<dynamic> _read(
    String action, {
    String generation = '',
    int offset = 0,
  }) async {
    _checkAccess();
    final data = await _client.rpc(
      'get_local_online_master_trial',
      params: {
        'p_action': action,
        'p_generation': generation,
        'p_offset': offset,
      },
    );
    _checkAccess();
    return data;
  }

  Future<Uint8List> _download(Map<String, dynamic> state) async {
    final total = state['bytes'] as int;
    final generation = state['generation'] as String;
    const size = 262144;
    const parallel = 5;
    final bytes = BytesBuilder(copy: false);
    for (var offset = 0; offset < total; offset += size * parallel) {
      final parts = await Future.wait([
        for (
          var i = offset;
          i < math.min(total, offset + size * parallel);
          i += size
        )
          _read('file', generation: generation, offset: i),
      ]);
      for (final part in parts) {
        bytes.add(
          base64.decode((part as String).replaceAll(RegExp(r'\s'), '')),
        );
      }
      if (mounted && identical(state, _state)) {
        setState(() => _progress = (bytes.length * 100 / total).round());
      }
    }
    final result = bytes.takeBytes();
    if (result.length != total ||
        sha256.convert(result).toString() != generation) {
      throw const FormatException('Incomplete workbook');
    }
    return result;
  }

  Future<void> _load({bool refresh = false}) async {
    final request = ++_request;
    final sheet = _sheet;
    setState(() {
      _busy = true;
      _error = false;
      if (refresh) {
        _file = null;
        _tables.clear();
        _sheetLoads.clear();
        _progress = null;
      }
    });
    try {
      final state = refresh || _state == null
          ? Map<String, dynamic>.from(await _read('state') as Map)
          : _state!;
      if (!mounted || request != _request) return;
      setState(() => _state = state);
      var table = _tables[sheet];
      if (table == null) {
        final bytes = await (_file ??= _download(state));
        if (!mounted || request != _request) return;
        setState(() => _progress = null);
        table = await _sheetLoads.putIfAbsent(
          sheet,
          () => readOnlineMasterTable(bytes, sheet),
        );
        final expected =
            state[sheet == OnlineMasterSheet.products ? 'products' : 'rows'];
        if (table.rows.length != expected) {
          throw FormatException('Incomplete ${sheet.title}');
        }
      }
      if (!mounted || request != _request) return;
      _checkAccess();
      setState(() {
        _tables[sheet] = table!;
        _sheetLoads.remove(sheet);
        _busy = false;
        _applyFilters();
      });
    } catch (_) {
      if (mounted && request == _request) {
        setState(() {
          _file = null;
          _sheetLoads.remove(sheet);
          _progress = null;
          _busy = false;
          _error = true;
        });
      }
    }
  }

  Future<void> _export() async {
    if (_exporting || _state == null) return;
    final state = _state!;
    setState(() => _exporting = true);
    try {
      final current = await _read('state') as Map;
      if (current['generation'] != state['generation']) {
        throw StateError('The report has changed');
      }
      final file = await (_file ??= _download(state));
      _checkAccess();
      await (widget.saveFile ?? saveStockExcelBytes)(
        file,
        'Online Master ${state['sales_end']}.xlsx',
      );
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Could not export Excel. Reload and try again.'),
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _exporting = false);
    }
  }

  void _pickSheet(OnlineMasterSheet sheet) {
    if (sheet == _sheet) return;
    setState(() {
      _sheet = sheet;
      _sort = null;
      _ascending = true;
    });
    _load();
  }

  void _applyFilters() {
    final query = _search.text.trim().toLowerCase();
    final table = _tables[_sheet];
    _filtered = [
      for (final row in table?.rows ?? const <List<Object?>>[])
        if ((_rank.isEmpty || row[_sheet.rank] == _rank) &&
            (_sheet != OnlineMasterSheet.branches ||
                _branch.isEmpty ||
                row[0] == _branch) &&
            (query.isEmpty ||
                '${row[_sheet.name]}'.toLowerCase().contains(query) ||
                '${row[_sheet.code]}'.toLowerCase().contains(query)))
          row,
    ];
    final sort = _sort;
    if (sort != null) {
      _filtered.sort((a, b) {
        final left = a[sort], right = b[sort];
        if (left == null) return right == null ? 0 : 1;
        if (right == null) return -1;
        final comparison = left is num && right is num
            ? left.compareTo(right)
            : '$left'.compareTo('$right');
        return _ascending ? comparison : -comparison;
      });
    }
    _showPage(0);
  }

  void _showPage(int page) {
    _page = page;
    final start = page * _pageSize;
    _pageRows = _filtered.sublist(
      start,
      math.min(start + _pageSize, _filtered.length),
    );
  }

  void _sortBy(int column) => setState(() {
    _ascending = _sort != column || !_ascending;
    _sort = column;
    _applyFilters();
  });

  Future<void> _chooseColumns(OnlineMasterTable table) async {
    final sheet = _sheet;
    final selected = _columns[sheet]!.toSet();
    final result = await showDialog<Set<int>>(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, update) => AlertDialog(
          backgroundColor: Colors.white,
          surfaceTintColor: Colors.transparent,
          title: Text('${sheet.title} columns'),
          content: SizedBox(
            width: 420,
            child: ListView(
              shrinkWrap: true,
              children: [
                for (final column in sheet.displayOrder)
                  CheckboxListTile(
                    value: selected.contains(column),
                    contentPadding: EdgeInsets.zero,
                    title: Text(
                      sheet
                          .label(column, table.headers[column])
                          .replaceAll('\n', ' · '),
                    ),
                    onChanged: column == sheet.rank || column == sheet.name
                        ? null
                        : (visible) => update(() {
                            if (visible == true) {
                              selected.add(column);
                            } else {
                              selected.remove(column);
                            }
                          }),
                  ),
              ],
            ),
          ),
          actions: [
            TextButton(
              style: TextButton.styleFrom(foregroundColor: Colors.black),
              onPressed: () =>
                  update(() => selected.addAll(sheet.displayOrder)),
              child: const Text('Show all'),
            ),
            FilledButton(
              style: FilledButton.styleFrom(
                backgroundColor: _teal,
                foregroundColor: Colors.white,
              ),
              onPressed: () => Navigator.pop(context, selected),
              child: const Text('Apply'),
            ),
          ],
        ),
      ),
    );
    if (mounted && result != null) {
      setState(
        () => _columns[sheet] = sheet.displayOrder
            .where(result.contains)
            .toList(),
      );
    }
  }

  Future<void> _openDetails(OnlineMasterTable table, List<Object?> row) async {
    final sheet = _sheet;
    final seeBranches = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        backgroundColor: Colors.white,
        surfaceTintColor: Colors.transparent,
        title: Text(
          '${row[sheet.name]}',
          style: const TextStyle(color: _navy, fontWeight: FontWeight.w800),
        ),
        content: SizedBox(
          width: 660,
          child: SingleChildScrollView(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (sheet == OnlineMasterSheet.products && row[27] != null)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 12),
                    child: Text(
                      '${row[27]}',
                      style: const TextStyle(color: _navy, fontSize: 15),
                    ),
                  ),
                for (final i in sheet.displayOrder)
                  if (i != sheet.name &&
                      !(i == 27 && sheet == OnlineMasterSheet.products))
                    DecoratedBox(
                      decoration: const BoxDecoration(
                        border: Border(bottom: BorderSide(color: masterBorder)),
                      ),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(vertical: 9),
                        child: Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Expanded(
                              child: Text(
                                sheet.label(i, table.headers[i]),
                                style: const TextStyle(
                                  color: Color(0xff475e7a),
                                ),
                              ),
                            ),
                            const SizedBox(width: 14),
                            Expanded(
                              child: SelectableText(
                                masterValue(sheet, i, row[i]),
                                style: const TextStyle(
                                  color: _navy,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
              ],
            ),
          ),
        ),
        actions: [
          TextButton(
            style: TextButton.styleFrom(foregroundColor: Colors.black),
            onPressed: () => Navigator.pop(context),
            child: const Text('Close'),
          ),
          if (sheet == OnlineMasterSheet.products)
            FilledButton.icon(
              style: FilledButton.styleFrom(
                backgroundColor: _teal,
                foregroundColor: Colors.white,
              ),
              onPressed: () => Navigator.pop(context, true),
              icon: const Icon(Icons.storefront_outlined),
              label: const Text('View branches'),
            ),
        ],
      ),
    );
    if (mounted && seeBranches == true) {
      _search.text = '${row[sheet.code]}';
      _branch = '';
      _rank = '';
      _pickSheet(OnlineMasterSheet.branches);
    }
  }

  void _availability() => showDialog<void>(
    context: context,
    builder: (context) => AlertDialog(
      backgroundColor: Colors.white,
      surfaceTintColor: Colors.transparent,
      title: const Text('Stock for 21 days'),
      content: SingleChildScrollView(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            const Text(
              'Share of products in each rank with enough stock. Goals: A 95%, B 30%, C 5% in regular branches or 10% in hubs, S 100%.',
            ),
            SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: DataTable(
                columns: [
                  for (final h in ['Online branch', 'Type', 'A', 'B', 'C', 'S'])
                    DataColumn(label: Text(h)),
                ],
                rows: [
                  for (final b in _state!['availability'])
                    DataRow(
                      cells: [
                        DataCell(Text('${b['name']}')),
                        DataCell(Text('${b['type'] ?? 'Not assigned'}')),
                        for (final k in ['A', 'B', 'C', 'S'])
                          DataCell(Text(_pct(b['values'][k]))),
                      ],
                    ),
                ],
              ),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Close', style: TextStyle(color: Colors.black)),
        ),
      ],
    ),
  );

  @override
  Widget build(BuildContext context) {
    final state = _state;
    final table = _tables[_sheet];
    final counts = state?['counts'] as Map?;
    final roster = state?['availability'] as List? ?? const [];
    final content = [
      _header(state),
      const SizedBox(height: 14),
      if (state != null) ...[
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            for (final rank in _ranks)
              FilterChip(
                showCheckmark: false,
                selected: _rank == rank,
                backgroundColor: Colors.white,
                selectedColor: masterRankColor(rank).withValues(alpha: .11),
                side: BorderSide(
                  color: _rank == rank ? masterRankColor(rank) : masterBorder,
                ),
                label: Text(
                  '${rank == 'REVIEW' ? 'Review' : rank}  ${_integer.format(counts?[rank] ?? 0)}',
                  style: TextStyle(
                    color: masterRankColor(rank),
                    fontWeight: FontWeight.w700,
                  ),
                ),
                onSelected: (active) => setState(() {
                  _rank = active ? rank : '';
                  _applyFilters();
                }),
              ),
          ],
        ),
        const SizedBox(height: 14),
      ],
      _toolbar(roster, table),
    ];
    final grid = _tableArea(table);
    return ColoredBox(
      color: const Color(0xfff2f6fc),
      child: LayoutBuilder(
        builder: (context, constraints) {
          final padding = EdgeInsets.all(constraints.maxWidth < 600 ? 10 : 16);
          if (constraints.maxHeight < 650 ||
              constraints.maxWidth < 690 ||
              MediaQuery.textScalerOf(context).scale(1) > 1.35) {
            return ListView(
              padding: padding,
              children: [
                ...content,
                SizedBox(
                  height: math.max(430, constraints.maxHeight * .64),
                  child: grid,
                ),
              ],
            );
          }
          return Padding(
            padding: padding,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                ...content,
                Expanded(child: grid),
              ],
            ),
          );
        },
      ),
    );
  }

  Widget _header(Map<String, dynamic>? state) => Container(
    padding: const EdgeInsets.symmetric(vertical: 16, horizontal: 19),
    decoration: BoxDecoration(
      gradient: const LinearGradient(
        colors: [Color(0xff1a2c4d), Color(0xff155e69)],
      ),
      borderRadius: BorderRadius.circular(14),
    ),
    child: Wrap(
      runSpacing: 12,
      spacing: 18,
      alignment: WrapAlignment.spaceBetween,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            const Text(
              'Online Master',
              style: TextStyle(
                color: Colors.white,
                fontSize: 26,
                fontWeight: FontWeight.w800,
              ),
            ),
            if (state != null) ...[
              const SizedBox(height: 4),
              Text(
                '${_integer.format(state['products'])} products · ${state['branches']} online branches\nSales through ${state['sales_end']} · Stock as of ${state['stock_day']}',
                style: const TextStyle(
                  color: Color(0xffe1edfa),
                  fontSize: 13,
                  height: 1.4,
                ),
              ),
            ],
          ],
        ),
        FilledButton.icon(
          style: FilledButton.styleFrom(
            backgroundColor: Colors.white,
            foregroundColor: Colors.black,
            disabledBackgroundColor: const Color(0xffd8e6ec),
            disabledForegroundColor: Colors.black,
          ),
          onPressed: state == null || _exporting ? null : _export,
          icon: const Icon(Icons.file_download_outlined),
          label: Text(_exporting ? 'Preparing Excel…' : 'Export Excel'),
        ),
      ],
    ),
  );

  Widget _toolbar(List<dynamic> roster, OnlineMasterTable? table) => Container(
    padding: const EdgeInsets.all(12),
    decoration: BoxDecoration(
      color: Colors.white,
      borderRadius: const BorderRadius.vertical(top: Radius.circular(14)),
      border: Border.all(color: masterBorder),
    ),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SegmentedButton<OnlineMasterSheet>(
          style: SegmentedButton.styleFrom(
            foregroundColor: Colors.black,
            selectedForegroundColor: Colors.black,
            selectedBackgroundColor: const Color(0xffe4f2f5),
          ),
          segments: [
            for (final sheet in OnlineMasterSheet.values)
              ButtonSegment(value: sheet, label: Text(sheet.title)),
          ],
          selected: {_sheet},
          onSelectionChanged: (items) => _pickSheet(items.single),
        ),
        const SizedBox(height: 12),
        Wrap(
          spacing: 10,
          runSpacing: 8,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            SizedBox(
              width: 246,
              child: TextField(
                controller: _search,
                decoration: InputDecoration(
                  isDense: true,
                  border: const OutlineInputBorder(),
                  prefixIcon: const Icon(Icons.search),
                  hintText: 'Search product or code',
                  suffixIcon: _search.text.isEmpty
                      ? null
                      : IconButton(
                          tooltip: 'Clear search',
                          onPressed: () {
                            _searchTimer?.cancel();
                            _search.clear();
                            setState(_applyFilters);
                          },
                          icon: const Icon(Icons.close),
                        ),
                ),
                onChanged: (_) {
                  _searchTimer?.cancel();
                  _searchTimer = Timer(
                    const Duration(milliseconds: 180),
                    () => setState(_applyFilters),
                  );
                },
              ),
            ),
            if (_sheet == OnlineMasterSheet.branches && roster.isNotEmpty)
              SizedBox(
                width: 225,
                child: DropdownButtonFormField<String>(
                  initialValue:
                      roster.any((branch) => branch['name'] == _branch)
                      ? _branch
                      : '',
                  isExpanded: true,
                  decoration: const InputDecoration(
                    isDense: true,
                    labelText: 'Branch',
                    border: OutlineInputBorder(),
                  ),
                  items: [
                    const DropdownMenuItem(
                      value: '',
                      child: Text('All online branches'),
                    ),
                    for (final branch in roster)
                      DropdownMenuItem(
                        value: branch['name'] as String,
                        child: Text(
                          '${branch['name']}',
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                  ],
                  onChanged: (branch) => setState(() {
                    _branch = branch ?? '';
                    _applyFilters();
                  }),
                ),
              ),
            OutlinedButton.icon(
              style: OutlinedButton.styleFrom(foregroundColor: Colors.black),
              onPressed: table == null ? null : () => _chooseColumns(table),
              icon: const Icon(Icons.view_column_outlined),
              label: const Text('Columns'),
            ),
            OutlinedButton.icon(
              style: OutlinedButton.styleFrom(foregroundColor: Colors.black),
              onPressed: roster.isEmpty ? null : _availability,
              icon: const Icon(Icons.bar_chart_rounded),
              label: const Text('Branch availability'),
            ),
            IconButton(
              tooltip: 'Reload report',
              color: _navy,
              onPressed: _busy || _exporting
                  ? null
                  : () => _load(refresh: true),
              icon: const Icon(Icons.refresh),
            ),
          ],
        ),
      ],
    ),
  );

  Widget _tableArea(OnlineMasterTable? table) => DecoratedBox(
    decoration: const BoxDecoration(
      color: Colors.white,
      border: Border(
        left: BorderSide(color: masterBorder),
        right: BorderSide(color: masterBorder),
        bottom: BorderSide(color: masterBorder),
      ),
    ),
    child: _busy
        ? Center(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                CircularProgressIndicator(
                  value: _progress == null ? null : _progress! / 100,
                ),
                const SizedBox(height: 14),
                Text(
                  _progress == null
                      ? 'Loading ${_sheet.title}…'
                      : 'Loading report · $_progress%',
                ),
              ],
            ),
          )
        : _error || table == null
        ? Center(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Text('Could not load the report.'),
                TextButton(
                  style: TextButton.styleFrom(foregroundColor: Colors.black),
                  onPressed: () => _load(refresh: true),
                  child: const Text('Reload'),
                ),
              ],
            ),
          )
        : Column(
            children: [
              Expanded(
                child: OnlineMasterTrialGrid(
                  key: ValueKey(_sheet),
                  sheet: _sheet,
                  headers: table.headers,
                  columns: _columns[_sheet]!,
                  rows: _pageRows,
                  sortColumn: _sort,
                  ascending: _ascending,
                  onSort: _sortBy,
                  onOpen: (row) => _openDetails(table, row),
                ),
              ),
              const Divider(height: 1, color: masterBorder),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 10),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        _filtered.isEmpty
                            ? '0 rows'
                            : '${_integer.format(_page * _pageSize + 1)}–${_integer.format(_page * _pageSize + _pageRows.length)} of ${_integer.format(_filtered.length)}',
                        style: const TextStyle(
                          color: _navy,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                    IconButton(
                      tooltip: 'Previous page',
                      onPressed: _page > 0
                          ? () => setState(() => _showPage(_page - 1))
                          : null,
                      icon: const Icon(Icons.chevron_left),
                    ),
                    IconButton(
                      tooltip: 'Next page',
                      onPressed: (_page + 1) * _pageSize < _filtered.length
                          ? () => setState(() => _showPage(_page + 1))
                          : null,
                      icon: const Icon(Icons.chevron_right),
                    ),
                  ],
                ),
              ),
            ],
          ),
  );
}
