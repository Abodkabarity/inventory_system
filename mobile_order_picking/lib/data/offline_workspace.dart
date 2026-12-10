import 'dart:convert';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:uuid/uuid.dart';
import '../core/scan_utils.dart';
import '../domain/batch_pick.dart';
import '../domain/entities.dart';

/// One durable account/device workspace. All mutations persist before UI success.
class OfflineWorkspace {
  final String key;
  Map<String, dynamic> data;
  OfflineWorkspace(this.key, this.data);
  static Map<String, dynamic> encode(BatchPick l) => {
    'update_uploaded': l.pendingUpdate,
    'id': l.id,
    'item_code': l.itemCode,
    'revision': l.revision,
    'status': l.status,
    'qty': l.qty,
    'expected_qty': l.expectedQty,
    'scanned_barcode': l.scannedBarcode,
    'not_found': l.notFound,
    'barcode_unreadable': l.barcodeUnreadable,
    'prepared_by': l.preparedBy,
    'handled_at': l.handledAt?.toIso8601String(),
    'allocations': [
      for (final b in l.allocations) {'batch_no': b.batchNo, 'qty': b.qty},
    ],
  };
  static Future<OfflineWorkspace?> load(String key) async {
    final p = await SharedPreferences.getInstance();
    await p.reload();
    final s = p.getString(key);
    return s == null
        ? null
        : OfflineWorkspace(
            key,
            Map<String, dynamic>.from(jsonDecode(s) as Map),
          );
  }

  Map<String, BatchPick> get lines => {
    for (final x in data['lines'] as List)
      x['item_code'] as String: BatchPick.fromJson(
        Map<String, dynamic>.from(x as Map),
      ),
  };
  BatchPick budget(String code) {
    final base = Map<String, dynamic>.from((data['base'] as Map)[code] as Map);
    final limits = (data['budgets'] as Map?)?[code] as Map?;
    return BatchPick.fromJson(
      limits == null
          ? base
          : {
              ...base,
              'qty': limits['qty'],
              'allocations': limits['allocations'],
            },
    );
  }

  Future<void> persist(Map<String, dynamic> next) async {
    final p = await SharedPreferences.getInstance();
    if (!await p.setString(key, jsonEncode(next))) {
      throw StateError(
        'Could not save on this device. Do not continue until storage is available.',
      );
    }
    data = next;
  }

  bool _busy = false;
  Future<Map<String, dynamic>> freezeExit() async {
    if (_busy) throw StateError('Wait for the current save before leaving.');
    _busy = true;
    try {
      if (data['leave_pending'] != null) {
        return Map<String, dynamic>.from(data['leave_pending'] as Map);
      }
      final request = {
        'id': const Uuid().v4(),
        'keep':
            data['pending'] != null ||
            (data['dirty'] as Map).isNotEmpty ||
            lines.values.any(
              (l) => l.handledAt != null || l.confirmed || l.uploaded,
            ),
      };
      await persist({...data, 'leave_pending': request});
      return request;
    } finally {
      _busy = false;
    }
  }

