import 'export_section_finish.dart';
import 'dart:async';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:uuid/uuid.dart';
import '../../../core/utils/store_branch_identity_registry.dart';
import 'picking_monitor_models.dart';
import 'transfer_export_row.dart';
import 'correction_attempt.dart';
import 'correction_recovery_store.dart';
import 'verification_review.dart';

abstract interface class ExportSectionFinishRepository {
  Future<List<ExportSectionFinish>> finishSectionsState(
    String branch,
    String date,
  );
  Future<void> finishSections(
    String branch,
    String date,
    List<ExportSectionFinish> sections,
  );
}

abstract class BranchFinishRepository {
  Future<void> finishBranch(String branch, String date);
}

abstract class PartialTransferExportRepository {
  Future<List<TransferExportRow>> exportExcluding(
    String branch,
    String date,
    String category,
    List<String> excluded,
  );
}

abstract interface class StockImportRepository {
  Future<Map<String, dynamic>> stockRequest(Map<String, dynamic> params);
}

abstract interface class PickingBatchIssuesReportRepository {
  Future<Map<String, dynamic>> batchIssuesReport(String date);
}

abstract class PickingIssuesReportRepository {
  Future<Map<String, dynamic>> issuesReport(String date);
}

abstract class PickingMonitorRepository {
  Future<void> disconnectDevice(
    String branch,
    String date,
    String category,
    int generation,
    String note,
  );
  Future<CorrectionAttempt?> pendingCorrection(String lineId);
  Future<void> rememberCorrection(CorrectionAttempt attempt);
  Future<void> clearCorrection(String lineId, String requestId);
  Future<Map<String, dynamic>> correctionStatus(
    String lineId,
    String requestId,
  );
  Future<Map<String, dynamic>> correctionHistory(String lineId, {int? before});
  Future<MonitorSnapshot> load(String date);
  Future<List<MonitorItem>> items(String branch, String date);
  Future<Map<String, dynamic>> correct(
    MonitorItem item,
    num qty,
    String outcome,
    bool returned,
    String requestId,
    String note,
  );
  Future<List<TransferExportRow>> export(
    String branch,
    String date,
    String category,
  );
  Stream<MonitorSignal> watch(String date);
}

