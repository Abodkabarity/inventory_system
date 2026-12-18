import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:syncfusion_flutter_core/theme.dart';
import 'package:syncfusion_flutter_datagrid/datagrid.dart';

import '../../../core/utils/online_master_trial_workbook.dart';

const masterInk = Color(0xff193454);
const masterTeal = Color(0xff087471);
const masterBorder = Color(0xffdce6f0);
final _quantityFormat = NumberFormat('#,##0.####');
final _moneyFormat = NumberFormat('#,##0.00');
final _dateFormat = DateFormat('dd MMM yyyy');

Color masterRankColor(String rank) => switch (rank) {
  'A' => masterTeal,
  'B' => const Color(0xff3557b7),
  'C' => const Color(0xffac345a),
  'N' => const Color(0xff955414),
  'M' => const Color(0xffa34418),
  'T' => const Color(0xff7342b0),
  'S' => const Color(0xff1f6390),
  _ => masterInk,
};

String masterValue(OnlineMasterSheet sheet, int column, Object? value) {
  if (value == null) return '—';
  if (value is! num) return value == 'REVIEW' ? 'Review' : '$value';
  if (sheet == OnlineMasterSheet.products) {
    if (column == 37 || column == 38) {
      return '${(value * 100).toStringAsFixed(1)}%';
    }
    if (column == 6) {
      return _dateFormat.format(
        DateTime.utc(1899, 12, 30).add(Duration(days: value.toInt())),
      );
    }
    if (const {2, 11, 16, 21}.contains(column)) {
      return _moneyFormat.format(value);
    }
  } else if (column == 4 || column == 13) {
    return _moneyFormat.format(value);
  }
  return _quantityFormat.format(value);
}

class OnlineMasterTrialGrid extends StatefulWidget {
  const OnlineMasterTrialGrid({
    super.key,
    required this.sheet,
    required this.headers,
    required this.columns,
    required this.rows,
    required this.onOpen,
    required this.onSort,
    required this.sortColumn,
    required this.ascending,
  });

  final OnlineMasterSheet sheet;
  final List<String> headers;
  final List<int> columns;
  final List<List<Object?>> rows;
  final ValueChanged<List<Object?>> onOpen;
  final ValueChanged<int> onSort;
  final int? sortColumn;
  final bool ascending;

  @override
  State<OnlineMasterTrialGrid> createState() => _OnlineMasterTrialGridState();
}

class _OnlineMasterTrialGridState extends State<OnlineMasterTrialGrid> {
  final _source = _MasterSource();
  final _horizontal = ScrollController();
  final _vertical = ScrollController();
  final _widths = <int, double>{};

  @override
  void initState() {
    super.initState();
    _setRows();
  }

