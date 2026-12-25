import 'dart:async';

import 'package:supabase_flutter/supabase_flutter.dart';

import '../../../core/config/additional_order_limit.dart';
import 'order_submission_remote_ds.dart';

class OrdersRemoteDs {
  final SupabaseClient client;
  OrdersRemoteDs(this.client);
  late final submission = OrderSubmissionRemoteDs(client);
  bool _additionalRequestRpcSupportsPrintMetadata = true;

  Future<String?> fetchAdditionalClosure() async =>
      await client.rpc('get_branch_additional_closure') as String?;

  Future<int> countOrders({
    required String runDate,
    required String branchName,
  }) async {
    var query = client
        .from('daily_order')
        .select('item_code')
        .eq('run_date', runDate);

    if (branchName != '__ALL__') {
      query = query.eq('branch', branchName);
    }

    final response = await query.limit(1).count(CountOption.exact);
    return response.count;
  }

  // ==========================
  // Fetch ALL rows for a branch (batched + progress)
  // - Keyset pagination to avoid OFFSET timeouts
  // - Retry on Postgres timeout (57014)
  // ==========================
  Future<List<Map<String, dynamic>>> fetchOrdersAll({
    required String runDate,
    required String branchName,
    int batchSize = 500,
    void Function(int loaded)? onProgress,
  }) async {
    final out = <Map<String, dynamic>>[];

    const cols = '''
  run_date, branch, item_code, item_name,
  goods_received_last_7_days,
  branch_stock, mismatch_stock, store_stock, pending_stock_received,
  extra_qty_more_than_month, max_adjustment_30d, demand_for_30_days,
  reorder_point_min, reorder_max, reorder_qty_num, reorder_qty,
  final_reorder_qty_store_stock_gt_0, date_of_last_qty_received_in_branch,
  qty_30_days_from_last_45d,
  total_sold_qty_cash_last_90,
total_sold_qty_online_last_90,
total_sold_qty_insurance_last_90,
total_sales_last_90_days,
  branch_formulary, assortment_qty_base_stock, assortment_by, reason, assortment_start, assortment_end,
  tma_qty, tma_start, tma_end,
  item_purchase_type, sales_orientation, category, sub_category, company, supplier, indication, active_ingredient,
  pack_size, concentration, product_type_form, retail_price, vat,
  is_upp,
  max_type,
  item_minimum_order_unit,
  barcode,
  total_reorder_today,
  store_item_classifications
  ''';

    String lastItemCode = '';

    while (true) {
      final list = await _retryOnTimeout<List<Map<String, dynamic>>>(() async {
        PostgrestFilterBuilder q = client
            .from('daily_order')
            .select(cols)
            .eq('run_date', runDate);

        if (branchName != '__ALL__') {
          q = q.eq('branch', branchName);
        }

        if (lastItemCode.isNotEmpty) {
          q = q.gt('item_code', lastItemCode);
        }

        final res = await q
            .order('item_code', ascending: true)
            .limit(batchSize);

        return (res as List).cast<Map<String, dynamic>>();
      });

      if (list.isEmpty) break;

      out.addAll(list);
      onProgress?.call(out.length);

      lastItemCode = (list.last['item_code'] ?? '').toString().trim();
      if (lastItemCode.isEmpty) break;
    }

    return out;
  }

  // ==========================
  // Fetch product info in safe chunks
  // ==========================
  Future<List<Map<String, dynamic>>> fetchProductInfoBatch({
    required List<String> itemCodes,
  }) async {
    if (itemCodes.isEmpty) return [];

    const chunkSize = 300;
    final out = <Map<String, dynamic>>[];

    for (var i = 0; i < itemCodes.length; i += chunkSize) {
      final end = (i + chunkSize > itemCodes.length)
          ? itemCodes.length
          : i + chunkSize;
      final part = itemCodes.sublist(i, end);

      final list = await _retryOnTimeout<List<Map<String, dynamic>>>(() async {
        final res = await client
            .from('v_item_filters_for_orders')
            .select()
            .inFilter('item_code', part);

        return (res as List).cast<Map<String, dynamic>>();
      });

      out.addAll(list);
    }

    return out;
  }

  // ==========================
  // Generate branch order
  // ==========================
  Future<String> generateBranchOrder({
    required String runDate,
    required String branchName,
  }) async {
    final res = await client.rpc(
      'start_daily_order_job',
      params: {'p_batch_size': 2000, 'p_run_date': runDate},
    );
    return res.toString();
  }

  // ==========================
  // Existing All-branches job
  // ==========================
  Future<String> generateAllOrders({required String runDate}) async {
    final res = await client.rpc(
      'start_generate_orders_all_branches',
      params: {'order_date': runDate},
    );
    return res.toString();
  }

