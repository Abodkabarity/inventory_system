import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:syncfusion_flutter_core/theme.dart';
import 'package:syncfusion_flutter_datagrid/datagrid.dart';
import '../../../core/theme/app_button_colors.dart';
import '../../../core/utils/upp_tibah_refill_export.dart';
import '../../../data/datasources/remote/upp_tibah_refill_remote_ds.dart';
import '../../../domain/entities/upp_tibah_refill.dart';
import '../../widgets/dashboard_theme.dart';
import '../widgets/upp_tibah_refill_details.dart';
import '../widgets/upp_tibah_refill_grid.dart';

class UppTibahRefillPage extends StatefulWidget {
  final TibahRefillRepository? repository;
  final Future<void> Function(List<TibahRefillRow>)? onExport;
  const UppTibahRefillPage({super.key, this.repository, this.onExport});
  @override
  State<UppTibahRefillPage> createState() => _UppTibahRefillPageState();
}

class _UppTibahRefillPageState extends State<UppTibahRefillPage> {
  late final TibahRefillRepository _repository;
  late final TibahRefillGridSource _source;
  final _search = TextEditingController();
  final _horizontalScroll = ScrollController();
  final _widths = <String, double>{};
  TibahRefillRegister? _register;
  List<TibahRefillRow> _visible = [];
  String _activity = '',
      _scope = '',
      _supplier = '',
      _category = '',
      _error = '';
  bool _loading = true, _exporting = false, _scheduled = false;
  int _loaded = 0, _total = 0;
  String _pending = '0';
  final _number = NumberFormat.decimalPattern('en');
  @override
  void initState() {
    super.initState();
    _repository =
        widget.repository ?? TibahRefillRemoteDs(Supabase.instance.client);
    _source = TibahRefillGridSource(
      onDetails: (row) => showTibahRefillDetails(context, row, _register!.asOf),
    );
    _source.addListener(_publishView);
    _load();
  }

  @override
  void dispose() {
    _source.removeListener(_publishView);
    _source.dispose();
    _search.dispose();
    _horizontalScroll.dispose();
    super.dispose();
  }

  Future<void> _load({bool force = false}) async {
    setState(() {
      _loading = true;
      _error = '';
      _loaded = 0;
      _total = 0;
    });
    try {
      final result = await _repository.fetchAll(
        force: force,
        onProgress: (loaded, total) {
          if (mounted) {
            setState(() {
              _loaded = loaded;
              _total = total;
            });
          }
        },
      );
      if (!mounted) return;
      setState(() => _register = result);
      _filter();
    } catch (error) {
      if (mounted) setState(() => _error = _message(error));
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  void _filter() {
    final query = _search.text.trim().toLowerCase();
    final rows = (_register?.rows ?? [])
        .where(
          (r) =>
              (_scope.isEmpty || r.text('upp_scope').toLowerCase() == _scope) &&
              (_supplier.isEmpty || r.text('supplier') == _supplier) &&
              (_category.isEmpty || r.text('category') == _category) &&
              (_activity.isEmpty ||
                  switch (_activity) {
                    'activity' => r.hasActivity,
                    'pending' => r.positive('actual_pending_qty'),
                    'missing' => !r.hasIndex || r.missingDoh || r.missingCost,
                    _ => true,
                  }) &&
              (query.isEmpty ||
                  [
                    'item_code',
                    'item_name',
                    'supplier',
                    'barcode',
                    'current_drug_code',
                  ].any((k) => r.text(k).toLowerCase().contains(query)) ||
                  (r.values['index_drug_codes'] as List? ?? []).any(
                    (code) => '$code'.toLowerCase().contains(query),
                  )),
        )
        .toList();
    _source.update(rows);
    _publishView();
  }

  void _publishView() {
    if (_scheduled) return;
    _scheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _scheduled = false;
      if (!mounted) return;
      final rows = _source.visibleRows;
      setState(() {
        _visible = rows;
        _pending = sumTibahRefill(rows, 'actual_pending_qty');
      });
    });
  }

  void _clear() {
    _search.clear();
    setState(() {
      _activity = '';
      _scope = '';
      _supplier = '';
      _category = '';
    });
    _source.clearFilters();
    _filter();
  }

