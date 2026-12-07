import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:syncfusion_flutter_core/theme.dart';
import 'package:syncfusion_flutter_datagrid/datagrid.dart';

import '../../../core/utils/upp_index_export.dart';
import '../../../data/datasources/remote/upp_index_remote_ds.dart';
import '../../../domain/entities/upp_index.dart';
import '../widgets/upp_index_add_dialog.dart';
import '../widgets/upp_index_grid.dart';

const _ink = Color(0xFF16354A);
const _teal = Color(0xFF147D79);
const _muted = Color(0xFF6A7E8C);
const _border = Color(0xFFE2EAF0);

enum _LinkFilter { all, multiple, single }

class UppIndexPage extends StatefulWidget {
  final UppIndexRepository? repository;
  final Future<void> Function(List<UppIndexEntry>)? onExport;

  const UppIndexPage({super.key, this.repository, this.onExport});

  @override
  State<UppIndexPage> createState() => _UppIndexPageState();
}

class _UppIndexPageState extends State<UppIndexPage> {
  late final UppIndexRepository _repository;
  late final UppIndexGridSource _source;
  final _search = TextEditingController();
  final _number = NumberFormat.decimalPattern('en');
  final _widths = <String, double>{};
  UppIndexRegister? _register;
  _LinkFilter _filter = _LinkFilter.all;
  bool _loading = true, _exporting = false;
  String? _error;
  int _request = 0;
  int _visibleCount = 0;
  bool _publishScheduled = false;
  int? _hoveredMetric;

  @override
  void initState() {
    super.initState();
    _repository =
        widget.repository ?? UppIndexRemoteDs(Supabase.instance.client);
    _source = UppIndexGridSource(onAdd: (entry) => _add(entry.itemCode));
    _load();
  }