  Future<Map<String, dynamic>> stepGenerateAllOrders({
    required String jobId,
    int chunkSize = 10,
  }) async {
    final res = await client.rpc(
      'step_generate_orders_all_branches',
      params: {'p_job_id': jobId, 'p_chunk_size': chunkSize},
    );
    return (res as Map).cast<String, dynamic>();
  }

  Future<Map<String, dynamic>?> fetchJob({required String jobId}) async {
    final res = await client
        .from('inventory_generate_jobs')
        .select()
        .eq('job_id', jobId)
        .maybeSingle();

    return res == null ? null : (res as Map).cast<String, dynamic>();
  }

  // ==========================
  // NEW: Fetch branch zone from branches table
  // ==========================
  Future<Map<String, dynamic>> fetchBranchInfo({
    required String branchName,
  }) async {
    final branch = await client
        .from('branches')
        .select('''
  zone,
  submit_start_hour,
  submit_end_hour,
  max_adj_limit,
  order_increase_limit,
  order_edit_limit,
  additional_order_limit
  ''')
        .eq('branch_name', branchName)
        .single();

    final usage = await client
        .from('vw_max_adj_usage')
        .select('''
  used_slots,
  remaining_slots,
  next_available_date,
  days_until_next_slot
  ''')
        .eq('branch_name', branchName)
        .single();

    return {...branch, ...usage};
  }

  // ==========================
  // NEW: Upsert order edits (changed items only)
  // ==========================
  Future<void> upsertOrderEdits({
    required String runDate,
    required String zone,
    required String branchName,
    required List<Map<String, dynamic>> rows,
  }) async {
    if (rows.isEmpty) return;

    const chunkSize = 500;

    for (var i = 0; i < rows.length; i += chunkSize) {
      final end = (i + chunkSize > rows.length) ? rows.length : i + chunkSize;
      final part = rows.sublist(i, end);

      await _retryOnTimeout<void>(() async {
        await client
            .from('order_edits')
            .upsert(part, onConflict: 'run_date,branch_name,item_code');
      });
    }
  }

  // ==========================
  // NEW: Submission status (draft/submitted)
  // ==========================
  Future<void> upsertSubmission({
    required String runDate,
    required String zone,
    required String branchName,
    required String status,
  }) async {
    await _retryOnTimeout<void>(() async {
      final payload = <String, dynamic>{
        'run_date': runDate,
        'zone': zone,
        'branch_name': branchName,
        'status': status,
        'submitted_at': status == 'submitted'
            ? DateTime.now().toIso8601String()
            : null,
        'updated_at': DateTime.now().toIso8601String(),
      };

      await client
          .from('order_submissions')
          .upsert(payload, onConflict: 'run_date,branch_name');
    });
  }

  Future<String> fetchSubmissionStatus({
    required String runDate,
    required String branchName,
  }) async {
    final row = await _retryOnTimeout<Map<String, dynamic>?>(() async {
      final res = await client
          .from('order_submissions')
          .select('status')
          .eq('run_date', runDate)
          .eq('branch_name', branchName)
          .maybeSingle();

      if (res == null) return null;
      return (res as Map).cast<String, dynamic>();
    });

    if (row == null) return 'draft';
    final s = (row['status'] ?? 'draft').toString().trim();
    return s.isEmpty ? 'draft' : s;
  }

  // ==========================
  // NEW: Additional requests (history insert)
  // ==========================
  Future<void> insertAdditionalRequests({
    required String runDate,
    required String zone,
    required String branchName,
    required List<Map<String, dynamic>> rows,
  }) async {
    if (rows.isEmpty) return;

    // Recheck server settings when sending, including previously saved drafts.
    // The database trigger also fences clients that loaded before a limit change.
    final branch = await client
        .from('branches')
        .select('additional_order_limit')
        .eq('branch_name', branchName)
        .single();
    if (AdditionalOrderLimit.isZero(branch['additional_order_limit'])) {
      throw const AdditionalOrderLimitException();
    }

    const chunkSize = 500;
    for (var i = 0; i < rows.length; i += chunkSize) {
      final end = (i + chunkSize > rows.length) ? rows.length : i + chunkSize;
      final part = rows.sublist(i, end);

      await _retryOnTimeout<void>(() async {
        for (final row in part) {
          await _createAdditionalRequest(row);
        }
        final ids = part
            .map((e) => e['draft_id'])
            .where((e) => e != null)
            .toList();

        if (ids.isNotEmpty) {
          await client
              .from('additional_request_drafts')
              .delete()
              .inFilter('id', ids);
        }
      });
    }
  }

