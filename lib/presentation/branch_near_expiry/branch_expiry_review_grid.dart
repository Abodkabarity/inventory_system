import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart';
import 'package:syncfusion_flutter_core/theme.dart';
import 'package:syncfusion_flutter_datagrid/datagrid.dart';
import '../../domain/entities/branch_near_expiry.dart';
import 'branch_expiry_style.dart';
import 'branch_expiry_dashboard_ui.dart';

/// The same grid engine used by Daily Order. Search/project filtering is done
/// before this widget so a duplicate group is never partially hidden.
class BranchExpiryReviewGrid extends StatefulWidget {
  final List<BranchExpiryGroup> groups;
  final List<BranchExpiryProduct> products;
  final bool readOnly, busy;
  final String emptyMessage;
  final Set<String> selectedIds;
  final ValueChanged<Set<String>>? onSelectionChanged;
  final ValueChanged<BranchExpiryEntry> onEdit, onDelete;
  final ValueChanged<List<BranchExpiryEntry>>? onDeleteUnits;
  final ValueChanged<BranchExpiryGroup> onReview;
  final ValueChanged<List<BranchExpiryGroup>>? onReviewUnits;
  final ValueChanged<BranchExpiryEntry>? onEditQuantity, onEditExpiry;
  const BranchExpiryReviewGrid({
    super.key,
    required this.groups,
    this.products = const [],
    this.emptyMessage = 'No matching entries',
    this.selectedIds = const {},
    this.onSelectionChanged,
    required this.readOnly,
    required this.busy,
    required this.onEdit,
    required this.onDelete,
    this.onDeleteUnits,
    required this.onReview,
    this.onReviewUnits,
    this.onEditQuantity,
    this.onEditExpiry,
  });
  @override
  State<BranchExpiryReviewGrid> createState() => BranchExpiryReviewGridState();
}

class BranchExpiryReviewGridState extends State<BranchExpiryReviewGrid> {
  late final BranchExpiryReviewSource _source;
  final _controller = DataGridController();
  late final _ReviewSelectionManager _selection;
  final _widths = <String, double>{};
  List<BranchExpiryEntry> get visibleEntries =>
      _source.effectiveRows.expand(_source.entriesFor).toList();
  @override
  void initState() {
    super.initState();
    _selection = _ReviewSelectionManager(_copyCell);
    _source = BranchExpiryReviewSource();
    _update();
  }

  void _update() => _source.update(
    widget.groups,
    products: widget.products,
    readOnly: widget.readOnly,
    busy: widget.busy,
    onEdit: widget.onEdit,
    onDelete: widget.onDelete,
    onDeleteUnits: widget.onDeleteUnits,
    onReview: widget.onReview,
    onReviewUnits: widget.onReviewUnits,
    onEditQuantity: widget.onEditQuantity,
    onEditExpiry: widget.onEditExpiry,
    selectedIds: widget.selectedIds,
    onToggle: widget.onSelectionChanged == null
        ? null
        : (rowIds) {
            final ids = Set<String>.of(widget.selectedIds);
            if (rowIds.every(ids.contains)) {
              ids.removeAll(rowIds);
            } else {
              ids.addAll(rowIds);
            }
            widget.onSelectionChanged!(ids);
          },
  );
  @override
  void didUpdateWidget(covariant BranchExpiryReviewGrid oldWidget) {
    super.didUpdateWidget(oldWidget);
    _update();
  }

  @override
  void dispose() {
    _source.dispose();
    _controller.dispose();
    super.dispose();
  }