  Future<void> _export() async {
    setState(() => _exporting = true);
    try {
      await (widget.onExport ?? TibahRefillExport.download)(
        _source.visibleRows,
      );
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text(_message(error))));
      }
    } finally {
      if (mounted) setState(() => _exporting = false);
    }
  }

  @override
  Widget build(BuildContext context) => Theme(
    data: Theme.of(context).copyWith(
      colorScheme: Theme.of(context).colorScheme.copyWith(
        primary: tibahRefillPalette.accent,
        onPrimary: Colors.white,
      ),
      textButtonTheme: const TextButtonThemeData(style: AppButtonColors.plain),
      outlinedButtonTheme: const OutlinedButtonThemeData(
        style: AppButtonColors.plain,
      ),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: Colors.white,
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(10),
          borderSide: BorderSide(color: tibahRefillPalette.border),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(10),
          borderSide: BorderSide(color: tibahRefillPalette.border),
        ),
        contentPadding: const EdgeInsets.symmetric(
          horizontal: 12,
          vertical: 13,
        ),
      ),
    ),
    child: LayoutBuilder(
      builder: (context, box) {
        final narrow = box.maxWidth < 700;
        return ColoredBox(
          color: tibahRefillPalette.header.last,
          child: Column(
            children: [
              DashboardWaveHeader(
                palette: tibahRefillPalette,
                child: Padding(
                  padding: EdgeInsets.symmetric(
                    horizontal: narrow ? 20 : 32,
                    vertical: 21,
                  ),
                  child: Row(
                    children: [
                      Container(
                        width: narrow ? 48 : 62,
                        height: narrow ? 48 : 62,
                        decoration: BoxDecoration(
                          color: Colors.white.withValues(alpha: .10),
                          borderRadius: BorderRadius.circular(17),
                          border: Border.all(
                            color: tibahRefillPalette.edge.withValues(
                              alpha: .35,
                            ),
                          ),
                        ),
                        child: const Icon(
                          Icons.medication_liquid_outlined,
                          color: Colors.white,
                          size: 30,
                        ),
                      ),
                      const SizedBox(width: 17),
                      const Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              'UPP ANALYSIS',
                              style: TextStyle(
                                color: Color(0xFFD8EBC5),
                                fontSize: 10,
                                letterSpacing: 1.5,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                            SizedBox(height: 4),
                            Text(
                              'UPP Tibah Refill',
                              style: TextStyle(
                                color: Colors.white,
                                fontSize: 29,
                                fontWeight: FontWeight.w800,
                                height: 1.2,
                              ),
                            ),
                            SizedBox(height: 5),
                            Text(
                              'Supply, fulfillment and pending refill Qty.',
                              style: TextStyle(
                                color: Color(0xFFEDF4E3),
                                fontSize: 12,
                              ),
                            ),
                          ],
                        ),
                      ),
                      if (box.maxWidth >= 1080 && _register != null)
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 14,
                            vertical: 12,
                          ),
                          decoration: BoxDecoration(
                            border: Border.all(
                              color: Colors.white.withValues(alpha: .25),
                            ),
                            borderRadius: BorderRadius.circular(12),
                          ),
                          child: Text(
                            'As of ${_register!.asOf}',
                            style: const TextStyle(
                              color: Colors.white,
                              fontSize: 12,
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
              ),
              Expanded(
                child: Container(
                  padding: EdgeInsets.fromLTRB(
                    narrow ? 14 : 24,
                    18,
                    narrow ? 14 : 24,
                    12,
                  ),
                  decoration: BoxDecoration(
                    color: tibahRefillPalette.surface,
                    borderRadius: const BorderRadius.vertical(
                      top: Radius.circular(27),
                    ),
                  ),
                  child: Column(
                    children: [
                      _metrics(),
                      const SizedBox(height: 14),
                      _actions(),
                      const SizedBox(height: 12),
                      _filters(),
                      if (_loading)
                        Padding(
                          padding: const EdgeInsets.only(top: 10),
                          child: Column(
                            children: [
                              LinearProgressIndicator(
                                value: _total > 0 ? _loaded / _total : null,
                                minHeight: 2,
                              ),
                              const SizedBox(height: 5),
                              Text(
                                _total > 0
                                    ? 'Loading ${_number.format(_loaded)} / ${_number.format(_total)} products'
                                    : 'Preparing calculations from source reports…',
                                style: const TextStyle(
                                  fontSize: 11,
                                  color: Color(0xFF7F8D70),
                                ),
                              ),
                            ],
                          ),
                        ),
                      if (_error.isNotEmpty)
                        Padding(
                          padding: const EdgeInsets.only(top: 8),
                          child: Row(
                            children: [
                              Expanded(
                                child: Text(
                                  _error,
                                  style: const TextStyle(
                                    fontSize: 12,
                                    color: Color(0xFFB42318),
                                  ),
                                ),
                              ),
                              TextButton(
                                onPressed: _loading
                                    ? null
                                    : () => _load(force: true),
                                child: const Text('Retry'),
                              ),
                            ],
                          ),
                        ),
                      if (_unmapped > 0)
                        Padding(
                          padding: const EdgeInsets.only(top: 9),
                          child: Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 12,
                              vertical: 8,
                            ),
                            decoration: BoxDecoration(
                              color: const Color(0xFFFFF6E7),
                              border: Border.all(
                                color: const Color(0xFFF0DFBB),
                              ),
                              borderRadius: BorderRadius.circular(9),
                            ),
                            child: Row(
                              children: [
                                const Icon(
                                  Icons.info_outline,
                                  size: 17,
                                  color: Color(0xFF9C702B),
                                ),
                                const SizedBox(width: 8),
                                Expanded(
                                  child: Text(
                                    '${_number.format(_unmapped)} source lines have no UPP Index match and are excluded from mapped totals.',
                                    style: const TextStyle(
                                      fontSize: 11,
                                      color: Color(0xFF89672E),
                                    ),
                                  ),
                                ),
                                TextButton(
                                  style: AppButtonColors.plain,
                                  onPressed: () => showTibahRefillSources(
                                    context,
                                    _register!,
                                  ),
                                  child: const Text('Sources'),
                                ),
                              ],
                            ),
                          ),
                        ),
                      const SizedBox(height: 12),
                      Expanded(
                        child: ClipRRect(
                          borderRadius: BorderRadius.circular(13),
                          child: _grid(box.maxWidth),
                        ),
                      ),
                      Padding(
                        padding: const EdgeInsets.only(top: 10),
                        child: Row(
                          children: [
                            Expanded(
                              child: Text(
                                '${_number.format(_visible.length)} matching unblocked products',
                                style: const TextStyle(
                                  fontSize: 11,
                                  color: Color(0xFF7F8D70),
                                ),
                              ),
                            ),
                            if (!narrow && _register != null)
                              Text(
                                'Built $_builtTime',
                                style: const TextStyle(
                                  fontSize: 11,
                                  color: Color(0xFF7F8D70),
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
        );
      },
    ),
  );
  int get _unmapped => _register == null
      ? 0
      : [
          'unmapped_sales_rows',
          'unmapped_mrn_rows',
          'unmapped_disbursement_rows',
        ].fold(
          0,
          (n, key) => n + ((_register!.sources[key] as num?)?.toInt() ?? 0),
        );
  String get _builtTime {
    final date = DateTime.tryParse(
      _register?.generation['built_at']?.toString() ?? '',
    );
    return date == null
        ? '—'
        : DateFormat(
            'dd MMM yyyy, HH:mm',
          ).format(date.toUtc().add(const Duration(hours: 4)));
  }

  Widget _metrics() => LayoutBuilder(
    builder: (context, box) {
      final columns = box.maxWidth >= 850 ? 4 : 2,
          width = (box.maxWidth - (columns - 1) * 12) / columns;
      return Wrap(
        spacing: 12,
        runSpacing: 12,
        children: [
          for (final m in [
            (
              'products',
              'Unblocked products',
              _visible.length,
              Icons.medication_outlined,
              tibahRefillPalette.accent,
              null,
            ),
            (
              'pending',
              'Actual Pending Qty',
              0,
              Icons.inventory_2_outlined,
              const Color(0xFF3C7A60),
              _pending,
            ),
            (
              'positive_pending',
              'Products with pending Qty',
              _visible.where((r) => r.positive('actual_pending_qty')).length,
              Icons.playlist_add_check_rounded,
              const Color(0xFF4C7894),
              null,
            ),
            (
              'activity',
              'With UPP activity',
              _visible.where((r) => r.hasActivity).length,
              Icons.analytics_outlined,
              const Color(0xFF987238),
              null,
            ),
          ])
            SizedBox(
              width: width,
              height: width < 250 ? 82 : 86,
              child: DashboardMetricCard(
                id: m.$1,
                keyPrefix: 'tibah-refill-metric',
                title: m.$2,
                count: m.$3,
                displayValue: m.$6,
                icon: m.$4,
                color: m.$5,
                background: [
                  Color.lerp(Colors.white, m.$5, .04)!,
                  Color.lerp(Colors.white, m.$5, .13)!,
                ],
                small: width < 250,
                selected:
                    _activity ==
                    (m.$1 == 'positive_pending' ? 'pending' : m.$1),
                onTap: _register == null
                    ? null
                    : () {
                        setState(
                          () => _activity = m.$1 == 'activity'
                              ? 'activity'
                              : m.$1 == 'pending' || m.$1 == 'positive_pending'
                              ? 'pending'
                              : '',
                        );
                        _filter();
                      },
              ),
            ),
        ],
      );
    },
  );
  Widget _actions() => LayoutBuilder(
    builder: (context, box) {
      final title = Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text(
            'Tibah refill register',
            style: TextStyle(
              fontSize: 14,
              fontWeight: FontWeight.w700,
              color: Color(0xFF3E542E),
            ),
          ),
          const SizedBox(height: 3),
          Text(
            _register == null
                ? 'Unblocked catalog products only'
                : 'As of ${_register!.asOf} · Approved + Pending MRN',
            style: const TextStyle(fontSize: 11, color: Color(0xFF7F8D70)),
          ),
        ],
      );
      final buttons = Wrap(
        spacing: 8,
        runSpacing: 8,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          IconButton(
            tooltip: 'Sources & calculation rules',
            onPressed: _register == null
                ? null
                : () => showTibahRefillSources(context, _register!),
            icon: const Icon(Icons.help_outline, color: Colors.black, size: 21),
          ),
          OutlinedButton.icon(
            style: AppButtonColors.plain,
            onPressed: _loading ? null : () => _load(force: true),
            icon: const Icon(Icons.refresh, size: 18),
            label: const Text('Reload'),
          ),
          FilledButton.icon(
            key: const ValueKey('tibah-refill-export'),
            style: FilledButton.styleFrom(
              backgroundColor: tibahRefillPalette.header[1],
              foregroundColor: Colors.white,
            ),
            onPressed: _loading || _exporting || _visible.isEmpty
                ? null
                : _export,
            icon: const Icon(Icons.download_outlined, size: 18),
            label: Text(_exporting ? 'Exporting…' : 'Export'),
          ),
        ],
      );
      return box.maxWidth < 600
          ? Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [title, const SizedBox(height: 8), buttons],
            )
          : Row(
              children: [
                Expanded(child: title),
                buttons,
              ],
            );
    },
  );
  Widget _dropdown(
    String label,
    String value,
    List<String> values,
    ValueChanged<String> onChange,
  ) => DropdownButtonFormField<String>(
    key: ValueKey('tibah-refill-$label-$value'),
    initialValue: value,
    isExpanded: true,
    decoration: InputDecoration(labelText: label, isDense: true),
    items: [
      const DropdownMenuItem(value: '', child: Text('All')),
      for (final option in {if (value.isNotEmpty) value, ...values})
        DropdownMenuItem(
          value: option,
          child: Tooltip(
            message: option,
            child: Text(option, maxLines: 1, overflow: TextOverflow.ellipsis),
          ),
        ),
    ],
    onChanged: (v) => onChange(v ?? ''),
  );
  Widget _filters() => LayoutBuilder(
    builder: (context, box) {
      final rows = _register?.rows ?? <TibahRefillRow>[];
      final suppliers =
          rows
              .map((r) => r.text('supplier'))
              .where((s) => s.isNotEmpty)
              .toSet()
              .toList()
            ..sort();
      final categories =
          rows
              .map((r) => r.text('category'))
              .where((s) => s.isNotEmpty)
              .toSet()
              .toList()
            ..sort();
      final search = TextField(
        key: const ValueKey('tibah-refill-search'),
        controller: _search,
        onChanged: (_) => _filter(),
        decoration: const InputDecoration(
          hintText: 'Search item code, name, Drug Code, barcode or supplier',
          prefixIcon: Icon(Icons.search, size: 20),
        ),
      );
      final supplier = _dropdown('Supplier', _supplier, suppliers, (v) {
        setState(() => _supplier = v);
        _filter();
      });
      final category = _dropdown('Category', _category, categories, (v) {
        setState(() => _category = v);
        _filter();
      });
      final activity = DropdownButtonFormField<String>(
        key: ValueKey('tibah-refill-activity-$_activity'),
        initialValue: _activity,
        isExpanded: true,
        decoration: const InputDecoration(labelText: 'View', isDense: true),
        items: const [
          DropdownMenuItem(value: '', child: Text('All unblocked products')),
          DropdownMenuItem(value: 'activity', child: Text('With UPP activity')),
          DropdownMenuItem(
            value: 'pending',
            child: Text('Actual Pending Qty > 0'),
          ),
          DropdownMenuItem(
            value: 'missing',
            child: Text('Missing Index / DOH / Cost'),
          ),
        ],
        onChanged: (v) {
          setState(() => _activity = v ?? '');
          _filter();
        },
      );
      final scope = DropdownButtonFormField<String>(
        key: ValueKey('tibah-refill-scope-$_scope'),
        initialValue: _scope,
        isExpanded: true,
        decoration: const InputDecoration(
          labelText: 'UPP Scope',
          isDense: true,
        ),
        items: const [
          DropdownMenuItem(value: '', child: Text('All')),
          DropdownMenuItem(value: 'yes', child: Text('Yes')),
          DropdownMenuItem(value: 'no', child: Text('No')),
        ],
        onChanged: (v) {
          setState(() => _scope = v ?? '');
          _filter();
        },
      );
      final clear = IconButton(
        tooltip: 'Clear filters',
        onPressed: _clear,
        icon: const Icon(
          Icons.filter_alt_off_outlined,
          color: Colors.black,
          size: 20,
        ),
      );
      return Column(
        children: [
          search,
          const SizedBox(height: 10),
          if (box.maxWidth >= 1050)
            Row(
              children: [
                Expanded(flex: 3, child: activity),
                const SizedBox(width: 10),
                Expanded(flex: 3, child: supplier),
                const SizedBox(width: 10),
                Expanded(flex: 2, child: category),
                const SizedBox(width: 10),
                Expanded(child: scope),
                clear,
              ],
            )
          else
            Column(
              children: [
                activity,
                const SizedBox(height: 10),
                Row(
                  children: [
                    Expanded(child: supplier),
                    const SizedBox(width: 10),
                    Expanded(child: scope),
                  ],
                ),
                const SizedBox(height: 10),
                Row(
                  children: [
                    Expanded(child: category),
                    clear,
                  ],
                ),
              ],
            ),
        ],
      );
    },
  );
  double _columnWidth(RefillField field) =>
      _widths[field.key] ?? (field.key == 'item_code' ? 195 : field.width);

  Widget _grid(double width) => Stack(
    children: [
      Positioned(
        top: 0,
        left: 0,
        right: 0,
        height: 76,
        child: IgnorePointer(
          child: CustomPaint(
            painter: TibahRefillHeaderBands(
              scroll: _horizontalScroll,
              bands: [
                for (final field in tibahRefillFields)
                  (
                    color: tibahRefillHeaderColor(field.key),
                    width: _columnWidth(field),
                  ),
              ],
              frozenColumns: width >= 1050 ? 2 : 0,
              direction: Directionality.of(context),
            ),
          ),
        ),
      ),
      Positioned.fill(
        child: SfDataGridTheme(
          data: SfDataGridThemeData(
            headerColor: Colors.transparent,
            headerHoverColor: Colors.white.withValues(alpha: .08),
            gridLineColor: const Color(0xFFDFE6D7),
            filterIconColor: Colors.white,
            sortIconColor: Colors.white,
            filterPopupBackgroundColor: Colors.white,
            rowHoverColor: const Color(0xFFEDF4E3),
          ),
          child: SfDataGrid(
            key: const ValueKey('tibah-refill-grid'),
            horizontalScrollController: _horizontalScroll,
            source: _source,
            allowFiltering: true,
            allowSorting: true,
            allowMultiColumnSorting: true,
            allowTriStateSorting: true,
            allowColumnsResizing: true,
            isScrollbarAlwaysShown: true,
            frozenColumnsCount: width >= 1050 ? 2 : 0,
            headerRowHeight: 76,
            rowHeight: 52,
            gridLinesVisibility: GridLinesVisibility.both,
            headerGridLinesVisibility: GridLinesVisibility.both,
            onFilterChanged: (_) => _publishView(),
            onColumnSortChanged: (_, _) => _publishView(),
            onColumnResizeUpdate: (d) {
              setState(() => _widths[d.column.columnName] = d.width);
              return true;
            },
            placeholder: Center(
              child: Text(
                _loading
                    ? 'Preparing Tibah refill…'
                    : 'No products match these filters.',
                style: const TextStyle(color: Color(0xFF7F8D70)),
              ),
            ),
            columns: [
              for (final field in tibahRefillFields)
                GridColumn(
                  columnName: field.key,
                  width: _columnWidth(field),
                  minimumWidth: 115,
                  label: Container(
                    alignment: Alignment.centerLeft,
                    padding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 8,
                    ),
                    child: Text(
                      field.label,
                      maxLines: 3,
                      style: const TextStyle(
                        color: Colors.white,
                        fontWeight: FontWeight.w700,
                        fontSize: 12,
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    ],
  );
}

String _message(Object error) => switch (error) {
  PostgrestException() => error.message,
  StateError() => error.message.toString(),
  _ => 'Could not prepare Tibah refill results. Please retry.',
};
