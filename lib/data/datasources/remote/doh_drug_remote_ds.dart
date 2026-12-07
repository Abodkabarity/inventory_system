import 'package:supabase_flutter/supabase_flutter.dart';
import '../../../core/config/data_batch_config.dart';
import '../../../domain/entities/doh_drug.dart';

class DohDrugRemoteDs implements DohDrugRepository {
  final SupabaseClient client;
  static const batchSize = DataBatchConfig.batchSize;
  const DohDrugRemoteDs(this.client);

  Future<dynamic> _call(
    String action, [
    Map<String, dynamic> payload = const {},
  ]) => client.rpc(
    'doh_drugs_workspace',
    params: {'p_action': action, 'p_payload': payload},
  );

  @override
  Future<DohDrugRegister> fetchAll({
    void Function(int, int)? onProgress,
  }) async {
    final rows = <DohDrug>[], codes = <String>{};
    String? snapshot;
    int? total;
    var after = 0;
    Map<String, dynamic> summary = {};
    do {
      final result = Map<String, dynamic>.from(
        await _call('page', {
              'after': after,
              'limit': batchSize,
              'snapshot': snapshot,
            })
            as Map,
      );
      summary = Map<String, dynamic>.from(result['summary'] as Map);
      final expected = dohInt(summary['total']);
      snapshot ??= result['snapshot'] as String;
      total ??= expected;
      if (snapshot != result['snapshot'] || total != expected) {
        throw StateError(
          'The drug list changed while loading. Please refresh.',
        );
      }
      final page = (result['rows'] as List)
          .map((row) => DohDrug(Map<String, dynamic>.from(row as Map)))
          .toList();
      for (final row in page) {
        if (row.sourceRow <= after || !codes.add(row.code)) {
          throw StateError('Duplicate drugs were returned. Please refresh.');
        }
        after = row.sourceRow;
        rows.add(row);
      }
      if (rows.length > total || (page.isEmpty && rows.length < total)) {
        throw StateError('The drug list is incomplete. Please refresh.');
      }
      onProgress?.call(rows.length, total);
    } while (rows.length < total);
    return DohDrugRegister(List.unmodifiable(rows), summary);
  }

  Future<DohDrugImport> _job(String action, String id) async => DohDrugImport(
    Map<String, dynamic>.from(await _call(action, {'id': id}) as Map),
  );

  @override
  Future<DohDrugImport> beginImport({
    required String fileName,
    required String fileHash,
    required String releaseDate,
    required String effectiveDate,
    required int rowCount,
  }) async => DohDrugImport(
    Map<String, dynamic>.from(
      await _call('begin', {
            'file_name': fileName,
            'file_hash': fileHash,
            'release_date': releaseDate,
            'effective_date': effectiveDate,
            'expected_rows': rowCount,
          })
          as Map,
    ),
  );

  @override
  Future<void> stageRows(String id, List<Map<String, dynamic>> rows) async {
    final response = await _call('stage', {'id': id, 'rows': rows});
    if (dohInt((response as Map)['uploaded']) > dohInt(response['total'])) {
      throw StateError('The uploaded file contains too many rows.');
    }
  }

  @override
  Future<DohDrugImport> review(
    String id, {
    void Function(int, int)? onProgress,
  }) async {
    String? previousProgress;
    while (true) {
      final job = DohDrugImport(
        Map<String, dynamic>.from(
          await _call('review', {'id': id, 'limit': batchSize}) as Map,
        ),
      );
      if (job.id != id) throw StateError('The import comparison changed.');
      onProgress?.call(job.count('reviewed_rows'), job.count('review_total'));
      if (job.status == 'reviewed' || job.status == 'applied') return job;
      final progress =
          '${job.summary['review_phase']}:${job.summary['review_cursor']}';
      if (job.id != id ||
          job.status != 'reviewing' ||
          progress == previousProgress) {
        throw StateError('Import comparison did not advance. Please retry.');
      }
      previousProgress = progress;
    }
  }

  @override
  Future<DohDrugImport> apply(String id) => _job('apply', id);
  @override
  Future<List<DohDrugImport>> imports() async =>
      (await _call('imports') as List)
          .map((row) => DohDrugImport(Map<String, dynamic>.from(row as Map)))
          .toList();

  @override
  Future<List<DohDrugChange>> changes(DohDrugImport job) async {
    final rows = <DohDrugChange>[], codes = <String>{};
    var after = 0;
    final expected = job.count('report_rows');
    do {
      final result =
          await _call('changes', {
                'id': job.id,
                'after': after,
                'limit': batchSize,
              })
              as Map;
      if (dohInt(result['total']) != expected) {
        throw StateError('Import report changed.');
      }
      final page = (result['rows'] as List)
          .map((row) => DohDrugChange(Map<String, dynamic>.from(row as Map)))
          .toList();
      for (final row in page) {
        if (row.id <= after || !codes.add(row.code)) {
          throw StateError('Duplicate change in import report.');
        }
        rows.add(row);
        after = row.id;
      }
      if (rows.length > expected || (page.isEmpty && rows.length < expected)) {
        throw StateError('The import report is incomplete.');
      }
    } while (rows.length < expected);
    return rows;
  }
}