class SupabasePickingMonitorRepository
    implements
        PickingMonitorRepository,
        StockImportRepository,
        VerificationReviewRepository,
        PickingIssuesReportRepository,
        PickingBatchIssuesReportRepository,
        BranchFinishRepository,
        ExportSectionFinishRepository,
        PartialTransferExportRepository {
  @override
  Future<Map<String, dynamic>> stockRequest(Map<String, dynamic> params) async {
    _account();
    final data = await client
        .rpc('store_pick_stock_import', params: params)
        .timeout(Duration(seconds: params['p_action'] == 'publish' ? 90 : 20));
    _account();
    return Map<String, dynamic>.from(data as Map);
  }

  @override
  Future<Map<String, dynamic>> batchIssuesReport(String date) async {
    final data = Map<String, dynamic>.from(
      await _rpc('store_pick_batch_issues_report', {'p_date': date}) as Map,
    );
    if (data['movement_date'] != date) {
      throw const FormatException('Report scope changed.');
    }
    return data;
  }

  @override
  Future<Map<String, dynamic>> issuesReport(String date) async {
    final data = Map<String, dynamic>.from(
      await _rpc('store_pick_issues_report', {'p_date': date}) as Map,
    );
    if (data['movement_date'] != date) {
      throw const FormatException('Report scope changed.');
    }
    return data;
  }

  @override
  Future<List<ExportSectionFinish>> finishSectionsState(
    String branch,
    String date,
  ) async {
    final response = Map<String, dynamic>.from(
      await _rpc('store_pick_finish_sections_state', {
            'p_branch': branch,
            'p_date': date,
          })
          as Map,
    );
    if (response['branch'] != branch || response['movement_date'] != date) {
      throw const FormatException(
        'Section scope changed. Refresh and try again.',
      );
    }
    return (response['sections'] as List)
        .map(
          (x) =>
              ExportSectionFinish.fromJson(Map<String, dynamic>.from(x as Map)),
        )
        .toList();
  }

  @override
  Future<void> finishSections(
    String branch,
    String date,
    List<ExportSectionFinish> sections,
  ) async {
    final summary =
        sections.isNotEmpty &&
        sections.every((s) => s.signature.startsWith('summary:'));
    if (summary &&
        sections.any((s) => s.signature != sections.first.signature)) {
      throw const FormatException(
        'Section details changed. Reload sections and try again.',
      );
    }
    await _rpc('store_pick_finish_sections', {
      'p_branch': branch,
      'p_date': date,
      'p_sections': sections.map((s) => s.scope).toList(),
      'p_expected': summary
          ? {'_summary': sections.first.signature.substring(8)}
          : {for (final s in sections) s.scope: s.signature},
    });
  }

  @override
  Future<void> finishBranch(String branch, String date) async {
    await _rpc('store_pick_finish_branch', {
      'p_branch': branch,
      'p_date': date,
    });
  }

  @override
  String get verificationAccount => _account();
  @override
  Future<Map<String, dynamic>> verificationReview(
    Map<String, dynamic> payload,
  ) async => Map<String, dynamic>.from(
    await _rpc('store_verify_review', payload) as Map,
  );
  @override
  Future<void> disconnectDevice(
    String branch,
    String date,
    String category,
    int generation,
    String note,
  ) async {
    await _rpc('store_pick_disconnect_device', {
      'p_branch': branch,
      'p_date': date,
      'p_category': category,
      'p_generation': generation,
      'p_note': note,
    });
  }

  final SupabaseClient client;
  final String? _accountId;
  SupabasePickingMonitorRepository(this.client)
    : _accountId = client.auth.currentUser?.id;
  String _account() {
    if (_accountId == null || client.auth.currentUser?.id != _accountId) {
      throw StateError(
        'Sign in with the original account and reopen this page.',
      );
    }
    return _accountId;
  }

  late final _recovery = CorrectionRecoveryStore(_account);
  @override
  Future<CorrectionAttempt?> pendingCorrection(String lineId) =>
      _recovery.pending(lineId);
  @override
  Future<void> rememberCorrection(CorrectionAttempt attempt) =>
      _recovery.remember(attempt);
  @override
  Future<void> clearCorrection(String lineId, String requestId) =>
      _recovery.clear(lineId, requestId);
  @override
  Future<Map<String, dynamic>> correctionStatus(
    String lineId,
    String requestId,
  ) async => Map<String, dynamic>.from(
    await _rpc('store_pick_correction_status', {
          'p_line': lineId,
          'p_request_id': requestId,
        })
        as Map,
  );
  @override
  Future<Map<String, dynamic>> correctionHistory(
    String lineId, {
    int? before,
  }) async => Map<String, dynamic>.from(
    await _rpc('store_pick_correction_history', {
          'p_line': lineId,
          'p_before': before,
          'p_limit': 25,
        })
        as Map,
  );
  Future<dynamic> _rpc(String name, Map<String, dynamic> params) {
    _account();
    return client
        .rpc(name, params: params)
        .timeout(const Duration(seconds: 20));
  }

  @override
  Future<MonitorSnapshot> load(String date) async {
    final j = await _rpc('store_pick_monitor_export_scopes', {'p_date': date});
    final rows = List<Map<String, dynamic>>.from(j['branches'] as List);
    StoreBranchIdentityRegistry.groups.value = Map.unmodifiable({
      ...StoreBranchIdentityRegistry.groups.value,
      for (final row in rows)
        (row['branch'] as String).trim().toUpperCase():
            '${row['branch_group'] ?? ''}',
    });
    return MonitorSnapshot(
      DateTime.parse(j['server_time'] as String),
      rows.map(MonitorBranch.fromJson).toList(),
      stockUpdatedAt: DateTime.tryParse(
        j['stock_updated_at']?.toString() ?? '',
      ),
    );
  }

  @override
  Future<List<MonitorItem>> items(String branch, String date) async =>
      List<Map<String, dynamic>>.from(
        await _rpc('store_pick_items', {'p_branch': branch, 'p_date': date})
            as List,
      ).map(MonitorItem.fromJson).toList();
  @override
  Future<Map<String, dynamic>> correct(
    MonitorItem item,
    num qty,
    String outcome,
    bool returned,
    String requestId,
    String note,
  ) async => Map<String, dynamic>.from(
    await _rpc('store_pick_correct', {
          'p_line': item.lineId,
          'p_revision': item.revision,
          'p_qty': qty,
          'p_outcome': outcome,
          'p_returned': returned,
          'p_request_id': requestId,
          'p_note': note,
        })
        as Map,
  );
  @override
  Future<List<TransferExportRow>> export(
    String branch,
    String date,
    String category,
  ) async {
    final j = await _rpc('store_pick_transfer_export_scoped', {
      'p_branch': branch,
      'p_date': date,
      'p_category': category,
    });
    if (j['branch'] != branch ||
        j['movement_date'] != date ||
        j['category'] != category) {
      throw const FormatException('Export scope changed.');
    }
    return List<Map<String, dynamic>>.from(
      j['rows'] as List,
    ).map(TransferExportRow.fromJson).toList();
  }

  @override
  Future<List<TransferExportRow>> exportExcluding(
    String branch,
    String date,
    String category,
    List<String> excluded,
  ) async {
    final codes = excluded.toSet().toList()..sort();
    final j = await _rpc('store_pick_transfer_export_excluding_scoped', {
      'p_branch': branch,
      'p_date': date,
      'p_category': category,
      'p_excluded': codes,
    });
    if (j['branch'] != branch ||
        j['movement_date'] != date ||
        j['category'] != category ||
        j['excluded_products'] is! List ||
        (j['excluded_products'] as List).length != codes.length ||
        !(j['excluded_products'] as List).toSet().containsAll(codes)) {
      throw const FormatException('Export scope changed.');
    }
    final rows = List<Map<String, dynamic>>.from(
      j['rows'] as List,
    ).map(TransferExportRow.fromJson).toList();
    if (rows.any((r) => codes.contains(r.itemCode))) {
      throw const FormatException('Excluded products are still in the file.');
    }
    return rows;
  }

  @override
  Stream<MonitorSignal> watch(String date) {
    late StreamController<MonitorSignal> stream;
    RealtimeChannel? channel;
    void send(MonitorSignal event) {
      if (!stream.isClosed) stream.add(event);
    }

    stream = StreamController(
      onListen: () {
        final ch = client.channel(
          'mobile-monitor-live:$date',
          opts: RealtimeChannelConfig(private: true, key: const Uuid().v4()),
        );
        channel = ch;
        for (final table in [
          'mobile_pick_monitor_status',
          'mobile_pick_category_status',
          'order_submissions',
          'mobile_pick_verification_status',
        ]) {
          ch.onPostgresChanges(
            event: PostgresChangeEvent.all,
            schema: 'public',
            table: table,
            filter: PostgresChangeFilter(
              type: PostgresChangeFilterType.eq,
              column: table == 'order_submissions'
                  ? 'run_date'
                  : 'movement_date',
              value: date,
            ),
            callback: (_) => send(const MonitorSignal(refresh: true)),
          );
        }
        // Observer only. Never track this desktop as a picker.
        ch
            .onPresenceSync((_) => send(const MonitorSignal(refresh: true)))
            .subscribe(
              (status, error) => send(
                MonitorSignal(
                  connected: status == RealtimeSubscribeStatus.subscribed,
                  refresh: status == RealtimeSubscribeStatus.subscribed,
                ),
              ),
            );
      },
      onCancel: () async {
        if (channel != null) await client.removeChannel(channel!);
      },
    );
    return stream.stream;
  }
}