  Future<void> _createAdditionalRequest(Map<String, dynamic> row) async {
    final legacyParams = {
      'p_request_group_id': row['request_group_id'],
      'p_run_date': row['run_date'],
      'p_zone': row['zone'],
      'p_branch_name': row['branch_name'],
      'p_item_code': row['item_code'],
      'p_item_name': row['item_name'],
      'p_request_qty': row['request_qty'],
      'p_reason': row['reason'],
      'p_branch_stock': row['branch_stock'],
      'p_store_stock': row['store_stock'],
      'p_sales_45d': row['sales_45d'],
      'p_final_reorder_qty': row['final_reorder_qty'],
      'p_item_purchase_type': row['item_purchase_type'],
      'p_max_type': row['max_type'],
      'p_contact_logistic': row['contact_logistic'],
    };

    final printParams = {
      ...legacyParams,
      'p_store_item_classifications': row['store_item_classifications'],
      'p_supplier': row['supplier'],
      'p_barcode': row['barcode'],
      'p_category': row['category'],
    };

    if (_additionalRequestRpcSupportsPrintMetadata) {
      try {
        await client.rpc('create_additional_request', params: printParams);
        return;
      } catch (error) {
        if (error is PostgrestException && error.code == 'PT423') rethrow;
        _additionalRequestRpcSupportsPrintMetadata = false;
      }
    }

    await client.rpc('create_additional_request', params: legacyParams);
    await _tryUpdateAdditionalPrintMetadata(row);
  }

  Future<void> _tryUpdateAdditionalPrintMetadata(
    Map<String, dynamic> row,
  ) async {
    try {
      await client
          .from('additional_requests')
          .update({
            'store_item_classifications': row['store_item_classifications'],
            'supplier': row['supplier'],
            'barcode': row['barcode'],
            'category': row['category'],
          })
          .eq('request_group_id', row['request_group_id'])
          .eq('branch_name', row['branch_name'])
          .eq('item_code', row['item_code']);
    } catch (_) {
      // The print metadata columns are optional until the DB migration is run.
    }
  }

  Future<Map<String, num>> fetchAdditionalRequestsForBranch({
    required String runDate,
    required String branchName,
  }) async {
    final list = await _retryOnTimeout<List<Map<String, dynamic>>>(() async {
      final res = await client
          .from('additional_requests')
          .select('item_code, request_qty')
          .eq('run_date', runDate)
          .eq('branch_name', branchName);

      return (res as List).cast<Map<String, dynamic>>();
    });

    final out = <String, num>{};
    for (final r in list) {
      final code = (r['item_code'] ?? '').toString().trim();
      if (code.isEmpty) continue;

      final v = r['request_qty'];
      num qty = 0;
      if (v is num) {
        qty = v;
      } else {
        qty = num.tryParse((v ?? '').toString().trim()) ?? 0;
      }

      out[code] = (out[code] ?? 0) + qty;
    }

    return out;
  }

  Future<Map<String, List<Map<String, dynamic>>>>
  fetchAdditionalRequestsHistoryForBranch({
    required String runDate,
    required String branchName,
  }) async {
    final list = await _retryOnTimeout<List<Map<String, dynamic>>>(() async {
      final res = await client
          .from('additional_requests')
          .select('item_code, request_qty, reason, created_at')
          .eq('run_date', runDate)
          .eq('branch_name', branchName)
          .order('created_at', ascending: false);

      return (res as List).cast<Map<String, dynamic>>();
    });

    final out = <String, List<Map<String, dynamic>>>{};

    for (final r in list) {
      final code = (r['item_code'] ?? '').toString().trim();
      if (code.isEmpty) continue;

      (out[code] ??= <Map<String, dynamic>>[]).add(r);
    }

    return out;
  }

  // ==========================
  // NEW: Tracking list for branch
  // ==========================
  Future<List<Map<String, dynamic>>> fetchAdditionalRequestsTrackingForBranch({
    String? runDate,
    required String branchName,
  }) async {
    const cols = '''
  id,
  item_code,
  item_name,
  request_qty,
  reason,
  status,
  fulfilled_qty,
  store_note,
  created_at,
  sent_to_store_at,
  done_at
  ''';

    final list = await _retryOnTimeout<List<Map<String, dynamic>>>(() async {
      PostgrestFilterBuilder query = client
          .from('additional_requests')
          .select(cols)
          .eq('branch_name', branchName);

      if (runDate != null) {
        query = query.eq('run_date', runDate);
      }

      final res = await query.order('created_at', ascending: false);

      return (res as List).cast<Map<String, dynamic>>();
    });

    return list;
  }

  // ==========================
  // Helpers
  // ==========================
  Future<T> _retryOnTimeout<T>(
    Future<T> Function() fn, {
    int maxAttempts = 3,
  }) async {
    Object? lastErr;

    for (var attempt = 1; attempt <= maxAttempts; attempt++) {
      try {
        return await fn();
      } catch (e) {
        lastErr = e;

        final isTimeout = _isStatementTimeout(e);
        if (!isTimeout || attempt == maxAttempts) rethrow;

        final waitMs = 200 + (attempt * attempt * 200);
        await Future.delayed(Duration(milliseconds: waitMs));
      }
    }

    throw lastErr ?? Exception('Unknown error');
  }

