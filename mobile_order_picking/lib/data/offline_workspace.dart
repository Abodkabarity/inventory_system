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
    'missing_batches': [
      for (final b in l.missingBatches) {'batch_no': b.batchNo, 'qty': b.qty},
    ],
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
  Future<void> archiveForReview(String account) async {
    if (_busy) throw StateError('Wait for the current save, then retry.');
    _busy = true;
    try {
      final prefs = await SharedPreferences.getInstance();
      final lease = data['lease'] as Map;
      final claim = lease['claim_id'] as String;
      final archiveKey = 'offline_pick_archive_v1:$account:$claim';
      final stored = prefs.getString(key);
      if (stored != null &&
          ((jsonDecode(stored) as Map)['lease'] as Map)['claim_id'] != claim) {
        if (data['archived_to'] == archiveKey &&
            prefs.getString(archiveKey) != null) {
          return;
        }
        throw StateError(
          'This session changed. Keep saved work and contact Store.',
        );
      }
      // Fence editing even when archive storage fails; keep all original rows
      // and frozen request payloads, and retry persistence before any new claim.
      if (data['blocked'] != true) {
        data = {...data, 'blocked': true};
        await persist(data);
      }
      if (data['archived_to'] != archiveKey) {
        final evidence = jsonEncode({
          'source_key': key,
          'account': account,
          'archived_at': DateTime.now().toUtc().toIso8601String(),
          'reason': 'Device assignment ended',
          'workspace': data,
        });
        final existing = prefs.getString(archiveKey);
        // A persisted archive is immutable, including all frozen request IDs.
        if (existing == null) {
          if (!await prefs.setString(archiveKey, evidence) ||
              prefs.getString(archiveKey) != evidence) {
            throw StateError(
              'Could not save the review archive. Keep this device data and retry.',
            );
          }
        } else {
          final saved = jsonDecode(existing) as Map;
          if (saved['source_key'] != key ||
              saved['account'] != account ||
              jsonEncode(saved['workspace']) != jsonEncode(data)) {
            throw StateError(
              'The review archive needs recovery. Keep this device data and contact Store.',
            );
          }
        }
        await persist({...data, 'blocked': true, 'archived_to': archiveKey});
      } else if (prefs.getString(archiveKey) == null) {
        throw StateError(
          'The saved review archive is unavailable. Keep this device data and contact Store.',
        );
      }
      final active = 'offline_active:$account';
      if (prefs.getString(active) == key && !await prefs.remove(active)) {
        throw StateError(
          'The review archive is safe. Retry closing the old session.',
        );
      }
    } finally {
      _busy = false;
    }
  }

  Future<void> refreshBudgets(
    Future<Map<String, dynamic>> Function() read,
  ) async {
    if (_busy ||
        data['pending'] != null ||
        data['edit_open_pending'] != null ||
        data['leave_pending'] != null ||
        data['blocked'] == true ||
        data['closed'] == true ||
        data['completed'] == true) {
      return;
    }
    _busy = true;
    try {
      final fresh = await read();
      final rows = Map<String, dynamic>.from(data['base'] as Map);
      final local = {
        for (final row in data['lines'] as List)
          row['item_code'] as String: Map<String, dynamic>.from(row as Map),
      };
      final budgets = Map<String, dynamic>.from(data['budgets'] as Map? ?? {});
      final dirty = data['dirty'] as Map;
      for (final raw in fresh['lines'] as List) {
        final next = Map<String, dynamic>.from(raw as Map);
        final code = next['item_code'] as String;
        final old = rows[code] as Map?;
        final incoming = (fresh['budgets'] as Map?)?[code] as Map?;
        final wholeUpgrade =
            old != null &&
            fresh['batch_unit'] == 'whole_box_v1' &&
            budget(code).allocations.any((b) => b.qty != b.qty.truncate());
        final sameSavedOutcome =
            old != null &&
            old['status'] == next['status'] &&
            old['revision'] == next['revision'] &&
            old['qty'] == next['qty'] &&
            old['not_found'] == next['not_found'] &&
            old['barcode_unreadable'] == next['barcode_unreadable'];
        final untouched =
            old != null &&
            old['status'] == 'reserved' &&
            next['status'] == 'reserved' &&
            next['handled_at'] == null &&
            next['not_found'] != true &&
            next['barcode_unreadable'] != true;
        if (old == null ||
            incoming == null ||
            old['id'] != next['id'] ||
            (!untouched && !sameSavedOutcome) ||
            old['expected_qty'] != next['expected_qty'] ||
            (!wholeUpgrade && (incoming['qty'] as num) < budget(code).qty) ||
            (dirty.containsKey(code) && old['revision'] != next['revision'])) {
          continue;
        }
        final allocation = {
          for (final b in incoming['allocations'] as List)
            b['batch_no'] as String: b['qty'] as num,
        };
        if (!wholeUpgrade &&
            budget(
              code,
            ).allocations.any((b) => (allocation[b.batchNo] ?? 0) < b.qty)) {
          continue;
        }
        budgets[code] = incoming;
        rows[code] = next;
        if (!dirty.containsKey(code)) local[code] = next;
      }
      await persist({
        ...data,
        'batch_unit': fresh['batch_unit'] ?? data['batch_unit'],
        'base': rows,
        'budgets': budgets,
        'lines': local.values.toList(),
      });
    } finally {
      _busy = false;
    }
  }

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
    bool returned, {
    List<BatchAllocation>? missingBatches,
  }) async {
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
        if (action == 'scan_reserve' &&
            (l.notFound || l.barcodeUnreadable) &&
            l.qty == 0) {
          final original = encode(budget(item.itemCode));
          return view(
            BatchPick.fromJson({
              ...original,
              'missing_batches': [
                for (final b in l.missingBatches)
                  {'batch_no': b.batchNo, 'qty': b.qty},
              ],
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
      final amount = action == 'not_found'
          ? 0
          : action == 'barcode_unreadable'
          ? (qty ?? 0)
          : qty;
      if (amount == null ||
          !amount.isFinite ||
          amount < 0 ||
          amount != amount.truncate() ||
          amount > base.qty ||
          (amount == 0 &&
              !{'not_found', 'barcode_unreadable'}.contains(action))) {
        throw StateError(
          'Enter Qty within the downloaded batch reservation (${base.qty}).',
        );
      }
      final issues = missingBatches ?? l.missingBatches;
      final sameIssues =
          issues.length == l.missingBatches.length &&
          issues.every(l.missingBatches.contains);
      if (l.confirmed &&
          sameIssues &&
          amount == l.qty &&
          l.notFound == (action == 'not_found') &&
          l.barcodeUnreadable == (action == 'barcode_unreadable')) {
        return view(l);
      }
      var remaining = amount;
      final next = encode(l)
        ..addAll({
          'missing_batches': [
            for (final b in issues) {'batch_no': b.batchNo, 'qty': b.qty},
          ],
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
              if (remaining > 0 && b.qty >= 1)
                {
                  'batch_no': b.batchNo,
                  'qty': take(b.qty, () => remaining, (n) => remaining = n),
                },
          ],
        });
      if (remaining != 0) {
        throw StateError(
          'Not enough whole BOX capacity. Connect and refresh this section.',
        );
      }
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
          'outcome': action == 'barcode_unreadable'
              ? 'barcode_unreadable'
              : amount > 0
              ? 'prepared'
              : action,
          if (missingBatches != null || l.missingBatches.isNotEmpty)
            'missing_batches': [
              for (final b in issues) {'batch_no': b.batchNo, 'qty': b.qty},
            ],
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
    final whole = available.truncate();
    final n = whole < get() ? whole : get();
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