  @override
  void dispose() {
    _source.dispose();
    _search.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    final request = ++_request;
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final register = await _repository.fetchAll();
      if (!mounted || request != _request) return;
      setState(() => _register = register);
      _applySearch();
    } catch (error) {
      if (!mounted || request != _request) return;
      setState(
        () => _error = error is PostgrestException
            ? error.message
            : error is StateError
            ? error.message.toString()
            : 'Could not load the index. Please try again.',
      );
    } finally {
      if (mounted && request == _request) setState(() => _loading = false);
    }
  }

  void _applySearch() {
    final query = _search.text.trim();
    final entries = (_register?.rows ?? const <UppIndexEntry>[])
        .where(
          (entry) =>
              entry.matches(query) &&
              switch (_filter) {
                _LinkFilter.all => true,
                _LinkFilter.multiple => entry.linkedCodes > 1,
                _LinkFilter.single => entry.linkedCodes == 1,
              },
        )
        .toList(growable: false);
    _source.update(entries);
    _publishView();
  }

  void _publishView() {
    if (_publishScheduled) return;
    _publishScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _publishScheduled = false;
      if (mounted) setState(() => _visibleCount = _source.effectiveRows.length);
    });
  }

  void _clearFilters() {
    _search.clear();
    setState(() => _filter = _LinkFilter.all);
    _source.clearFilters();
    _applySearch();
  }

  ThemeData _theme(BuildContext context) => Theme.of(context).copyWith(
    colorScheme: ColorScheme.fromSeed(seedColor: _teal),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        backgroundColor: _teal,
        foregroundColor: Colors.white,
        padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 18),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(11)),
      ),
    ),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: Colors.white,
      contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 16),
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(11),
        borderSide: const BorderSide(color: _border),
      ),
      enabledBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(11),
        borderSide: const BorderSide(color: _border),
      ),
      focusedBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(11),
        borderSide: const BorderSide(color: _teal, width: 1.5),
      ),
    ),
  );

  Future<void> _add([String itemCode = '']) async {
    final created = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (context) => Theme(
        data: _theme(context),
        child: UppIndexAddDialog(
          repository: _repository,
          initialItemCode: itemCode,
        ),
      ),
    );
    if (!mounted || created == null) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          created
              ? 'Drug Code linked successfully.'
              : 'This link already exists.',
        ),
        backgroundColor: created ? _teal : _ink,
      ),
    );
    await _load();
  }

  Future<void> _export() async {
    final rows = _source.visibleEntries;
    if (_exporting || rows.isEmpty) return;
    setState(() => _exporting = true);
    try {
      await (widget.onExport ?? UppIndexExport.download)(rows);
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Could not export the index. Please try again.'),
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _exporting = false);
    }
  }

  @override
  Widget build(BuildContext context) => Theme(
    data: _theme(context),
    child: LayoutBuilder(
      builder: (context, constraints) {
        final compact = constraints.maxWidth < 700;
        return ColoredBox(
          color: const Color(0xFFF3F7F9),
          child: Padding(
            padding: EdgeInsets.all(compact ? 14 : 28),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                _introHeader(compact),
                const SizedBox(height: 22),
                _metrics(compact),
                const SizedBox(height: 22),
                Expanded(
                  child: Container(
                    clipBehavior: Clip.antiAlias,
                    decoration: BoxDecoration(
                      color: Colors.white,
                      borderRadius: BorderRadius.circular(17),
                      border: Border.all(color: _border),
                      boxShadow: [
                        BoxShadow(
                          color: _ink.withValues(alpha: .035),
                          blurRadius: 24,
                          offset: const Offset(0, 8),
                        ),
                      ],
                    ),
                    child: Column(
                      children: [
                        _toolbar(),
                        if (_loading)
                          const LinearProgressIndicator(minHeight: 2),
                        if (_error != null) _errorBanner(),
                        const Divider(height: 1, color: _border),
                        Expanded(child: _grid()),
                        const Divider(height: 1, color: _border),
                        Padding(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 18,
                            vertical: 13,
                          ),
                          child: Row(
                            children: [
                              Expanded(
                                child: Text(
                                  '${_number.format(_visibleCount)} of ${_number.format(_register?.rows.length ?? 0)} links',
                                  key: const ValueKey('upp-visible-count'),
                                  style: const TextStyle(
                                    color: _muted,
                                    fontSize: 12,
                                  ),
                                ),
                              ),
                              const Tooltip(
                                message:
                                    'Search, sort, resize columns and use column filters. Export uses the current results.',
                                child: Icon(
                                  Icons.info_outline_rounded,
                                  size: 17,
                                  color: _muted,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ),
        );
      },
    ),
  );

  Widget _introHeader(bool compact) => TweenAnimationBuilder<double>(
    tween: Tween(begin: 0, end: 1),
    duration: MediaQuery.disableAnimationsOf(context)
        ? Duration.zero
        : const Duration(milliseconds: 550),
    curve: Curves.easeOutCubic,
    builder: (_, value, child) => Opacity(
      opacity: value,
      child: Transform.translate(
        offset: Offset(0, 12 * (1 - value)),
        child: child,
      ),
    ),
    child: Container(
      padding: EdgeInsets.all(compact ? 20 : 26),
      decoration: BoxDecoration(
        gradient: const LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [Color(0xFF142F46), Color(0xFF146B76)],
        ),
        borderRadius: BorderRadius.circular(19),
        boxShadow: [
          BoxShadow(
            color: _teal.withValues(alpha: .14),
            blurRadius: 24,
            offset: const Offset(0, 8),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                padding: const EdgeInsets.all(7),
                decoration: BoxDecoration(
                  color: Colors.white.withValues(alpha: .12),
                  borderRadius: BorderRadius.circular(8),
                ),
                child: const Icon(
                  Icons.hub_outlined,
                  color: Color(0xFF99E4DA),
                  size: 17,
                ),
              ),
              const SizedBox(width: 10),
              const Text(
                'UPP Analysis',
                style: TextStyle(
                  color: Color(0xFFC0E9E4),
                  fontWeight: FontWeight.w700,
                  fontSize: 12,
                ),
              ),
            ],
          ),
          const SizedBox(height: 14),
          _header(compact),
        ],
      ),
    ),
  );

  Widget _header(bool compact) {
    const heading = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          'Product index',
          style: TextStyle(
            color: Colors.white,
            fontSize: 30,
            fontWeight: FontWeight.w800,
            letterSpacing: -.7,
          ),
        ),
        SizedBox(height: 5),
        Text(
          'Connect APG items to their Drug Codes.',
          style: TextStyle(color: Color(0xFFCBDFE6), fontSize: 13),
        ),
      ],
    );
    final actions = Wrap(
      spacing: 10,
      runSpacing: 10,
      children: [
        OutlinedButton.icon(
          key: const ValueKey('upp-export'),
          onPressed: _loading || _exporting || _visibleCount == 0
              ? null
              : _export,
          style: OutlinedButton.styleFrom(
            foregroundColor: Colors.white,
            backgroundColor: Colors.white.withValues(alpha: .08),
            disabledForegroundColor: const Color(0xFFACCCD2),
            side: BorderSide(color: Colors.white.withValues(alpha: .30)),
            padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 18),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(11),
            ),
          ),
          icon: _exporting
              ? const SizedBox.square(
                  dimension: 17,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : const Icon(Icons.file_download_outlined, size: 19),
          label: Text(_exporting ? 'Exporting…' : 'Export'),
        ),
        FilledButton.icon(
          key: const ValueKey('upp-add-index'),
          onPressed: _loading ? null : () => _add(),
          style: FilledButton.styleFrom(
            backgroundColor: const Color(0xFFB8F3DF),
            foregroundColor: const Color(0xFF134C45),
          ),
          icon: const Icon(Icons.add_rounded, size: 19),
          label: const Text('Add Index'),
        ),
      ],
    );
    return compact
        ? Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [heading, const SizedBox(height: 18), actions],
          )
        : Row(
            children: [
              const Expanded(child: heading),
              const SizedBox(width: 16),
              actions,
            ],
          );
  }

  Widget _metrics(bool compact) {
    final cards = [
      (
        'Index links',
        _register?.rows.length,
        Icons.link_rounded,
        _teal,
        const Color(0xFFE5F3F0),
      ),
      (
        'APG products',
        _register?.products,
        Icons.inventory_2_outlined,
        const Color(0xFF406C9A),
        const Color(0xFFEAF1FA),
      ),
      (
        'Multiple codes',
        _register?.multipleProducts,
        Icons.account_tree_outlined,
        const Color(0xFF84611B),
        const Color(0xFFFBF3DF),
      ),
    ];
    return Row(
      children: [
        for (var i = 0; i < cards.length; i++) ...[
          if (i > 0) SizedBox(width: compact ? 8 : 14),
          Expanded(
            child: MouseRegion(
              onEnter: (_) => setState(() => _hoveredMetric = i),
              onExit: (_) => setState(() => _hoveredMetric = null),
              child: AnimatedContainer(
                duration: MediaQuery.disableAnimationsOf(context)
                    ? Duration.zero
                    : const Duration(milliseconds: 180),
                curve: Curves.easeOut,
                transform: Matrix4.translationValues(
                  0,
                  _hoveredMetric == i ? -3 : 0,
                  0,
                ),
                padding: EdgeInsets.all(compact ? 12 : 18),
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topLeft,
                    end: Alignment.bottomRight,
                    colors: [Colors.white, cards[i].$5],
                  ),
                  borderRadius: BorderRadius.circular(13),
                  border: Border.all(
                    color: cards[i].$4.withValues(
                      alpha: _hoveredMetric == i ? .45 : .18,
                    ),
                  ),
                  boxShadow: [
                    BoxShadow(
                      color: cards[i].$4.withValues(
                        alpha: _hoveredMetric == i ? .12 : .03,
                      ),
                      blurRadius: _hoveredMetric == i ? 18 : 8,
                      offset: const Offset(0, 5),
                    ),
                  ],
                ),
                child: Row(
                  children: [
                    if (!compact) ...[
                      Container(
                        padding: const EdgeInsets.all(11),
                        decoration: BoxDecoration(
                          color: cards[i].$5,
                          borderRadius: BorderRadius.circular(10),
                        ),
                        child: Icon(cards[i].$3, color: cards[i].$4, size: 21),
                      ),
                      const SizedBox(width: 14),
                    ],
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            cards[i].$1,
                            style: TextStyle(
                              color: _muted,
                              fontSize: compact ? 10 : 12,
                            ),
                          ),
                          const SizedBox(height: 5),
                          AnimatedSwitcher(
                            duration: MediaQuery.disableAnimationsOf(context)
                                ? Duration.zero
                                : const Duration(milliseconds: 250),
                            child: Text(
                              cards[i].$2 == null
                                  ? '—'
                                  : _number.format(cards[i].$2),
                              key: ValueKey(cards[i].$2),
                              style: TextStyle(
                                color: _ink,
                                fontSize: compact ? 21 : 26,
                                fontWeight: FontWeight.w800,
                                height: 1.1,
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
          ),
        ],
      ],
    );
  }

  Widget _toolbar() => LayoutBuilder(
    builder: (context, constraints) {
      final search = TextField(
        key: const ValueKey('upp-search'),
        controller: _search,
        onChanged: (_) => _applySearch(),
        decoration: InputDecoration(
          hintText: 'Search Item Code, item name or Drug Code',
          prefixIcon: const Icon(Icons.search_rounded, size: 21, color: _muted),
          suffixIcon: _search.text.isEmpty
              ? null
              : IconButton(
                  tooltip: 'Clear search',
                  icon: const Icon(Icons.close_rounded, size: 18),
                  onPressed: () {
                    _search.clear();
                    _applySearch();
                  },
                ),
        ),
      );
      final filter = DropdownButtonFormField<_LinkFilter>(
        key: ValueKey('upp-link-filter-${_filter.name}'),
        initialValue: _filter,
        isExpanded: true,
        decoration: const InputDecoration(
          prefixIcon: Icon(Icons.filter_list_rounded, size: 19),
        ),
        items: const [
          DropdownMenuItem(value: _LinkFilter.all, child: Text('All products')),
          DropdownMenuItem(
            value: _LinkFilter.multiple,
            child: Text('Multiple Drug Codes'),
          ),
          DropdownMenuItem(
            value: _LinkFilter.single,
            child: Text('Single Drug Code'),
          ),
        ],
        onChanged: (value) {
          if (value == null) return;
          setState(() => _filter = value);
          _applySearch();
        },
      );
      final tools = Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          IconButton(
            tooltip: 'Clear all filters',
            onPressed: _clearFilters,
            icon: const Icon(
              Icons.filter_alt_off_outlined,
              size: 21,
              color: _muted,
            ),
          ),
          IconButton(
            tooltip: 'Refresh index',
            onPressed: _loading ? null : _load,
            icon: const Icon(Icons.refresh_rounded, size: 21, color: _muted),
          ),
        ],
      );
      return Padding(
        padding: const EdgeInsets.all(16),
        child: constraints.maxWidth >= 850
            ? Row(
                children: [
                  Expanded(child: search),
                  const SizedBox(width: 12),
                  SizedBox(width: 235, child: filter),
                  const SizedBox(width: 8),
                  tools,
                ],
              )
            : Column(
                children: [
                  search,
                  const SizedBox(height: 10),
                  Row(
                    children: [
                      Expanded(child: filter),
                      const SizedBox(width: 8),
                      tools,
                    ],
                  ),
                ],
              ),
      );
    },
  );

  Widget _errorBanner() => Padding(
    padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 8),
    child: Row(
      children: [
        const Icon(
          Icons.error_outline_rounded,
          size: 19,
          color: Color(0xFFB42318),
        ),
        const SizedBox(width: 10),
        Expanded(
          child: Text(
            _error!,
            style: const TextStyle(color: Color(0xFFB42318), fontSize: 12),
          ),
        ),
        TextButton(
          onPressed: _loading ? null : _load,
          child: const Text('Retry'),
        ),
      ],
    ),
  );

  Widget _grid() => LayoutBuilder(
    builder: (context, constraints) {
      final nameWidth = (constraints.maxWidth - 575).clamp(300.0, 900.0);
      final columns = [
        ('item_code', 'Item Code', 155.0),
        ('item_name', 'Item Name', nameWidth),
        ('drug_code', 'Drug Code', 170.0),
        ('linked_codes', 'Linked Codes', 145.0),
        ('action', '', 85.0),
      ];
      return SfDataGridTheme(
        data: SfDataGridThemeData(
          headerColor: const Color(0xFFF3F7FA),
          gridLineColor: const Color(0xFFE9EFF3),
          filterIconColor: _muted,
          sortIconColor: _teal,
          selectionColor: const Color(0xFFE9F5F4),
          rowHoverColor: const Color(0xFFEBF7F4),
          filterPopupBackgroundColor: Colors.white,
        ),
        child: SfDataGrid(
          key: const ValueKey('upp-index-grid'),
          source: _source,
          allowFiltering: true,
          allowSorting: true,
          allowMultiColumnSorting: true,
          allowTriStateSorting: true,
          allowColumnsResizing: true,
          showSortNumbers: true,
          selectionMode: SelectionMode.single,
          navigationMode: GridNavigationMode.cell,
          isScrollbarAlwaysShown: true,
          frozenColumnsCount: constraints.maxWidth >= 800 ? 1 : 0,
          headerRowHeight: 52,
          rowHeight: 57,
          gridLinesVisibility: GridLinesVisibility.both,
          headerGridLinesVisibility: GridLinesVisibility.both,
          onFilterChanged: (_) => _publishView(),
          onColumnSortChanged: (_, _) => _publishView(),
          onColumnResizeUpdate: (details) {
            setState(() => _widths[details.column.columnName] = details.width);
            return true;
          },
          placeholder: Center(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(
                  _loading
                      ? Icons.hourglass_empty_rounded
                      : Icons.search_off_rounded,
                  color: _muted,
                  size: 30,
                ),
                const SizedBox(height: 12),
                Text(
                  _loading
                      ? 'Loading product links…'
                      : 'No links match these filters.',
                  style: const TextStyle(color: _muted),
                ),
              ],
            ),
          ),
          columns: [
            for (final column in columns)
              GridColumn(
                columnName: column.$1,
                width: _widths[column.$1] ?? column.$3,
                minimumWidth: column.$1 == 'action' ? 65 : 110,
                allowFiltering: column.$1 != 'action',
                allowSorting: column.$1 != 'action',
                label: Container(
                  alignment: column.$1 == 'linked_codes'
                      ? Alignment.center
                      : Alignment.centerLeft,
                  padding: const EdgeInsets.symmetric(horizontal: 18),
                  child: Text(
                    column.$2,
                    style: const TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w700,
                      color: _ink,
                    ),
                  ),
                ),
              ),
          ],
        ),
      );
    },
  );
}
