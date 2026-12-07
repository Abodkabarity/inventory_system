import 'package:flutter/material.dart';
import 'package:flutter/foundation.dart';
import 'package:intl/intl.dart' show NumberFormat;
import 'package:syncfusion_flutter_datagrid/datagrid.dart';
import '../../../domain/entities/upp_tibah_refill.dart';

Color tibahRefillHeaderColor(String key) => switch (key) {
  'item_code' || 'item_name' => const Color(0xFF34465F),
  'tibah_sales' ||
  'disbursements' ||
  'total_sales_qty' => const Color(0xFF2C6596),
  'tibah_mrn' ||
  'dvn_from_apg' ||
  'rafed_last_week' ||
  'total_mrn_qty' => const Color(0xFF217977),
  'total_pending_supply' || 'actual_pending_qty' => const Color(0xFFA06129),
  'total_value' => const Color(0xFF8C6A34),
  'shortage_qty' => const Color(0xFFA34B58),
  'supply_from_apg_pct' ||
  'tibah_sales_vs_apg' ||
  'fulfillment_pct' => const Color(0xFF555C9D),
  'upp_scope' ||
  'included_thiqa' ||
  'included_basic' => const Color(0xFF854F78),
  _ => const Color(0xFF68549B),
};

/// Paint full header cells, including the grid's native sort/filter controls.
/// The header row itself is transparent. Scrolling repaints only this surface;
/// native cell layout, resizing, frozen columns and hit testing stay with the grid.
class TibahRefillHeaderBands extends CustomPainter {
  final ScrollController scroll;
  final List<({Color color, double width})> bands;
  final int frozenColumns;
  final TextDirection direction;
  TibahRefillHeaderBands({
    required this.scroll,
    required this.bands,
    required this.frozenColumns,
    required this.direction,
  }) : super(repaint: scroll);

  @override
  void paint(Canvas canvas, Size size) {
    canvas.save();
    canvas.clipRect(Offset.zero & size);
    if (direction == TextDirection.rtl) {
      canvas.translate(size.width, 0);
      canvas.scale(-1, 1);
    }
    final frozenWidth = bands
        .take(frozenColumns)
        .fold(0.0, (n, b) => n + b.width);
    void cell(double x, ({Color color, double width}) band) {
      final rect = Rect.fromLTWH(x, 0, band.width, size.height);
      canvas.drawRect(
        rect,
        Paint()
          ..shader = LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [band.color, Color.lerp(band.color, Colors.black, .09)!],
          ).createShader(rect),
      );
      canvas.drawRect(
        Rect.fromLTWH(x, size.height - 3, band.width, 3),
        Paint()..color = Color.lerp(band.color, Colors.white, .32)!,
      );
    }

    canvas.drawRect(
      Offset.zero & size,
      Paint()..color = const Color(0xFF34465F),
    );
    canvas.save();
    canvas.clipRect(Rect.fromLTRB(frozenWidth, 0, size.width, size.height));
    var x = frozenWidth - (scroll.hasClients ? scroll.offset : 0);
    for (final band in bands.skip(frozenColumns)) {
      cell(x, band);
      x += band.width;
    }
    canvas.restore();
    x = 0;
    for (final band in bands.take(frozenColumns)) {
      cell(x, band);
      x += band.width;
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(TibahRefillHeaderBands old) =>
      old.scroll != scroll ||
      old.frozenColumns != frozenColumns ||
      old.direction != direction ||
      !listEquals(old.bands, bands);
}

String displayTibahRefillValue(TibahRefillRow row, RefillField field) {
  final raw = row.text(field.key);
  if (raw.isEmpty) return row.problem(field.key) != null ? '—' : '';
  if (field.kind == RefillFieldKind.text) return raw;
  final value = num.tryParse(raw);
  if (value == null) return raw;
  return switch (field.kind) {
    RefillFieldKind.percent => NumberFormat('0.00%', 'en').format(value),
    RefillFieldKind.money => NumberFormat('#,##0.00', 'en').format(value),
    _ => NumberFormat('#,##0.####', 'en').format(value),
  };
}

class TibahRefillGridSource extends DataGridSource {
  final void Function(TibahRefillRow)? onDetails;
  TibahRefillGridSource({this.onDetails});
  List<DataGridRow> _rows = [];
  final _identity = <DataGridRow, TibahRefillRow>{},
      _positions = <DataGridRow, int>{};
  List<TibahRefillRow> get visibleRows =>
      effectiveRows.map((row) => _identity[row]!).toList(growable: false);
  @override
  List<DataGridRow> get rows => _rows;
  void update(List<TibahRefillRow> records) {
    _identity.clear();
    _positions.clear();
    _rows = [
      for (final row in records)
        DataGridRow(
          cells: [
            for (final field in tibahRefillFields)
              DataGridCell<dynamic>(
                columnName: field.key,
                value: field.kind == RefillFieldKind.text
                    ? row.values[field.key]
                    : num.tryParse(row.text(field.key)),
              ),
          ],
        ),
    ];
    for (var i = 0; i < _rows.length; i++) {
      _identity[_rows[i]] = records[i];
      _positions[_rows[i]] = i;
    }
    notifyListeners();
  }

  @override
  DataGridRowAdapter buildRow(DataGridRow row) {
    final record = _identity[row]!;
    return DataGridRowAdapter(
      color: _positions[row]!.isEven ? Colors.white : const Color(0xFFF7F9F2),
      cells: [
        for (final field in tibahRefillFields)
          Container(
            alignment: field.kind == RefillFieldKind.text
                ? Alignment.centerLeft
                : Alignment.centerRight,
            padding: EdgeInsets.symmetric(
              horizontal: field.key == 'item_code' ? 8 : 12,
              vertical: 7,
            ),
            child: field.key == 'item_code'
                ? Row(
                    children: [
                      Expanded(
                        child: SelectableText(
                          record.code,
                          style: const TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w700,
                            color: Color(0xFF344C28),
                          ),
                        ),
                      ),
                      IconButton(
                        tooltip: 'View calculation',
                        visualDensity: VisualDensity.compact,
                        padding: const EdgeInsets.all(3),
                        constraints: const BoxConstraints.tightFor(
                          width: 27,
                          height: 30,
                        ),
                        onPressed: () => onDetails?.call(record),
                        icon: const Icon(
                          Icons.info_outline,
                          size: 17,
                          color: Colors.black,
                        ),
                      ),
                    ],
                  )
                : Tooltip(
                    message:
                        record.problem(field.key) ?? record.text(field.key),
                    child: SelectableText(
                      displayTibahRefillValue(record, field),
                      maxLines: 2,
                      textAlign: field.kind == RefillFieldKind.text
                          ? TextAlign.left
                          : TextAlign.right,
                      style: TextStyle(
                        fontSize: 12,
                        color: record.problem(field.key) != null
                            ? const Color(0xFF8A7755)
                            : field.key.startsWith('actual_pending_qty')
                            ? const Color(0xFF476B2D)
                            : num.tryParse(
                                    record.text(field.key),
                                  )?.isNegative ==
                                  true
                            ? const Color(0xFFB35C40)
                            : const Color(0xFF344633),
                        fontWeight: field.key.startsWith('actual_pending_qty')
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