  bool _isStatementTimeout(Object e) {
    final s = e.toString();
    return s.contains('57014') ||
        s.contains('statement timeout') ||
        s.contains('canceling statement due to statement timeout');
  }

  Future<List<Map<String, dynamic>>> fetchBranchAllocationTasks({
    required String runDate,
    required String branchName,
  }) async {
    final outgoing = await client
        .from('branch_allocation_tasks')
        .select()
        .eq('from_branch', branchName)
        .isFilter('sender_batch_finished_at', null)
        .order('run_date', ascending: false)
        .order('sent_at', ascending: false);

    final incoming = await client
        .from('branch_allocation_tasks')
        .select()
        .eq('to_branch', branchName)
        .order('run_date', ascending: false)
        .order('sent_at', ascending: false);

    final byId = <String, Map<String, dynamic>>{};
    for (final row in List<Map<String, dynamic>>.from(outgoing)) {
      final id = (row['id'] ?? '').toString();
      if (id.isNotEmpty) byId[id] = row;
    }
    for (final row in List<Map<String, dynamic>>.from(incoming)) {
      final id = (row['id'] ?? '').toString();
      if (id.isNotEmpty) byId[id] = row;
    }

    return byId.values.toList();
  }

  Future<void> confirmBranchAllocationTasks({
    required List<String> ids,
    required Map<String, String> notesById,
  }) async {
    if (ids.isEmpty) return;

    final now = DateTime.now().toIso8601String();
    for (final id in ids) {
      await client
          .from('branch_allocation_tasks')
          .update({
            'sender_note': notesById[id] ?? '',
            'sender_status': 'confirmed',
            'sender_confirmed_at': now,
            'updated_at': now,
          })
          .eq('id', id);
    }
  }

  Future<void> saveBranchAllocationTask({
    required String id,
    required num qtySend,
    required String senderStatus,
    required String senderNote,
  }) async {
    final normalizedStatus = senderStatus.trim().toLowerCase();
    final isDone =
        normalizedStatus == 'confirmed' ||
        normalizedStatus == 'no_send' ||
        normalizedStatus == 'rejected' ||
        normalizedStatus == 'reject';
    final now = DateTime.now().toIso8601String();

    await client
        .from('branch_allocation_tasks')
        .update({
          'qty_send': qtySend,
          'sender_note': senderNote,
          'sender_status': normalizedStatus,
          'sender_confirmed_at': isDone ? now : null,
          'updated_at': now,
        })
        .eq('id', id);
  }

  Future<void> finishBranchAllocationBatch({
    required String runDate,
    required String branchName,
    required String batchId,
  }) async {
    final now = DateTime.now().toIso8601String();
    var q = client
        .from('branch_allocation_tasks')
        .update({'sender_batch_finished_at': now, 'updated_at': now})
        .eq('run_date', runDate)
        .eq('from_branch', branchName);

    if (batchId.trim().isNotEmpty) {
      q = q.eq('batch_id', batchId);
    }

    await q;
  }

  // ==========================
  // MISMATCH
  // ==========================

  Future<List<Map<String, dynamic>>> fetchMismatch({
    required String branch,
  }) async {
    final res = await client
        .from('stk_mismatch')
        .select()
        .eq('branch_name', branch)
        .order('created_at', ascending: false);
    return List<Map<String, dynamic>>.from(res);
  }

  Future<void> insertMismatch(Map<String, dynamic> data) async {
    final branch = data['branch_name'];
    final itemCode = data['item_code'];

    final system = (data['system_stock'] ?? 0) as num;
    final actual = (data['actual_stock'] ?? 0) as num;

    final diff = actual - system;

    final exists = await client
        .from('stk_mismatch')
        .select('id')
        .eq('branch_name', branch)
        .eq('item_code', itemCode)
        .maybeSingle();

    if (exists != null) {
      throw Exception('Item already exists for this branch');
    }

    final payload = {
      ...data,

      'diff': diff,

      'update_date': DateTime.now().toIso8601String().split('T')[0],
      'created_at': DateTime.now().toIso8601String(),
    };

    await client.from('stk_mismatch').insert(payload);
  }

  Future<void> updateMismatch({
    required String id,
    required num system,
    required num actual,
    required Map old,
  }) async {
    final diff = actual - system;

    await client
        .from('stk_mismatch')
        .update({'system_stock': system, 'actual_stock': actual, 'diff': diff})
        .eq('id', id);
  }

  Future<void> deleteMismatch(String id) async {
    await client.from('stk_mismatch').delete().eq('id', id);
  }

  /// 🔥 SEARCH PRODUCTS

