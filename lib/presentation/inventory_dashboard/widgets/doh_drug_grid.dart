import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:syncfusion_flutter_datagrid/datagrid.dart';
import '../../../domain/entities/doh_drug.dart';

class DohDrugGridSource extends DataGridSource {
  List<DataGridRow> _rows = [];
  final _identity = <DataGridRow, DohDrug>{};
  final _positions = <DataGridRow, int>{};
  List<DohDrug> get visibleRows =>
      effectiveRows.map((row) => _identity[row]!).toList(growable: false);

  void update(List<DohDrug> drugs) {
    _identity.clear();
    _positions.clear();
    _rows = [
      for (final drug in drugs)
        DataGridRow(
          cells: [
            for (final field in dohDrugFields)
              DataGridCell<dynamic>(
                columnName: field.key,
                value: field.kind == DohDrugFieldKind.number
                    ? num.tryParse(drug.text(field.key))
                    : drug.values[field.key],
              ),
          ],
        ),
    ];
    for (var i = 0; i < _rows.length; i++) {
      _identity[_rows[i]] = drugs[i];
      _positions[_rows[i]] = i;
    }
    notifyListeners();
  }

  @override
  List<DataGridRow> get rows => _rows;
  @override
  DataGridRowAdapter buildRow(DataGridRow row) {
    final drug = _identity[row]!;
    return DataGridRowAdapter(
      color: _positions[row]!.isEven ? Colors.white : const Color(0xFFF6F9FE),
      cells: [
        for (final field in dohDrugFields)
          Container(
            alignment: field.kind == DohDrugFieldKind.number
                ? Alignment.centerRight
                : Alignment.centerLeft,
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
            child: field.key == 'status'
                ? _status(drug.text(field.key))
                : Tooltip(
                    message: drug.text(field.key),
                    child: SelectableText(
                      _display(drug.text(field.key), field.kind),
                      maxLines: 2,
                      style: TextStyle(
                        fontSize: 12,
                        color: const Color(0xFF233D62),
                        fontWeight: field.key == 'drug_code'
                            ? FontWeight.w700
                            : FontWeight.w400,
                      ),
                      textAlign: field.kind == DohDrugFieldKind.number
                          ? TextAlign.right
                          : TextAlign.left,
                    ),
                  ),
          ),
      ],
    );
  }

  String _display(String value, DohDrugFieldKind kind) {
    if (kind != DohDrugFieldKind.date || value.isEmpty) return value;
    final date = DateTime.tryParse(value);
    return date == null ? value : DateFormat('dd/MM/yyyy').format(date);
  }

  Widget _status(String status) {
    final color = switch (status.toLowerCase()) {
      'active' => const Color(0xFF16805D),
      'grace' => const Color(0xFFA66B15),
      'deleted' => const Color(0xFFBE384E),
      _ => const Color(0xFF64748B),
    };
    return Align(
      alignment: Alignment.centerLeft,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
        decoration: BoxDecoration(
          color: color.withValues(alpha: .10),
          borderRadius: BorderRadius.circular(7),
        ),
        child: Text(
          status,
          style: TextStyle(
            fontWeight: FontWeight.w700,
            fontSize: 11,
            color: color,
          ),
        ),
      ),
    );
  }
}
