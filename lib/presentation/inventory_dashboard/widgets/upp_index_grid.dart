import 'package:flutter/material.dart';
import 'package:syncfusion_flutter_datagrid/datagrid.dart';

import '../../../domain/entities/upp_index.dart';

class UppIndexGridSource extends DataGridSource {
  final ValueChanged<UppIndexEntry> onAdd;
  List<DataGridRow> _rows = [];
  final _entries = <DataGridRow, UppIndexEntry>{};
  final _positions = <DataGridRow, int>{};

  UppIndexGridSource({required this.onAdd});

  List<UppIndexEntry> get visibleEntries =>
      effectiveRows.map((row) => _entries[row]!).toList(growable: false);

  void update(List<UppIndexEntry> entries) {
    _entries.clear();
    _positions.clear();
    _rows = [
      for (final entry in entries)
        DataGridRow(
          cells: [
            DataGridCell(columnName: 'item_code', value: entry.itemCode),
            DataGridCell(columnName: 'item_name', value: entry.itemName),
            DataGridCell(columnName: 'drug_code', value: entry.drugCode),
            DataGridCell(columnName: 'linked_codes', value: entry.linkedCodes),
            const DataGridCell<String>(columnName: 'action', value: ''),
          ],
        ),
    ];
    for (var i = 0; i < _rows.length; i++) {
      _entries[_rows[i]] = entries[i];
      _positions[_rows[i]] = i;
    }
    notifyListeners();
  }

  @override
  List<DataGridRow> get rows => _rows;

  @override
  DataGridRowAdapter buildRow(DataGridRow row) {
    final entry = _entries[row]!;
    return DataGridRowAdapter(
      color: _positions[row]!.isEven ? Colors.white : const Color(0xFFFAFCFD),
      cells: [
        for (final cell in row.getCells())
          Container(
            alignment: cell.columnName == 'linked_codes'
                ? Alignment.center
                : Alignment.centerLeft,
            padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 8),
            child: switch (cell.columnName) {
              'action' => Tooltip(
                message: 'Link another Drug Code to ${entry.itemCode}',
                child: IconButton(
                  icon: const Icon(Icons.add_link_rounded, size: 20),
                  color: const Color(0xFF147D79),
                  onPressed: () => onAdd(entry),
                ),
              ),
              'linked_codes' => Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 5,
                ),
                decoration: BoxDecoration(
                  color: entry.linkedCodes > 1
                      ? const Color(0xFFE3F3EF)
                      : const Color(0xFFF0F3F7),
                  borderRadius: BorderRadius.circular(7),
                ),
                child: Text(
                  '${entry.linkedCodes}',
                  style: TextStyle(
                    fontWeight: FontWeight.w700,
                    fontSize: 12,
                    color: entry.linkedCodes > 1
                        ? const Color(0xFF147D79)
                        : const Color(0xFF64748B),
                  ),
                ),
              ),
              _ => Tooltip(
                message: cell.value.toString(),
                child: SelectableText(
                  cell.value.toString(),
                  maxLines: 1,
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: cell.columnName == 'item_code'
                        ? FontWeight.w700
                        : FontWeight.w500,
                    color: cell.columnName == 'drug_code'
                        ? const Color(0xFF147D79)
                        : const Color(0xFF203448),
                  ),
                ),
              ),
            },
          ),
      ],
    );
  }
}