  Future<BatchWorkspace> act(
    String action,
    MobileOrderItem item,
    num? qty,
    String? barcode,
    bool returned,
  ) async {
    if (_busy) throw StateError('Wait for the previous save.');
    _busy = true;
    try {
      if (data['pending'] != null ||
          data['edit_open_pending'] != null ||
          (data['leave_pending'] != null &&
              (data['leave_pending'] as Map)['keep'] != true) ||
          data['closed'] == true ||
          data['blocked'] == true) {
        throw StateError(
          'Check synchronization status before changing this workspace.',
        );
      }
      final l = lines[item.itemCode];
      if (l == null) {
        throw StateError(
          'This product was not downloaded for offline preparation.',
        );
      }
      if (action == 'scan_reserve' &&
          !scanMatches(
            scanned: barcode ?? '',
            itemCode: item.itemCode,
            barcode: item.barcode,
            validBarcodes: item.validBarcodes,
          )) {
        throw StateError('Barcode does not match this product.');
      }
      if (action == 'view' || action == 'scan_reserve') {
        if (action == 'scan_reserve' && (l.notFound || l.barcodeUnreadable)) {
          final original = encode(budget(item.itemCode));
          return view(
            BatchPick.fromJson({
              ...original,
              'status': 'reserved',
              'not_found': false,
              'barcode_unreadable': false,
            }),
          );
        }
        return view(l);
      }
      if (l.status == 'reconciled' && l.qty > 0) {
        throw StateError(
          'A settled Transfer cannot be edited. Ask Store to review it.',
        );
      }
      if (!{
        'confirm_pick',
        'amend_pick',
        'not_found',
        'barcode_unreadable',
      }.contains(action)) {
        throw StateError('This action requires Store review while offline.');
      }
      final base = budget(item.itemCode);
      final amount = action == 'not_found' || action == 'barcode_unreadable'
          ? 0
          : qty;
      if (amount == null ||
          !amount.isFinite ||
          amount < 0 ||
          amount > base.qty ||
          (amount == 0 &&
              !{'not_found', 'barcode_unreadable'}.contains(action))) {
        throw StateError(
          'Enter Qty within the downloaded batch reservation (${base.qty}).',
        );
      }
      if (l.confirmed &&
          amount == l.qty &&
          l.notFound == (action == 'not_found') &&
          l.barcodeUnreadable == (action == 'barcode_unreadable')) {
        return view(l);
      }
      var remaining = amount;
      final next = encode(l)
        ..addAll({
          'status': 'confirmed',
          'update_uploaded': l.uploaded || l.pendingUpdate,
          'prepared_by': l.preparedBy.isNotEmpty
              ? l.preparedBy
              : (data['lease'] as Map?)?['picker_name'] ?? '',
          'qty': amount,
          'revision': l.revision + 1,
          'not_found': action == 'not_found',
          'barcode_unreadable': action == 'barcode_unreadable',
          'scanned_barcode': barcode ?? '',
          'handled_at': DateTime.now().toUtc().toIso8601String(),
          'allocations': [
            for (final b in base.allocations)
              if (remaining > 0)
                {
                  'batch_no': b.batchNo,
                  'qty': take(b.qty, () => remaining, (n) => remaining = n),
                },
          ],
        });
      final rows = {
        ...lines.map((k, v) => MapEntry(k, encode(v))),
        item.itemCode: next,
      };
      final dirty = Map<String, dynamic>.from(data['dirty'] as Map? ?? {})
        ..[item.itemCode] = {
          'item_code': item.itemCode,
          'revision': ((data['base'] as Map)[item.itemCode] as Map)['revision'],
          'qty': amount,
          'barcode': barcode ?? '',
          'outcome': amount > 0 ? 'prepared' : action,
          'returned': returned,
          if (l.uploaded ||
              ((data['dirty'] as Map?)?[item.itemCode]
                      as Map?)?['update_uploaded'] ==
                  true)
            'update_uploaded': true,
        };
      // The downloaded batch budget remains separate from the actual picked Qty.
      await persist({...data, 'lines': rows.values.toList(), 'dirty': dirty});
      return view(BatchPick.fromJson(next));
    } finally {
      _busy = false;
    }
  }

  num take(num available, num Function() get, void Function(num) set) {
    final n = available < get() ? available : get();
    set(get() - n);
    return n;
  }

  BatchWorkspace view(BatchPick l) => BatchWorkspace(
    revision: l.revision,
    busy: false,
    heldBy: '',
    reportDate: '${data['report_date'] ?? ''}',
    line: l,
    stock: const [],
  );
  Future<Map<String, dynamic>> freeze() async {
    if (data['pending'] != null) {
      return Map<String, dynamic>.from(data['pending'] as Map);
    }
    final request = {
      'id': const Uuid().v4(),
      'rows': (data['dirty'] as Map? ?? {}).values.toList(),
    };
    await persist({...data, 'pending': request});
    return request;
  }
}