  void _copyCell() {
    final index = _controller.currentCell;
    if (index.rowIndex < 0 || index.rowIndex >= _source.effectiveRows.length) {
      return;
    }
    final cells = _source.effectiveRows[index.rowIndex].getCells();
    if (index.columnIndex < 0 || index.columnIndex >= cells.length) return;
    final cell = cells[index.columnIndex];
    if (cell.columnName == 'actions' || cell.columnName == 'selected') return;
    final value = cell.value;
    Clipboard.setData(
      ClipboardData(
        text: value is DateTime
            ? DateFormat('MM/yyyy').format(value)
            : '$value',
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (_, constraints) {
        final columns = <(String, String, double)>[
          ('selected', '', 48),
          ('code', 'Entry ID', 180),
          ('expiry', 'Expiry Month', 175),
          if (_source.hasBatches) ('batch', 'Batch', 150),
          ('status', 'Status', 260),
          ('name', 'Product', 440),
          ('unit', 'Pack', 150),
          ('project', 'Project(s)', 235),
          ('quantity', 'Quantity', 150),
          if (!widget.readOnly) ('actions', 'Actions', 100),
        ];
        final scale =
            ((constraints.maxWidth - 48 - (widget.readOnly ? 0 : 100)) / 1590)
                .clamp(.78, 1.2);
        final ids =
            _source.effectiveRows.isNotEmpty ||
                _source.filterConditions.isNotEmpty
            ? visibleEntries.map((e) => e.id).toSet()
            : widget.groups.expand((g) => g.entries).map((e) => e.id).toSet();
        final selectedCount = ids.where(widget.selectedIds.contains).length;
        return CallbackShortcuts(
          bindings: {
            const SingleActivator(LogicalKeyboardKey.keyC, control: true):
                _copyCell,
            const SingleActivator(LogicalKeyboardKey.keyC, meta: true):
                _copyCell,
          },
          child: SfDataGridTheme(
            data: SfDataGridThemeData(
              headerColor: const Color(0xFFDFF1FF),
              gridLineColor: const Color(0xFFD5E9FC),
              frozenPaneLineColor: const Color(0xFFC5DFF5),
              frozenPaneLineWidth: 1,
              selectionColor: const Color(0xFFDCEFFC),
              rowHoverColor: const Color(0xFFEAF4FB),
              filterPopupBackgroundColor: Colors.white,
              filterPopupTextStyle: const TextStyle(
                fontFamily: 'Roboto',
                color: ExpiryDashboard.ink,
              ),
              filterPopupIconColor: ExpiryDashboard.blue,
              filterPopupInputBorderColor: ExpiryDashboard.line,
              filterPopupCheckColor: Colors.white,
              filterPopupCheckboxFillColor: WidgetStateProperty.resolveWith(
                (states) => states.contains(WidgetState.selected)
                    ? ExpiryDashboard.blue
                    : Colors.white,
              ),
              okFilteringLabelButtonColor: ExpiryDashboard.blue,
              okFilteringLabelColor: Colors.white,
              cancelFilteringLabelButtonColor: Colors.white,
              cancelFilteringLabelColor: ExpiryDashboard.blue,
              filterIcon: Builder(
                builder: (context) {
                  var name = '';
                  context.visitAncestorElements((element) {
                    if (element is GridHeaderCellElement) {
                      name = element.column.columnName;
                      return false;
                    }
                    return true;
                  });
                  final active = _source.filterConditions.containsKey(name);
                  return Icon(
                    active
                        ? Icons.filter_alt_rounded
                        : Icons.filter_alt_outlined,
                    key: ValueKey('expiry-column-filter-$name'),
                    size: 17,
                    color: active
                        ? ExpiryDashboard.blue
                        : const Color(0xFF567796),
                  );
                },
              ),
              sortIcon: Builder(
                builder: (context) {
                  var name = '';
                  context.visitAncestorElements((element) {
                    if (element is GridHeaderCellElement) {
                      name = element.column.columnName;
                      return false;
                    }
                    return true;
                  });
                  final sort = _source.sortedColumns
                      .where((s) => s.name == name)
                      .firstOrNull;
                  if (sort == null) return const SizedBox.shrink();
                  return Icon(
                    sort.sortDirection == DataGridSortDirection.ascending
                        ? Icons.arrow_upward_rounded
                        : Icons.arrow_downward_rounded,
                    size: 15,
                    color: ExpiryDashboard.blue,
                  );
                },
              ),
            ),
            // SelectionArea keeps grid cells selectable in a browser while
            // preserving the DataGrid's click, double-click and Ctrl+C flows.
            child: SelectionArea(
              child: SfDataGrid(
                key: const ValueKey('expiry-review-grid'),
                placeholder: Center(
                  child: Text(
                    widget.emptyMessage,
                    style: const TextStyle(
                      fontFamily: 'Roboto',
                      color: ExpiryStyle.muted,
                      fontSize: 15,
                    ),
                  ),
                ),
                source: _source,
                selectionManager: _selection,
                controller: _controller,
                allowSorting: true,
                allowFiltering: true,
                allowEditing:
                    !widget.readOnly &&
                    (widget.onEditQuantity != null ||
                        widget.onEditExpiry != null),
                editingGestureType: EditingGestureType.doubleTap,
                onFilterChanged: (_) => setState(() {}),
                allowMultiColumnSorting: true,
                allowTriStateSorting: true,
                allowColumnsResizing: true,
                selectionMode: SelectionMode.single,
                navigationMode: GridNavigationMode.cell,
                frozenColumnsCount: constraints.maxWidth >= 1000 ? 2 : 0,
                footerFrozenColumnsCount: constraints.maxWidth >= 1000
                    ? (widget.readOnly ? 1 : 2)
                    : 0,
                gridLinesVisibility: GridLinesVisibility.both,
                headerGridLinesVisibility: GridLinesVisibility.both,
                isScrollbarAlwaysShown: true,
                rowHeight: 64,
                headerRowHeight: 48,
                onColumnResizeUpdate: (details) {
                  setState(
                    () => _widths[details.column.columnName] = details.width,
                  );
                  return true;
                },
                columns: [
                  for (final col in columns)
                    GridColumn(
                      columnName: col.$1,
                      width:
                          _widths[col.$1] ??
                          (col.$1 == 'selected' || col.$1 == 'actions'
                              ? col.$3
                              : (col.$1 == 'quantity' ? 150 : col.$3 * scale)),
                      minimumWidth: col.$1 == 'selected'
                          ? 48
                          : col.$1 == 'quantity'
                          ? 140
                          : 80,
                      allowSorting: col.$1 != 'actions' && col.$1 != 'selected',
                      allowFiltering:
                          col.$1 != 'actions' && col.$1 != 'selected',
                      allowEditing: col.$1 == 'quantity' || col.$1 == 'expiry',
                      label: col.$1 == 'selected'
                          ? Checkbox(
                              key: const ValueKey('expiry-select-visible'),
                              tristate: true,
                              value: selectedCount == 0
                                  ? false
                                  : selectedCount == ids.length
                                  ? true
                                  : null,
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(4),
                              ),
                              side: const BorderSide(
                                color: ExpiryDashboard.ink,
                                width: 1.5,
                              ),
                              activeColor: ExpiryDashboard.blue,
                              onChanged:
                                  widget.busy ||
                                      widget.onSelectionChanged == null ||
                                      ids.isEmpty
                                  ? null
                                  : (_) {
                                      final current = visibleEntries
                                          .map((e) => e.id)
                                          .toSet();
                                      final allSelected = current.every(
                                        widget.selectedIds.contains,
                                      );
                                      widget.onSelectionChanged!(
                                        allSelected ? <String>{} : current,
                                      );
                                    },
                            )
                          : Container(
                              alignment: col.$1 == 'quantity'
                                  ? Alignment.centerRight
                                  : Alignment.centerLeft,
                              padding: const EdgeInsets.symmetric(
                                horizontal: 18,
                              ),
                              child: Text(
                                col.$2,
                                style: const TextStyle(
                                  fontFamily: 'Roboto',
                                  fontSize: 15,
                                  fontWeight: FontWeight.w700,
                                  color: ExpiryDashboard.ink,
                                ),
                              ),
                            ),
                    ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }
}

class _ReviewSelectionManager extends RowSelectionManager {
  final VoidCallback copy;
  _ReviewSelectionManager(this.copy);
  @override
  Future<void> handleKeyEvent(KeyEvent event) async {
    if (event is KeyDownEvent &&
        event.logicalKey == LogicalKeyboardKey.keyC &&
        (HardwareKeyboard.instance.isControlPressed ||
            HardwareKeyboard.instance.isMetaPressed)) {
      copy();
      return;
    }
    await super.handleKeyEvent(event);
  }
}

class BranchExpiryReviewSource extends DataGridSource {
  List<DataGridRow> _rows = [];
  final _records =
      <
        DataGridRow,
        (BranchExpiryGroup, BranchExpiryUnitSummary, List<BranchExpiryGroup>)
      >{};
  bool _busy = false, _readOnly = true;
  ValueChanged<BranchExpiryEntry>? _onEditQuantity, _onEditExpiry;
  Set<String> _selectedIds = {};
  ValueChanged<List<String>>? _onToggle;
  late ValueChanged<BranchExpiryEntry> _onEdit, _onDelete;
  ValueChanged<List<BranchExpiryEntry>>? _onDeleteUnits;
  late ValueChanged<BranchExpiryGroup> _onReview;
  ValueChanged<List<BranchExpiryGroup>>? _onReviewUnits;
  bool hasBatches = false;
  @override
  List<DataGridRow> get rows => _rows;
  BranchExpiryEntry entryFor(DataGridRow row) => _records[row]!.$2.first;
  List<BranchExpiryEntry> entriesFor(DataGridRow row) =>
      _records[row]!.$2.entries;
  void _review(DataGridRow row) {
    final record = _records[row]!;
    if (record.$3.length > 1 && _onReviewUnits != null) {
      _onReviewUnits!(record.$3);
    } else {
      _onReview(record.$1);
    }
  }

  void update(
    List<BranchExpiryGroup> groups, {
    List<BranchExpiryProduct> products = const [],
    required bool readOnly,
    required bool busy,
    required ValueChanged<BranchExpiryEntry> onEdit,
    required ValueChanged<BranchExpiryEntry> onDelete,
    ValueChanged<List<BranchExpiryEntry>>? onDeleteUnits,
    required ValueChanged<BranchExpiryGroup> onReview,
    ValueChanged<List<BranchExpiryGroup>>? onReviewUnits,
    Set<String> selectedIds = const {},
    ValueChanged<List<String>>? onToggle,
    ValueChanged<BranchExpiryEntry>? onEditQuantity,
    ValueChanged<BranchExpiryEntry>? onEditExpiry,
  }) {
    _busy = busy;
    _readOnly = readOnly;
    _onEditQuantity = onEditQuantity;
    _onEditExpiry = onEditExpiry;
    _selectedIds = Set.of(selectedIds);
    _onToggle = onToggle;
    _onEdit = onEdit;
    _onDelete = onDelete;
    _onDeleteUnits = onDeleteUnits;
    _onReview = onReview;
    _onReviewUnits = onReviewUnits;
    _rows = [];
    _records.clear();
    final entries = groups.expand((g) => g.entries).toList();
    hasBatches = entries.any((e) => e.batch.isNotEmpty);
    final groupForId = {
      for (final group in groups)
        for (final entry in group.entries) entry.id: group,
    };
    final summaries = BranchExpiryUnitSummary.group(entries, products);
    for (final summary in summaries.expand(
      (summary) => summary.mainQuantity != null
          ? [summary]
          : summary.entries.map((e) => BranchExpiryUnitSummary([e], null)),
    )) {
      final entry = summary.first;
      final related = {
        for (final e in summary.entries)
          groupForId[e.id]!.key: groupForId[e.id]!,
      }.values.toList();
      final group =
          related.where((g) => g.duplicate && !g.reviewed).firstOrNull ??
          related.where((g) => g.duplicate).firstOrNull ??
          related.first;
      final unit = summary.mainQuantity == null
          ? entry.unit
          : summary.product!.unit;
      final row = DataGridRow(
        cells: [
          DataGridCell<bool>(
            columnName: 'selected',
            value: summary.entries.every((e) => selectedIds.contains(e.id)),
          ),
          DataGridCell<String>(columnName: 'code', value: entry.itemCode),
          DataGridCell<DateTime>(columnName: 'expiry', value: entry.expiry),
          if (hasBatches)
            DataGridCell<String>(columnName: 'batch', value: entry.batch),
          DataGridCell<String>(
            columnName: 'status',
            value: !group.duplicate
                ? 'Unique'
                : group.reviewed
                ? 'Reviewed duplicate'
                : '${group.entries.length} repeated entries',
          ),
          DataGridCell<String>(columnName: 'name', value: entry.itemName),
          DataGridCell<String>(columnName: 'unit', value: unit),
          DataGridCell<String>(columnName: 'project', value: entry.projectName),
          DataGridCell<num>(
            columnName: 'quantity',
            value: summary.mainQuantity ?? entry.quantity,
          ),
          if (!readOnly)
            const DataGridCell<String>(columnName: 'actions', value: ''),
        ],
      );
      _rows.add(row);
      _records[row] = (group, summary, related);
    }
    notifyListeners();
  }

  @override
  bool onCellBeginEdit(
    DataGridRow dataGridRow,
    RowColumnIndex rowColumnIndex,
    GridColumn column,
  ) {
    if (!_busy && !_readOnly) {
      final entry = entryFor(dataGridRow);
      switch (column.columnName) {
        case 'quantity':
          _onEditQuantity?.call(entry);
        case 'expiry':
          _onEditExpiry?.call(entry);
      }
    }
    // The dialog owns editing and saving, so the grid keeps its display cell.
    return false;
  }

  @override
  Future<void> performSorting(List<DataGridRow> rows) {
    if (filterConditions.isNotEmpty && rows.isNotEmpty) {
      final matchingGroups = rows
          .expand((r) => _records[r]!.$3.map((g) => g.key))
          .toSet();
      final present = rows.toSet();
      final related = _rows
          .where(
            (r) =>
                _records[r]!.$3.any((g) => matchingGroups.contains(g.key)) &&
                !present.contains(r),
          )
          .toList();
      rows.addAll(related);
    }
    final sorting = super.performSorting(rows);
    // Preserve duplicate priority and adjacency even when sorting by project,
    // quantity or barcode. Each group's entries still retain their real values.
    final grouped = <String, List<DataGridRow>>{};
    for (final row in rows) {
      grouped.putIfAbsent(_records[row]!.$1.key, () => []).add(row);
    }
    final result = <DataGridRow>[];
    for (var rank = 0; rank < 3; rank++) {
      for (final groupRows in grouped.values) {
        final group = _records[groupRows.first]!.$1;
        if ((group.duplicate ? (group.reviewed ? 1 : 0) : 2) == rank) {
          result.addAll(groupRows);
        }
      }
    }
    rows
      ..clear()
      ..addAll(result);
    return sorting;
  }

  @override
  DataGridRowAdapter buildRow(DataGridRow row) {
    final (group, summary, related) = _records[row]!;
    final entry = summary.first;
    final unit = summary.mainQuantity == null
        ? entry.unit
        : summary.product!.unit;
    final ids = summary.entries.map((e) => e.id).toList();
    final selected = ids.where(_selectedIds.contains).length;
    final duplicate = group.duplicate && !group.reviewed;
    return DataGridRowAdapter(
      color: selected > 0 ? const Color(0xFFF0F9FF) : Colors.white,
      cells: [
        for (final cell in row.getCells())
          if (cell.columnName == 'selected')
            Center(
              child: Checkbox(
                key: ValueKey('expiry-select-${entry.id}'),
                tristate: true,
                value: selected == 0
                    ? false
                    : selected == ids.length
                    ? true
                    : null,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(4),
                ),
                side: const BorderSide(color: ExpiryDashboard.ink, width: 1.5),
                activeColor: ExpiryDashboard.blue,
                onChanged: _busy || _onToggle == null
                    ? null
                    : (_) => _onToggle!(ids),
              ),
            )
          else if (cell.columnName == 'actions')
            Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                IconButton(
                  tooltip: 'Edit entry',
                  onPressed: _busy ? null : () => _onEdit(entry),
                  icon: const Icon(
                    Icons.edit_outlined,
                    size: 18,
                    color: ExpiryDashboard.blue,
                  ),
                ),
                IconButton(
                  tooltip: 'Delete entry',
                  onPressed: _busy
                      ? null
                      : () {
                          if (summary.entries.length > 1 &&
                              _onDeleteUnits != null) {
                            _onDeleteUnits!(summary.entries);
                          } else {
                            _onDelete(entry);
                          }
                        },
                  icon: const Icon(
                    Icons.delete_outline,
                    size: 18,
                    color: Color(0xFFB94D53),
                  ),
                ),
              ],
            )
          else if (cell.columnName == 'status' && group.duplicate)
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton(
                onPressed: _busy ? null : () => _review(row),
                style: TextButton.styleFrom(
                  padding: const EdgeInsets.symmetric(horizontal: 12),
                  foregroundColor: duplicate
                      ? const Color(0xFFAA4D00)
                      : const Color(0xFF147B5D),
                ),
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 8,
                  ),
                  decoration: BoxDecoration(
                    color: duplicate
                        ? const Color(0xFFFFF2E1)
                        : const Color(0xFFE1F8EE),
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(
                        duplicate
                            ? Icons.copy_all_outlined
                            : Icons.check_circle_outline,
                        size: 18,
                        color: duplicate
                            ? const Color(0xFFFF970F)
                            : const Color(0xFF10B78B),
                      ),
                      const SizedBox(width: 7),
                      Flexible(
                        child: Text(
                          '${cell.value}',
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontFamily: 'Roboto',
                            fontSize: 13,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            )
          else if (cell.columnName == 'project')
            Align(
              alignment: Alignment.centerLeft,
              child: Tooltip(
                message: entry.projectName,
                child: TextButton(
                  onPressed: _busy ? null : () => _review(row),
                  child: Text(
                    '${related.expand((g) => g.entries).map((e) => e.sessionId).toSet().length} project(s)',
                    style: const TextStyle(
                      fontFamily: 'Roboto',
                      color: ExpiryDashboard.blue,
                      fontSize: 15,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
              ),
            )
          else
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 18),
              alignment: cell.columnName == 'quantity'
                  ? Alignment.centerRight
                  : Alignment.centerLeft,
              child: Tooltip(
                message:
                    !_readOnly &&
                        (cell.columnName == 'expiry' && _onEditExpiry != null ||
                            cell.columnName == 'quantity' &&
                                _onEditQuantity != null)
                    ? cell.columnName == 'quantity'
                          ? '${summary.quantities.entries.map((e) => '${ExpiryStyle.qty(e.value)} ${e.key}').join(' + ')} = ${_text(cell)} $unit · Double-click to edit'
                          : '${_text(cell)} · Double-click to edit'
                    : _text(cell),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (cell.columnName == 'expiry') ...[
                      const Icon(
                        Icons.calendar_today_outlined,
                        size: 19,
                        color: ExpiryDashboard.ink,
                      ),
                      const SizedBox(width: 10),
                    ],
                    Flexible(
                      child: Text(
                        cell.columnName == 'quantity'
                            ? '${_text(cell)} $unit'
                            : _text(cell),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontFamily: 'Roboto',
                          color: cell.columnName == 'status'
                              ? ExpiryDashboard.muted
                              : ExpiryDashboard.ink,
                          fontSize: 15,
                          fontWeight:
                              cell.columnName == 'quantity' ||
                                  cell.columnName == 'name'
                              ? FontWeight.w700
                              : FontWeight.w500,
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

  String _text(DataGridCell cell) => cell.value is DateTime
      ? DateFormat('MMM yyyy').format(cell.value as DateTime)
      : cell.value is num && cell.columnName == 'quantity'
      ? ExpiryStyle.qty(cell.value as num)
      : '${cell.value}';
}