  Future<List<Map<String, dynamic>>> searchItemsByCode(String query) async {
    final res = await client
        .from('v_item_filters_for_orders')
        .select('item_code,item_name')
        .ilike('item_code', '%$query%')
        .limit(20);

    return List<Map<String, dynamic>>.from(res);
  }

  Future<List<Map<String, dynamic>>> searchItemsByName(String query) async {
    final res = await client
        .from('v_item_filters_for_orders')
        .select('item_code,item_name')
        .ilike('item_name', '%$query%')
        .limit(20);

    return List<Map<String, dynamic>>.from(res);
  }

  Future<List<Map<String, dynamic>>> fetchMaxAdj({
    required String branch,
  }) async {
    final active = await client
        .from('max_adj')
        .select()
        .eq('branch_name', branch);

    final deleted = await client
        .from('max_adj_log')
        .select()
        .eq('branch_name', branch)
        .eq('action_type', 'deleted_by_branch');

    final now = DateTime.now();

    final deletedRows = deleted
        .where((e) {
          final d = DateTime.tryParse((e['update_date'] ?? '').toString());

          if (d == null) return false;

          return now.difference(d).inDays < 30;
        })
        .map((e) {
          final d = DateTime.parse(e['update_date'].toString());

          return {
            ...e,
            'status': 'removed',
            'days_left': 30 - now.difference(d).inDays,
          };
        })
        .toList();

    final activeRows = active.map((e) {
      return {...e, 'status': 'active'};
    }).toList();

    final all = [...activeRows, ...deletedRows];

    all.sort((a, b) {
      final da = DateTime.tryParse((a['update_date'] ?? '').toString());

      final db = DateTime.tryParse((b['update_date'] ?? '').toString());

      if (da == null || db == null) {
        return 0;
      }

      return db.compareTo(da);
    });

    return all;
  }

  Future<Set<String>> fetchMaxAdjZeroItemCodes({required String branch}) async {
    final rows = await client
        .from('max_adj')
        .select('item_code')
        .eq('branch_name', branch)
        .eq('max_adjustment_30d', 0);

    return rows
        .map((row) => (row['item_code'] ?? '').toString().trim())
        .where((code) => code.isNotEmpty)
        .toSet();
  }

  Future<void> insertMaxAdj(Map<String, dynamic> data) async {
    final branch = data['branch_name'];
    final itemCode = data['item_code'];

    final exists = await client
        .from('max_adj')
        .select('id')
        .eq('branch_name', branch)
        .eq('item_code', itemCode)
        .maybeSingle();

    if (exists != null) {
      throw Exception('Item already exists for this branch');
    }

    final payload = {
      ...data,

      'update_date': DateTime.now().toIso8601String().split('T')[0],
      'created_at': DateTime.now().toIso8601String(),
    };

    await client.from('max_adj').insert(payload);
  }

  Future<Map<String, dynamic>?> fetchMaxAdjForItem({
    required String branch,
    required String itemCode,
  }) async {
    final row = await client
        .from('max_adj')
        .select()
        .eq('branch_name', branch)
        .eq('item_code', itemCode)
        .maybeSingle();

    return row == null ? null : Map<String, dynamic>.from(row);
  }

  /// Archives the current values, then replaces the active adjustment.
  /// Keeping the same active row avoids a delete/insert gap while preserving
  /// the same history behavior used by the branch workspace.
  Future<void> replaceMaxAdj({
    required Map<String, dynamic> existing,
    required Map<String, dynamic> data,
  }) async {
    final id = existing['id'];
    if (id == null) {
      throw StateError('The existing Max adjustment has no id.');
    }

    final now = DateTime.now().toIso8601String();
    await client.from('max_adj_log').insert({
      'branch_name': existing['branch_name'],
      'item_code': existing['item_code'],
      'item_name': existing['item_name'],
      'current_demand_30d': existing['current_demand_30d'],
      'max_adjustment_30d': existing['max_adjustment_30d'],
      'qty': existing['qty'],
      'adjustment_type': existing['adjustment_type'],
      'reason': existing['reason'],
      'added_by': existing['added_by'],
      'update_date': existing['update_date'],
      'action_type': 'update_by_branch',
      'original_id': id,
      'moved_at': now,
    });

    await client
        .from('max_adj')
        .update({...data, 'update_date': now.split('T')[0], 'created_at': now})
        .eq('id', id);
  }

  Future<int> fetchItemReportCount() async {
    final res = await client.from('item_report').select('item_code');

    return (res as List).length;
  }

  Future<void> deleteMaxAdj(String id) async {
    final row = await client.from('max_adj').select().eq('id', id).single();

    await client.from('max_adj_log').insert({
      'branch_name': row['branch_name'],
      'item_code': row['item_code'],
      'item_name': row['item_name'],

      'current_demand_30d': row['current_demand_30d'],
      'max_adjustment_30d': row['max_adjustment_30d'],
      'qty': row['qty'],

      'adjustment_type': row['adjustment_type'],
      'reason': row['reason'],
      'added_by': row['added_by'],

      'update_date': DateTime.now().toIso8601String(),

      'action_type': 'deleted_by_branch',

      'original_id': row['id'],
      'moved_at': DateTime.now().toIso8601String(),
    });

    await client.from('max_adj').delete().eq('id', id);
  }

