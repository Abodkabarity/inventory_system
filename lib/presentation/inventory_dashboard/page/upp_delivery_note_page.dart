import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:syncfusion_flutter_core/theme.dart';
import 'package:syncfusion_flutter_datagrid/datagrid.dart';
import '../../../core/theme/app_button_colors.dart';
import '../../../core/utils/store_branch_identity_registry.dart';
import '../../../core/utils/upp_delivery_export.dart';
import '../../../data/datasources/remote/upp_delivery_remote_ds.dart';
import '../../../domain/entities/upp_delivery_note.dart';
import '../../widgets/dashboard_theme.dart';
import '../widgets/upp_delivery_grid.dart';

const uppDeliveryPalette = DashboardPalette(
  header: [Color(0xFF542F25), Color(0xFF95583E), Color(0xFF4D2D24)],
  accent: Color(0xFFA4603E),
  wave: Color(0xFFDEA078),
  edge: Color(0xFFFFD9B6),
  glow: Color(0xFFFFB57C),
  surface: Color(0xFFFCF7F3),
  border: Color(0xFFEADACF),
);

class UppDeliveryNotePage extends StatefulWidget {
  final UppDeliveryRepository? repository;
  final Future<void> Function(List<UppDeliveryNote>)? onExport;
  const UppDeliveryNotePage({super.key, this.repository, this.onExport});
  @override
  State<UppDeliveryNotePage> createState() => _UppDeliveryNotePageState();
}

class _UppDeliveryNotePageState extends State<UppDeliveryNotePage> {
  late final UppDeliveryRepository _repository;
  final _source = UppDeliveryGridSource(), _search = TextEditingController();
  final _widths = <String, double>{};
  List<UppDeliveryNote> _rows = [], _view = [];
  String _warehouse = '', _customer = '', _month = '', _error = '';
  String _qty = '0';
  int _notes = 0, _products = 0, _loaded = 0, _total = 0;
  DateTimeRange? _range;
  bool _loading = true, _exporting = false, _scheduled = false;
  final _number = NumberFormat.decimalPattern('en');
  @override
  void initState() {
    super.initState();
    _repository =
        widget.repository ?? UppDeliveryRemoteDs(Supabase.instance.client);
    StoreBranchIdentityRegistry.groups.addListener(_registryChanged);
    _load();
  }

  @override
  void dispose() {
    StoreBranchIdentityRegistry.groups.removeListener(_registryChanged);
    _source.dispose();
    _search.dispose();
    super.dispose();
  }

