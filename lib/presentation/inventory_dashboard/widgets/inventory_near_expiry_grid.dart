import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:syncfusion_flutter_core/theme.dart';
import 'package:syncfusion_flutter_datagrid/datagrid.dart';
import '../../../core/utils/store_branch_identity_registry.dart';
import '../../../domain/entities/inventory_near_expiry.dart';
import 'stock_selectable_cell_text.dart';

class InventoryNearExpiryGrid extends StatefulWidget {
  const InventoryNearExpiryGrid({super.key, required this.rows});
  final List<InventoryExpiryRow> rows;
  @override
  State<InventoryNearExpiryGrid> createState() =>
      InventoryNearExpiryGridState();
}

class InventoryNearExpiryGridState extends State<InventoryNearExpiryGrid> {
  final _source = _InventoryExpirySource();
  final _widths = <String, double>{};
  List<InventoryExpiryRow> get visibleRows =>
      _source.effectiveRows.map((r) => _source.values[r]!).toList();
  @override
  void initState() {
    super.initState();
    _source.update(widget.rows);
    StoreBranchIdentityRegistry.groups.addListener(_namesChanged);
  }

  void _namesChanged() {
    _source.update(widget.rows);
  }

  @override
  void didUpdateWidget(covariant InventoryNearExpiryGrid oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!listEquals(oldWidget.rows, widget.rows)) _source.update(widget.rows);
  }

  @override
  void dispose() {
    StoreBranchIdentityRegistry.groups.removeListener(_namesChanged);
    _source.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => SfDataGridTheme(
    data: SfDataGridThemeData(
      headerColor: const Color(0xFF123E67),
      filterIconColor: Colors.white,
      gridLineColor: const Color(0xFFDEE9F3),
      selectionColor: const Color(0xFFE3F2FC),
      okFilteringLabelButtonColor: const Color(0xFF167DB5),
      okFilteringLabelColor: Colors.white,
      cancelFilteringLabelButtonColor: Colors.white,
      cancelFilteringLabelColor: Colors.black,
      filterIcon: Builder(
        builder: (context) {
          final name = _headerName(context);
          final active = _source.filterConditions.containsKey(name);
          return Icon(
            active ? Icons.filter_alt : Icons.filter_alt_outlined,
            size: 16,
            color: active ? const Color(0xFF8BE0FF) : Colors.white,
          );
        },
      ),
      sortIcon: Builder(
        builder: (context) {
          final name = _headerName(context);
          final sort = _source.sortedColumns
              .where((s) => s.name == name)
              .firstOrNull;
          if (sort == null) return const SizedBox.shrink();
          return Icon(
            sort.sortDirection == DataGridSortDirection.ascending
                ? Icons.arrow_upward
                : Icons.arrow_downward,
            size: 14,
            color: Colors.white,
          );
        },
      ),
    ),
    child: SfDataGrid(
      key: const ValueKey('inventory-expiry-grid'),
      source: _source,
      allowSorting: true,
      allowFiltering: true,
      allowColumnsResizing: true,
      columnResizeMode: ColumnResizeMode.onResizeEnd,
      onColumnResizeUpdate: (details) {
        setState(() => _widths[details.column.columnName] = details.width);
        return true;
      },
      gridLinesVisibility: GridLinesVisibility.both,
      headerGridLinesVisibility: GridLinesVisibility.both,
      rowHeight: 49,
      headerRowHeight: 44,
      columnWidthMode: ColumnWidthMode.fill,
      columns: [
        for (final (name, width) in const [
          ('Branch', 170.0),
          ('Item Code', 140.0),
          ('Product', 360.0),
          ('Expiry Month', 150.0),
          ('Quantity', 130.0),
          ('Unit', 100.0),
          ('Projects', 150.0),
          ('Confirmed (UAE)', 180.0),
        ])
          GridColumn(
            columnName: name,
            width: _widths[name] ?? (name == 'Product' ? double.nan : width),
            minimumWidth: name == 'Product' ? 260 : 90,
            label: Container(
              alignment: Alignment.centerLeft,
              padding: const EdgeInsets.symmetric(horizontal: 12),
              child: Text(
                name,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  color: Colors.white,
                  fontWeight: FontWeight.w600,
                  fontSize: 12,
                ),
              ),
            ),
          ),
      ],
    ),
  );

  String _headerName(BuildContext context) {
    var name = '';
    context.visitAncestorElements((element) {
      if (element is GridHeaderCellElement) {
        name = element.column.columnName;
        return false;
      }
      return true;
    });
    return name;
  }
}

class _InventoryExpirySource extends DataGridSource {
  final values = <DataGridRow, InventoryExpiryRow>{};
  final _positions = <DataGridRow, int>{};
  List<DataGridRow> _rows = [];
  @override
  List<DataGridRow> get rows => _rows;
  void update(List<InventoryExpiryRow> data) {
    values.clear();
    _positions.clear();
    _rows = data.map((r) {
      final time = r.confirmedAt.toUtc().add(const Duration(hours: 4));
      final row = DataGridRow(
        cells: [
          DataGridCell<String>(
            columnName: 'Branch',
            value: StoreBranchIdentityRegistry.displayName(r.branch),
          ),
          DataGridCell<String>(
            columnName: 'Item Code',
            value: r.first.itemCode,
          ),
          DataGridCell<String>(columnName: 'Product', value: r.first.itemName),
          DataGridCell<DateTime>(
            columnName: 'Expiry Month',
            value: DateTime(r.first.expiry.year, r.first.expiry.month),
          ),
          DataGridCell<num>(columnName: 'Quantity', value: r.quantity),
          DataGridCell<String>(columnName: 'Unit', value: r.unit),
          DataGridCell<String>(columnName: 'Projects', value: r.projects),
          DataGridCell<DateTime>(
            columnName: 'Confirmed (UAE)',
            value: DateTime(
              time.year,
              time.month,
              time.day,
              time.hour,
              time.minute,
            ),
          ),
        ],
      );
      values[row] = r;
      _positions[row] = _positions.length;
      return row;
    }).toList();
    notifyDataSourceListeners();
  }

  @override
  DataGridRowAdapter buildRow(DataGridRow row) => DataGridRowAdapter(
    color: (_positions[row] ?? 0).isEven
        ? Colors.white
        : const Color(0xFFF5F9FD),
    cells: row.getCells().map((cell) {
      final value = cell.value;
      final label = value is DateTime
          ? DateFormat(
              cell.columnName == 'Expiry Month'
                  ? 'MMM yyyy'
                  : 'dd MMM yyyy · HH:mm',
            ).format(value)
          : value is num
          ? NumberFormat('0.###').format(value)
          : value?.toString() ?? 'Check unit setup';
      return Container(
        alignment: cell.columnName == 'Quantity'
            ? Alignment.centerRight
            : Alignment.centerLeft,
        padding: const EdgeInsets.symmetric(horizontal: 12),
        child: Tooltip(
          message: label,
          child: StockSelectableCellText(
            label,
            maxLines: 1,
            style: TextStyle(
              fontSize: 12,
              color: value == null
                  ? const Color(0xFFB45309)
                  : const Color(0xFF153653),
              fontWeight:
                  cell.columnName == 'Product' || cell.columnName == 'Quantity'
                  ? FontWeight.w600
                  : FontWeight.w400,
            ),
          ),
        ),
      );
    }).toList(),
  );
}