  Future<List<String>> fetchBranchOrderDays({
    required String branchName,
  }) async {
    final res = await client
        .from('branches')
        .select('order_days')
        .eq('branch_name', branchName)
        .maybeSingle();

    if (res == null) return [];

    final list = res['order_days'] as List<dynamic>? ?? [];

    return list.map((e) => e.toString()).toList();
  }

  Future<num> fetchItemDemand({
    required String branch,
    required String itemCode,
  }) async {
    final res = await client
        .from('daily_order')
        .select('demand_for_30_days')
        .eq('branch', branch)
        .eq('item_code', itemCode)
        .order('run_date', ascending: false)
        .limit(1)
        .maybeSingle();

    if (res == null) return 0;

    final v = res['demand_for_30_days'];
    if (v is num) return v;

    return num.tryParse((v ?? '').toString()) ?? 0;
  }

  /// ==========================
  /// MAX ADJ UPSERT FROM FINAL REORDER
  /// ==========================
  Future<void> upsertMaxAdjFromFinalReorder({
    required String branchName,
    required String itemCode,
    required String itemName,
    required num oldQty,
    required num newQty,
    required num currentDemand,
    required String reason,
  }) async {
    final now = DateTime.now().toIso8601String();

    /// Branch-selected max value. Old 2 -> new 0 must create max 0, not diff 2.
    final maxQty = newQty;

    /// do nothing if no decrease
    if (newQty >= oldQty) return;

    /// check if record already exists
    final existing = await client
        .from('max_adj')
        .select()
        .eq('branch_name', branchName)
        .eq('item_code', itemCode)
        .maybeSingle();

    if (existing != null) {
      /// ==========================
      /// 1) move old record to log
      /// ==========================
      await client.from('max_adj_log').insert({
        'branch_name': existing['branch_name'],
        'item_code': existing['item_code'],
        'item_name': existing['item_name'],

        'current_demand_30d': existing['current_demand_30d'],
        'max_adjustment_30d': existing['max_adjustment_30d'],
        'qty': existing['qty'],
        'update_date': existing['update_date'],
        'adjustment_type': existing['adjustment_type'],
        'reason': existing['reason'],
        'added_by': existing['added_by'],

        /// audit fields
        'action_type': 'update_by_branch',
        'moved_at': now,
        'original_id': existing['id'],
      });

      /// ==========================
      /// 2) update main table
      /// ==========================
      await client
          .from('max_adj')
          .update({
            /// correct columns
            'current_demand_30d': currentDemand,
            'max_adjustment_30d': maxQty,
            'qty': maxQty,

            'adjustment_type': 'DECREASE',
            'reason': reason,
            'added_by': 'branch',

            'update_date': now.split('T')[0],
            'created_at': now,
          })
          .eq('branch_name', branchName)
          .eq('item_code', itemCode);
    } else {
      /// ==========================
      /// 3) insert new record
      /// ==========================
      await client.from('max_adj').insert({
        'branch_name': branchName,
        'item_code': itemCode,
        'item_name': itemName,

        /// correct columns
        'current_demand_30d': currentDemand,
        'max_adjustment_30d': maxQty,

        'adjustment_type': 'DECREASE',
        'qty': maxQty,

        'reason': reason,
        'added_by': 'branch',

        'update_date': now.split('T')[0],
        'created_at': now,
      });
    }
  }

  Future<void> upsertFinalReorderDraft({
    required String runDate,
    required String branchName,
    required String itemCode,
    required String itemName,
    required int oldQty,
    required int newQty,
    required String reason,
    required bool applyMaxAdj,
  }) async {
    await client.from('order_edits_draft').upsert({
      'run_date': runDate,
      'branch_name': branchName,
      'item_code': itemCode,
      'item_name': itemName,
      'old_qty': oldQty,
      'new_qty': newQty,
      'reason': reason,
      'apply_max_adj': applyMaxAdj,
      'status': 'draft',
      'updated_at': DateTime.now().toIso8601String(),
    }, onConflict: 'run_date,branch_name,item_code');
  }

  Future<List<Map<String, dynamic>>> fetchFinalReorderDrafts({
    required String runDate,
    required String branchName,
  }) async {
    final res = await client
        .from('order_edits_draft')
        .select()
        .eq('run_date', runDate)
        .eq('branch_name', branchName)
        .eq('status', 'draft');

    return List<Map<String, dynamic>>.from(res);
  }