  void _registryChanged() {
    if (mounted) {
      _filter();
      setState(() {});
    }
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = '';
      _loaded = 0;
      _total = 0;
    });
    try {
      final rows = await _repository.fetchAll(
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
      setState(() => _rows = rows);
      _filter();
    } catch (error) {
      if (mounted) setState(() => _error = _message(error));
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  void _filter() {
    final query = _search.text.trim().toLowerCase();
    final from = _range == null
        ? null
        : DateFormat('yyyy-MM-dd').format(_range!.start);
    final to = _range == null
        ? null
        : DateFormat('yyyy-MM-dd').format(_range!.end);
    final rows = _rows
        .where(
          (row) =>
              (_warehouse.isEmpty || row.text('warehouse') == _warehouse) &&
              (_customer.isEmpty || row.text('customer') == _customer) &&
              (_month.isEmpty || row.text('source_month') == _month) &&
              (from == null || row.text('dvn_date').compareTo(from) >= 0) &&
              (to == null || row.text('dvn_date').compareTo(to) <= 0) &&
              (query.isEmpty ||
                  [
                    'item_code',
                    'item_name',
                    'dvn_no',
                    'reference',
                    'customer_ref',
                    'customer',
                    'batch_no',
                  ].any((key) => row.text(key).toLowerCase().contains(query)) ||
                  StoreBranchIdentityRegistry.displayName(
                    row.text('warehouse'),
                  ).toLowerCase().contains(query)),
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
        _view = rows;
        _notes = rows.map((r) => r.documentIdentity).toSet().length;
        _products = rows
            .map((r) => r.text('item_code'))
            .where((v) => v.isNotEmpty)
            .toSet()
            .length;
        _qty = sumUppDeliveryQty(rows);
      });
    });
  }

  void _clear() {
    _search.clear();
    setState(() {
      _warehouse = '';
      _customer = '';
      _month = '';
      _range = null;
    });
    _source.clearFilters();
    _filter();
  }

  Future<void> _dates() async {
    final chosen = await showDateRangePicker(
      context: context,
      firstDate: DateTime(2000),
      lastDate: DateTime(2100),
      initialDateRange: _range,
      helpText: 'Delivery date range',
      saveText: 'Apply',
      builder: (context, child) => Theme(
        data: Theme.of(context).copyWith(
          colorScheme: Theme.of(context).colorScheme.copyWith(
            primary: uppDeliveryPalette.accent,
            onPrimary: Colors.white,
          ),
          textButtonTheme: const TextButtonThemeData(
            style: AppButtonColors.plain,
          ),
        ),
        child: child!,
      ),
    );
    if (chosen == null || !mounted) return;
    setState(() {
      _range = chosen;
      _month = '';
    });
    _filter();
  }

  Future<void> _export() async {
    if (_exporting || _source.effectiveRows.isEmpty) return;
    setState(() => _exporting = true);
    try {
      await (widget.onExport ?? UppDeliveryExport.download)(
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
        primary: uppDeliveryPalette.accent,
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
          borderSide: BorderSide(color: uppDeliveryPalette.border),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(10),
          borderSide: BorderSide(color: uppDeliveryPalette.border),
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
          color: uppDeliveryPalette.header.last,
          child: Column(
            children: [
              DashboardWaveHeader(
                palette: uppDeliveryPalette,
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
                          color: Colors.white.withValues(alpha: .1),
                          borderRadius: BorderRadius.circular(17),
                          border: Border.all(
                            color: uppDeliveryPalette.edge.withValues(
                              alpha: .4,
                            ),
                          ),
                        ),
                        child: const Icon(
                          Icons.local_shipping_outlined,
                          color: Colors.white,
                          size: 29,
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
                                color: Color(0xFFF6DCCB),
                                fontSize: 10,
                                letterSpacing: 1.4,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                            SizedBox(height: 4),
                            Text(
                              'UPP Delivery Note',
                              style: TextStyle(
                                color: Colors.white,
                                fontSize: 28,
                                fontWeight: FontWeight.w800,
                                height: 1.2,
                              ),
                            ),
                            SizedBox(height: 5),
                            Text(
                              'Delivery records, products and batches.',
                              style: TextStyle(
                                color: Color(0xFFFFEADF),
                                fontSize: 12,
                              ),
                            ),
                          ],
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
                    color: uppDeliveryPalette.surface,
                    borderRadius: const BorderRadius.vertical(
                      top: Radius.circular(27),
                    ),
                  ),
                  child: Column(
                    children: [
                      _metrics(),
                      const SizedBox(height: 15),
                      Row(
                        children: [
                          const Expanded(
                            child: Text(
                              'Delivery register',
                              style: TextStyle(
                                fontSize: 14,
                                fontWeight: FontWeight.w700,
                                color: Color(0xFF5B3C2E),
                              ),
                            ),
                          ),
                          OutlinedButton.icon(
                            style: AppButtonColors.plain,
                            onPressed: _loading ? null : _load,
                            icon: const Icon(Icons.refresh, size: 18),
                            label: const Text('Reload'),
                          ),
                          const SizedBox(width: 9),
                          FilledButton.icon(
                            key: const ValueKey('upp-delivery-export'),
                            style: FilledButton.styleFrom(
                              backgroundColor: uppDeliveryPalette.header[1],
                              foregroundColor: Colors.white,
                            ),
                            onPressed: _loading || _exporting || _view.isEmpty
                                ? null
                                : _export,
                            icon: const Icon(Icons.download_outlined, size: 18),
                            label: Text(_exporting ? 'Exporting…' : 'Export'),
                          ),
                        ],
                      ),
                      const SizedBox(height: 13),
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
                                    ? 'Loading ${_number.format(_loaded)} / ${_number.format(_total)} delivery rows'
                                    : 'Loading delivery notes…',
                                style: const TextStyle(
                                  fontSize: 11,
                                  color: Color(0xFF8A786B),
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
                                    color: Color(0xFFB42318),
                                    fontSize: 12,
                                  ),
                                ),
                              ),
                              TextButton(
                                style: AppButtonColors.plain,
                                onPressed: _loading ? null : _load,
                                child: const Text('Retry'),
                              ),
                            ],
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
                                '${_number.format(_view.length)} matching rows',
                                style: const TextStyle(
                                  fontSize: 11,
                                  color: Color(0xFF8A786B),
                                ),
                              ),
                            ),
                            const Text(
                              'UPP references',
                              style: TextStyle(
                                fontSize: 11,
                                color: Color(0xFF8A786B),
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

  Widget _metrics() => LayoutBuilder(
    builder: (context, box) {
      final columns = box.maxWidth >= 850 ? 4 : 2,
          width = (box.maxWidth - (columns - 1) * 12) / columns;
      final metrics = [
        (
          'notes',
          'Delivery notes',
          _notes,
          Icons.receipt_long_outlined,
          uppDeliveryPalette.accent,
        ),
        (
          'products',
          'Products',
          _products,
          Icons.medication_outlined,
          const Color(0xFF397390),
        ),
        (
          'qty',
          'Delivery Qty',
          0,
          Icons.inventory_2_outlined,
          const Color(0xFF35795E),
        ),
        (
          'rows',
          'Report rows',
          _view.length,
          Icons.view_list_outlined,
          const Color(0xFF846184),
        ),
      ];
      return Wrap(
        spacing: 12,
        runSpacing: 12,
        children: [
          for (final metric in metrics)
            SizedBox(
              width: width,
              height: width < 250 ? 82 : 86,
              child: DashboardMetricCard(
                id: metric.$1,
                keyPrefix: 'upp-delivery-metric',
                title: metric.$2,
                count: metric.$3,
                displayValue: metric.$1 == 'qty'
                    ? formatUppDeliveryQty(_qty)
                    : null,
                icon: metric.$4,
                color: metric.$5,
                background: [
                  Color.lerp(Colors.white, metric.$5, .04)!,
                  Color.lerp(Colors.white, metric.$5, .13)!,
                ],
                small: width < 250,
                selected: false,
                onTap: null,
              ),
            ),
        ],
      );
    },
  );

  Widget _dropdown(
    String label,
    String value,
    List<String> values,
    ValueChanged<String> changed, {
    bool warehouse = false,
  }) => DropdownButtonFormField<String>(
    key: ValueKey('upp-delivery-$label-$value'),
    initialValue: value,
    isExpanded: true,
    decoration: InputDecoration(labelText: label, isDense: true),
    items: [
      DropdownMenuItem(value: '', child: Text('All ${label.toLowerCase()}')),
      for (final item in {if (value.isNotEmpty) value, ...values})
        DropdownMenuItem(
          value: item,
          child: Tooltip(
            message: warehouse
                ? StoreBranchIdentityRegistry.displayName(item)
                : item,
            child: Text(
              warehouse
                  ? StoreBranchIdentityRegistry.displayName(item)
                  : label == 'Month'
                  ? DateFormat('MMM yyyy').format(DateTime.parse(item))
                  : item,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          ),
        ),
    ],
    onChanged: (v) => changed(v ?? ''),
  );

  Widget _filters() => LayoutBuilder(
    builder: (context, box) {
      final warehouses =
          _rows
              .map((r) => r.text('warehouse'))
              .where((v) => v.isNotEmpty)
              .toSet()
              .toList()
            ..sort();
      final customers =
          _rows
              .map((r) => r.text('customer'))
              .where((v) => v.isNotEmpty)
              .toSet()
              .toList()
            ..sort();
      final months = _rows.map((r) => r.text('source_month')).toSet().toList()
        ..sort((a, b) => b.compareTo(a));
      final search = TextField(
        key: const ValueKey('upp-delivery-search'),
        controller: _search,
        onChanged: (_) => _filter(),
        decoration: const InputDecoration(
          hintText: 'Search item code, name, DVN, reference or batch',
          prefixIcon: Icon(Icons.search, size: 20),
        ),
      );
      final warehouse = _dropdown('Warehouse', _warehouse, warehouses, (value) {
        setState(() => _warehouse = value);
        _filter();
      }, warehouse: true);
      final customer = _dropdown('Customer', _customer, customers, (value) {
        setState(() => _customer = value);
        _filter();
      });
      final month = _dropdown('Month', _month, months, (value) {
        setState(() {
          _month = value;
          _range = null;
        });
        _filter();
      });
      final dates = OutlinedButton.icon(
        key: const ValueKey('upp-delivery-dates'),
        style: AppButtonColors.plain,
        onPressed: _dates,
        icon: const Icon(Icons.date_range_outlined, size: 18),
        label: Text(
          _range == null
              ? 'Date range'
              : '${DateFormat('dd MMM yy').format(_range!.start)} – ${DateFormat('dd MMM yy').format(_range!.end)}',
        ),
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
          const SizedBox(height: 11),
          if (box.maxWidth >= 1050)
            Row(
              children: [
                SizedBox(width: 190, child: warehouse),
                const SizedBox(width: 10),
                Expanded(child: customer),
                const SizedBox(width: 10),
                SizedBox(width: 160, child: month),
                const SizedBox(width: 10),
                dates,
                clear,
              ],
            )
          else
            Column(
              children: [
                Row(
                  children: [
                    Expanded(child: warehouse),
                    const SizedBox(width: 10),
                    Expanded(child: month),
                  ],
                ),
                const SizedBox(height: 10),
                customer,
                const SizedBox(height: 6),
                Row(
                  children: [
                    Expanded(
                      child: Align(
                        alignment: Alignment.centerLeft,
                        child: dates,
                      ),
                    ),
                    clear,
                  ],
                ),
              ],
            ),
        ],
      );
    },
  );

  Widget _grid(double width) => SfDataGridTheme(
    data: SfDataGridThemeData(
      headerColor: uppDeliveryPalette.header.first,
      gridLineColor: const Color(0xFFEADFD5),
      filterIconColor: Colors.white,
      sortIconColor: Colors.white,
      filterPopupBackgroundColor: Colors.white,
      rowHoverColor: const Color(0xFFFAEDE3),
    ),
    child: SfDataGrid(
      key: const ValueKey('upp-delivery-grid'),
      source: _source,
      allowFiltering: true,
      allowSorting: true,
      allowMultiColumnSorting: true,
      allowTriStateSorting: true,
      allowColumnsResizing: true,
      isScrollbarAlwaysShown: true,
      frozenColumnsCount: width >= 1050 ? 2 : 0,
      headerRowHeight: 58,
      rowHeight: 52,
      gridLinesVisibility: GridLinesVisibility.both,
      headerGridLinesVisibility: GridLinesVisibility.both,
      onFilterChanged: (_) => _publishView(),
      onColumnSortChanged: (_, _) => _publishView(),
      onColumnResizeUpdate: (details) {
        setState(() => _widths[details.column.columnName] = details.width);
        return true;
      },
      placeholder: Center(
        child: Text(
          _loading
              ? 'Loading UPP Delivery Note…'
              : 'No delivery notes match these filters.',
          style: const TextStyle(color: Color(0xFF8A786B)),
        ),
      ),
      columns: [
        for (final f in uppDeliveryFields)
          GridColumn(
            columnName: f.key,
            width: _widths[f.key] ?? f.width,
            minimumWidth: 110,
            label: Container(
              alignment: Alignment.centerLeft,
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  colors: [
                    uppDeliveryPalette.header.first,
                    uppDeliveryPalette.header[1],
                  ],
                ),
              ),
              child: Text(
                f.label,
                maxLines: 2,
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
  );
}

String _message(Object error) => switch (error) {
  PostgrestException() => error.message,
  StateError() => error.message.toString(),
  _ => 'Could not load delivery notes. Please retry.',
};
