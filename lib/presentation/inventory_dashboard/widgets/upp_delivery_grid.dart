import 'package:flutter/material.dart';
import 'package:syncfusion_flutter_datagrid/datagrid.dart';
import '../../../core/utils/store_branch_identity_registry.dart';
import '../../../domain/entities/upp_delivery_note.dart';

class UppDeliveryGridSource extends DataGridSource {
  List<DataGridRow> _rows = [];
  final _identity = <DataGridRow, UppDeliveryNote>{},
      _position = <DataGridRow, int>{};
  List<UppDeliveryNote> get visibleRows =>
      effectiveRows.map((row) => _identity[row]!).toList(growable: false);
  @override
  List<DataGridRow> get rows => _rows;
  void update(List<UppDeliveryNote> records) {
    _identity.clear();
    _position.clear();
    _rows = [
      for (final row in records)
        DataGridRow(
          cells: [
            for (final f in uppDeliveryFields)
              DataGridCell<dynamic>(
                columnName: f.key,
                value: f.key == 'qty'
                    ? num.tryParse(row.text(f.key))
                    : f.key == 'warehouse'
                    ? StoreBranchIdentityRegistry.displayName(row.text(f.key))
                    : row.values[f.key],
              ),
          ],
        ),
    ];
    for (var i = 0; i < _rows.length; i++) {
      _identity[_rows[i]] = records[i];
      _position[_rows[i]] = i;
    }
    notifyListeners();
  }

  @override
  DataGridRowAdapter buildRow(DataGridRow row) {
    final record = _identity[row]!;
    return DataGridRowAdapter(
      color: _position[row]!.isEven ? Colors.white : const Color(0xFFFCF8F5),
      cells: [
        for (final f in uppDeliveryFields)
          Container(
            alignment: f.key == 'qty'
                ? Alignment.centerRight
                : Alignment.centerLeft,
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
            child: Tooltip(
              message: f.key == 'warehouse'
                  ? StoreBranchIdentityRegistry.displayName(record.text(f.key))
                  : record.text(f.key),
              child: SelectableText(
                f.key == 'warehouse'
                    ? StoreBranchIdentityRegistry.displayName(
                        record.text(f.key),
                      )
                    : record.text(f.key),
                maxLines: 2,
                textAlign: f.key == 'qty' ? TextAlign.right : TextAlign.left,
                style: TextStyle(
                  fontSize: 12,
                  color: const Color(0xFF4D3A31),
                  fontWeight: f.key == 'dvn_no' || f.key == 'item_code'
                      ? FontWeight.w700
                      : FontWeight.w400,
                ),
              ),
            ),
          ),
      ],
    );
  }
}