  @override
  void didUpdateWidget(OnlineMasterTrialGrid oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(widget.rows, oldWidget.rows) ||
        !identical(widget.columns, oldWidget.columns)) {
      _setRows();
      if (_vertical.hasClients) _vertical.jumpTo(0);
    }
  }

  void _setRows() => _source.replace(widget.sheet, widget.columns, widget.rows);

  @override
  void dispose() {
    _source.dispose();
    _horizontal.dispose();
    _vertical.dispose();
    super.dispose();
  }

  double _width(int i, bool wide) {
    if (i == widget.sheet.rank) return 88;
    if (i == widget.sheet.name) return wide ? 290 : 210;
    if (i == widget.sheet.code) return 125;
    if (widget.sheet == OnlineMasterSheet.products && (i == 27 || i == 29)) {
      return 340;
    }
    if (widget.sheet == OnlineMasterSheet.branches && i == 0) return 202;
    return 150;
  }

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, size) {
      final scale = MediaQuery.textScalerOf(context).scale(1);
      final wide = size.maxWidth >= 850;
      return SfDataGridTheme(
        data: SfDataGridThemeData(
          headerColor: const Color(0xffeef3fa),
          gridLineColor: masterBorder,
          frozenPaneLineColor: const Color(0xffb4c7db),
          frozenPaneLineWidth: 1,
        ),
        child: SfDataGrid(
          source: _source,
          horizontalScrollController: _horizontal,
          verticalScrollController: _vertical,
          isScrollbarAlwaysShown: true,
          frozenColumnsCount: wide ? 2 : 0,
          rowHeight: 57 * scale,
          headerRowHeight: 70 * scale,
          gridLinesVisibility: GridLinesVisibility.both,
          headerGridLinesVisibility: GridLinesVisibility.both,
          allowColumnsResizing: wide,
          onColumnResizeUpdate: (event) {
            setState(
              () => _widths[int.parse(event.column.columnName)] = event.width,
            );
            return true;
          },
          onCellTap: (event) {
            final i = event.rowColumnIndex.rowIndex - 1;
            if (i >= 0 && i < widget.rows.length) widget.onOpen(widget.rows[i]);
          },
          placeholder: const Center(
            child: Text('No rows match these filters.'),
          ),
          columns: [
            for (final i in widget.columns)
              GridColumn(
                columnName: '$i',
                minimumWidth: i == widget.sheet.name ? 160 : 72,
                width: _widths[i] ?? _width(i, wide),
                label: InkWell(
                  onTap: () => widget.onSort(i),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 8),
                    child: Row(
                      children: [
                        Expanded(
                          child: Text(
                            widget.sheet.label(i, widget.headers[i]),
                            maxLines: 3,
                            overflow: TextOverflow.ellipsis,
                            textAlign: i == widget.sheet.name
                                ? TextAlign.left
                                : TextAlign.center,
                            style: const TextStyle(
                              color: masterInk,
                              fontSize: 13,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ),
                        if (widget.sortColumn == i)
                          Icon(
                            widget.ascending
                                ? Icons.arrow_upward
                                : Icons.arrow_downward,
                            size: 14,
                            color: masterTeal,
                          ),
                      ],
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

class _MasterSource extends DataGridSource {
  late OnlineMasterSheet _sheet;
  List<DataGridRow> _rows = [];
  Map<DataGridRow, int> _positions = {};
  @override
  List<DataGridRow> get rows => _rows;

  void replace(
    OnlineMasterSheet sheet,
    List<int> columns,
    List<List<Object?>> records,
  ) {
    _sheet = sheet;
    _rows = [
      for (final row in records)
        DataGridRow(
          cells: [
            for (final i in columns)
              DataGridCell<Object?>(columnName: '$i', value: row[i]),
          ],
        ),
    ];
    _positions = {for (var i = 0; i < _rows.length; i++) _rows[i]: i};
    notifyListeners();
  }

  @override
  DataGridRowAdapter buildRow(DataGridRow row) => DataGridRowAdapter(
    color: _positions[row]!.isEven ? Colors.white : const Color(0xfff7f9fc),
    cells: [
      for (final cell in row.getCells())
        _cell(int.parse(cell.columnName), cell.value),
    ],
  );

  Widget _cell(int i, Object? value) {
    final name = i == _sheet.name;
    final branch = _sheet == OnlineMasterSheet.branches;
    final label = masterValue(_sheet, i, value);
    if (branch && i == 21 && value is num) {
      final color = value < 7
          ? const Color(0xffb23355)
          : value < 14
          ? const Color(0xff9b5b0e)
          : value < 21
          ? const Color(0xff3557b7)
          : masterTeal;
      return Padding(
        padding: const EdgeInsets.symmetric(horizontal: 15),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Text(
              '$label days',
              style: TextStyle(color: color, fontWeight: FontWeight.w700),
            ),
            const SizedBox(height: 5),
            LinearProgressIndicator(
              value: (value / 21).clamp(0.0, 1.0),
              minHeight: 4,
              color: color,
              backgroundColor: const Color(0xffe3eaf3),
              borderRadius: BorderRadius.circular(4),
            ),
          ],
        ),
      );
    }
    final color = i == _sheet.rank
        ? masterRankColor('$value')
        : branch && i == 22
        ? switch (value) {
            'Available' => masterTeal,
            'Out of Stock' => const Color(0xffa52548),
            _ => const Color(0xff885014),
          }
        : masterInk;
    final badge = i == _sheet.rank || branch && i == 22;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8),
      alignment: name ? Alignment.centerLeft : Alignment.center,
      child: Tooltip(
        message: label,
        child: DecoratedBox(
          decoration: BoxDecoration(
            color: badge ? color.withValues(alpha: .09) : null,
            borderRadius: BorderRadius.circular(7),
          ),
          child: Padding(
            padding: badge
                ? const EdgeInsets.symmetric(horizontal: 8, vertical: 5)
                : EdgeInsets.zero,
            child: Text(
              label,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              textAlign: name ? TextAlign.start : TextAlign.center,
              style: TextStyle(
                color: color,
                fontSize: 14,
                fontWeight: name || badge ? FontWeight.w700 : FontWeight.w400,
              ),
            ),
          ),
        ),
      ),
    );
  }
}