  Future<void> upsertAdditionalRequestDraft({
    required String runDate,
    required String branchName,
    required String itemCode,
    required String itemName,
    required num requestQty,
    required String reason,
    required bool isUrgent,
  }) async {
    await client.from('additional_request_drafts').upsert({
      'run_date': runDate,
      'branch_name': branchName,
      'item_code': itemCode,
      'item_name': itemName,
      'request_qty': requestQty,
      'reason': reason,
      'contact_logistic': isUrgent ? 'urgent' : null,
      'updated_at': DateTime.now().toIso8601String(),
    }, onConflict: 'run_date,branch_name,item_code');
  }

  Future<List<Map<String, dynamic>>> fetchAdditionalRequestDrafts({
    required String runDate,
    required String branchName,
  }) async {
    final res = await client
        .from('additional_request_drafts')
        .select()
        .eq('run_date', runDate)
        .eq('branch_name', branchName);

    return List<Map<String, dynamic>>.from(res);
  }

  Future<void> deleteAdditionalRequestDraft({required String id}) async {
    await client.from('additional_request_drafts').delete().eq('id', id);
  }

  Future<bool> isOperationalOrderReady({required String runDate}) async {
    final row = await client
        .from('daily_order_job_state')
        .select('phase')
        .eq('run_date', runDate)
        .maybeSingle();

    if (row == null) {
      return false;
    }

    final phase = (row['phase'] ?? '').toString().trim();

    return phase == 'done';
  }
  // ==========================
  // ITEMS TO ORDER
  // ==========================

  Future<void> createItemToOrder({
    required String runDate,
    required String branchName,
    required String itemCode,
    required String itemName,
    required String requestedBy,
    required num qty,
    required String reason,
  }) async {
    await client.from('items_to_order').insert({
      'run_date': runDate,
      'branch_name': branchName,
      'item_code': itemCode,
      'item_name': itemName,
      'qty': qty,
      'reason': reason,
      'status': 'pending',
      'requested_by': requestedBy,
      'created_at': DateTime.now().toIso8601String(),
    });
  }

  Future<List<Map<String, dynamic>>> fetchItemsToOrder({
    required String runDate,
    required String branchName,
  }) async {
    final res = await client
        .from('items_to_order')
        .select()
        .eq('branch_name', branchName);

    final rows = (res as List).cast<Map<String, dynamic>>();

    final filtered = rows.where((row) {
      final status = (row['status'] ?? 'pending').toString().toLowerCase();

      final rowRunDate = (row['run_date'] ?? '').toString();

      if (status == 'pending') {
        return true;
      }

      return rowRunDate == runDate;
    }).toList();

    filtered.sort((a, b) {
      int priority(String status) {
        switch (status.toLowerCase()) {
          case 'pending':
            return 0;

          case 'processed':
          case 'added_to_order':
            return 1;

          case 'ignored':
            return 2;

          default:
            return 99;
        }
      }

      final pa = priority((a['status'] ?? '').toString());
      final pb = priority((b['status'] ?? '').toString());

      if (pa != pb) {
        return pa.compareTo(pb);
      }

      final da =
          DateTime.tryParse((a['created_at'] ?? '').toString()) ??
          DateTime(2000);

      final db =
          DateTime.tryParse((b['created_at'] ?? '').toString()) ??
          DateTime(2000);

      return db.compareTo(da);
    });

    return filtered;
  }

  Future<void> deleteItemToOrder({required String id}) async {
    await client.from('items_to_order').delete().eq('id', id);
  }

  Future<void> markItemToOrderProcessed({required String id}) async {
    await client
        .from('items_to_order')
        .update({'status': 'added_to_order'})
        .eq('id', id);
  }

  Future<void> clearProcessedItemsToOrder({
    required String runDate,
    required String branchName,
  }) async {
    await client
        .from('items_to_order')
        .delete()
        .eq('run_date', runDate)
        .eq('branch_name', branchName)
        .inFilter('status', ['added_to_order', 'ignored']);
  }

  Future<List<Map<String, dynamic>>> searchItemsToOrderSuggestions(
    String query,
  ) async {
    if (query.trim().isEmpty) return [];

    final res = await client
        .from('item_report')
        .select('item_code,item_name')
        .or('item_code.ilike.%$query%,item_name.ilike.%$query%')
        .limit(20);

    return (res as List).cast<Map<String, dynamic>>();
  }

  Future<void> updateItemToOrderStatus({
    required String id,
    required String status,
  }) async {
    await client.from('items_to_order').update({'status': status}).eq('id', id);
  }

  Future<void> saveUiSettings({
    required String branchName,
    required List<String> visibleColumns,
    required List<String> columnOrder,
    required Map<String, double> columnWidths,
  }) async {
    await client.from('branch_ui_settings').upsert({
      'branch_name': branchName,
      'visible_columns': visibleColumns,
      'column_order': columnOrder,
      'column_widths': columnWidths,
      'updated_at': DateTime.now().toIso8601String(),
    });
  }

