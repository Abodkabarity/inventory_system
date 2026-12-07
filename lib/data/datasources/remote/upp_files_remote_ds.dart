import 'dart:convert';
import 'package:supabase_flutter/supabase_flutter.dart';
import '../../../core/config/data_batch_config.dart';
import '../../../domain/entities/upp_file.dart';

class UppFilesRemoteDs implements UppFilesRepository {
  final SupabaseClient client;
  const UppFilesRemoteDs(this.client);
  Future<dynamic> _call(
    String action,
    String dataset, [
    Map<String, dynamic> payload = const {},
  ]) => client.rpc(
    'upp_files_workspace',
    params: {'p_action': action, 'p_dataset': dataset, 'p_payload': payload},
  );
  @override
  Future<List<UppFileOverview>> overview() async {
    final result = await _call('overview', '') as List;
    return uppFileDefinitions.map((definition) {
      final row = result.cast<Map>().singleWhere(
        (row) => row['dataset'] == definition.id,
      );
      return UppFileOverview(
        definition,
        UppFileImport.countValue(row['total']),
        row['last_import'] == null
            ? null
            : Map<String, dynamic>.from(row['last_import'] as Map),
      );
    }).toList();
  }

  @override
  Future<List<Map<String, dynamic>>> exportRows(
    UppFileDefinition file, {
    void Function(int, int)? onProgress,
  }) async {
    final rows = <Map<String, dynamic>>[], identities = <String>{};
    String? snapshot;
    int? total;
    var after = 0;
    do {
      final result =
          await _call('export', file.id, {
                'after': after,
                'limit': DataBatchConfig.batchSize,
                'snapshot': snapshot,
              })
              as Map;
      snapshot ??= result['snapshot'] as String;
      total ??= UppFileImport.countValue(result['total']);
      if (snapshot != result['snapshot'] ||
          total != UppFileImport.countValue(result['total'])) {
        throw StateError('The file changed while exporting. Please retry.');
      }
      final page = result['rows'] as List;
      for (final raw in page) {
        final row = Map<String, dynamic>.from(raw as Map);
        final position = UppFileImport.countValue(row['source_row']);
        final identity = jsonEncode(file.keys.map((key) => row[key]).toList());
        if (position <= after || !identities.add(identity)) {
          throw StateError('Duplicate or invalid export rows. Please retry.');
        }
        after = position;
        rows.add(row);
      }
      if (rows.length > total || (page.isEmpty && rows.length < total)) {
        throw StateError('The export is incomplete. Please retry.');
      }
      onProgress?.call(rows.length, total);
    } while (rows.length < total);
    return rows;
  }

  Future<UppFileImport> _job(
    String action,
    UppFileDefinition file,
    String id,
  ) async => UppFileImport(
    Map<String, dynamic>.from(await _call(action, file.id, {'id': id}) as Map),
  );
  @override
  Future<UppFileImport> beginImport(
    UppFileDefinition file,
    String name,
    String hash,
    int rows,
  ) async => UppFileImport(
    Map<String, dynamic>.from(
      await _call('begin', file.id, {
            'file_name': name,
            'file_hash': hash,
            'expected_rows': rows,
          })
          as Map,
    ),
  );
  @override
  Future<void> stage(
    UppFileDefinition file,
    String id,
    List<Map<String, dynamic>> rows,
  ) async {
    await _call('stage', file.id, {'id': id, 'rows': rows});
  }

  @override
  Future<UppFileImport> validate(UppFileDefinition file, String id) =>
      _job('review', file, id);
  @override
  Future<UppFileImport> apply(UppFileDefinition file, String id) =>
      _job('apply', file, id);
  @override
  Future<List<UppFileChange>> changes(
    UppFileDefinition file,
    UppFileImport job,
  ) async {
    final result = <UppFileChange>[];
    final ids = <String>{};
    var after = 0;
    do {
      final response =
          await _call('changes', file.id, {
                'id': job.id,
                'after': after,
                'limit': DataBatchConfig.batchSize,
              })
              as Map;
      if (UppFileImport.countValue(response['total']) !=
          job.count('report_rows')) {
        throw StateError('The report changed.');
      }
      final page = response['rows'] as List;
      for (final raw in page) {
        final row = UppFileChange(Map<String, dynamic>.from(raw as Map));
        if (row.id <= after || !ids.add(row.key)) {
          throw StateError('Duplicate rows in the import report.');
        }
        result.add(row);
        after = row.id;
      }
      if (result.length > job.count('report_rows') ||
          (page.isEmpty && result.length < job.count('report_rows'))) {
        throw StateError('The import report is incomplete.');
      }
    } while (result.length < job.count('report_rows'));
    return result;
  }
}