  Future<Map<String, dynamic>?> loadUiSettings({
    required String branchName,
  }) async {
    return await client
        .from('branch_ui_settings')
        .select()
        .eq('branch_name', branchName)
        .maybeSingle();
  }

  Future<int> fetchAdditionalRequestsCount({
    required String runDate,
    required String branchName,
  }) async {
    final drafts = await client
        .from('additional_request_drafts')
        .select('id')
        .eq('run_date', runDate)
        .eq('branch_name', branchName);

    final sent = await client
        .from('additional_requests')
        .select('id')
        .eq('run_date', runDate)
        .eq('branch_name', branchName);

    return drafts.length + sent.length;
  }

  Future<void> deleteUiSettings({required String branchName}) async {
    await client
        .from('branch_ui_settings')
        .delete()
        .eq('branch_name', branchName);
  }

  Future<List<String>> fetchHistoryRunDates({
    required String branchName,
  }) async {
    final res = await client
        .from('history_exports')
        .select('run_date')
        .eq('branch_name', branchName)
        .order('run_date', ascending: false);

    return (res as List).map((e) => e['run_date'].toString()).toSet().toList();
  }

  Future<String?> fetchHistoryFileUrl({
    required String branchName,
    required String runDate,
  }) async {
    final row = await client
        .from('history_exports')
        .select('storage_path')
        .eq('branch_name', branchName)
        .eq('run_date', runDate)
        .maybeSingle();

    if (row == null) {
      return null;
    }

    final storagePath = row['storage_path']?.toString();

    if (storagePath == null || storagePath.isEmpty) {
      return null;
    }

    final signedUrl = await client.storage
        .from('history-exports')
        .createSignedUrl(storagePath, 60);
    return signedUrl;
  }

  Future<List<String>> fetchNonReceivedRunDates({
    required String branchName,
  }) async {
    final res = await client
        .from('receiving_status_exports')
        .select('run_date')
        .eq('branch_name', branchName)
        .eq('status', 'done')
        .order('run_date', ascending: false);

    return (res as List).map((e) => e['run_date'].toString()).toSet().toList();
  }

  Future<String?> fetchNonReceivedFileUrl({
    required String branchName,
    required String runDate,
  }) async {
    final row = await client
        .from('receiving_status_exports')
        .select('storage_path,bucket_name')
        .eq('branch_name', branchName)
        .eq('run_date', runDate)
        .eq('status', 'done')
        .maybeSingle();

    if (row == null) {
      return null;
    }

    final storagePath = row['storage_path']?.toString();
    final bucketName = row['bucket_name']?.toString().trim().isNotEmpty == true
        ? row['bucket_name'].toString()
        : 'non-recived-exports';

    if (storagePath == null || storagePath.isEmpty) {
      return null;
    }

    final signedUrl = await client.storage
        .from(bucketName)
        .createSignedUrl(storagePath, 60);
    final downloadName = '${branchName.trim()} Non Recived $runDate.xlsx'
        .replaceAll(RegExp(r'[\\/:*?"<>|]+'), ' ')
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();
    final separator = signedUrl.contains('?') ? '&' : '?';

    return '$signedUrl${separator}download=${Uri.encodeQueryComponent(downloadName)}';
  }

  Future<List<Map<String, dynamic>>> fetchHistoryOrders({
    required String runDate,
    required String branchName,
  }) async {
    final res = await client
        .from('daily_order_history')
        .select()
        .eq('run_date', runDate)
        .eq('branch', branchName)
        .order('item_code');

    return (res as List).cast<Map<String, dynamic>>();
  }

  Future<List<Map<String, dynamic>>> fetchPendingExportJobs() async {
    final res = await client
        .from('export_jobs')
        .select()
        .eq('status', 'pending')
        .order('created_at');

    return List<Map<String, dynamic>>.from(res);
  }

  Future<void> completeExportJob({
    required String id,
    required String fileUrl,
  }) async {
    await client
        .from('export_jobs')
        .update({
          'status': 'completed',
          'file_url': fileUrl,
          'completed_at': DateTime.now().toIso8601String(),
        })
        .eq('id', id);
  }

  Future<void> deleteFinalReorderDraft({
    required String runDate,
    required String branchName,
    required String itemCode,
  }) async {
    final snapshot = await submission.prepare(
      runDate: runDate,
      branch: branchName,
    );
    await submission.reset(snapshot, [itemCode]);
  }

  Future<num> fetchLiveAvailableStock({
    required String runDate,
    required String itemCode,
    required String branchName,
  }) async {
    final res = await client.rpc(
      'get_live_available_stock',
      params: {
        'p_run_date': runDate,
        'p_item_code': itemCode,
        'p_branch_name': branchName,
      },
    );

    return (res as num?) ?? 0;
  }
}
