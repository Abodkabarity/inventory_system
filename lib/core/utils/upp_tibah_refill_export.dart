import 'dart:convert';
import 'dart:typed_data';
import '../config/data_batch_config.dart';
import '../../domain/entities/upp_tibah_refill.dart';
import 'upp_csv_download.dart';

class TibahRefillExport {
  static String _cell(Object? value) {
    final text = value?.toString() ?? '';
    return RegExp('[,"\r\n]').hasMatch(text)
        ? '"${text.replaceAll('"', '""')}"'
        : text;
  }

  static Future<Uint8List> bytes(List<TibahRefillRow> rows) async {
    final buffer = StringBuffer(
      tibahRefillFields.map((f) => _cell(f.label)).join(','),
    )..write('\r\n');
    for (var i = 0; i < rows.length; i++) {
      buffer.write(
        tibahRefillFields
            .map(
              (field) => _cell(
                rows[i].values[field.key] ??
                    (rows[i].problem(field.key) == null
                        ? ''
                        : field.kind == RefillFieldKind.percent
                        ? '#DIV/0!'
                        : 'Unavailable'),
              ),
            )
            .join(','),
      );
      buffer.write('\r\n');
      if (i % DataBatchConfig.batchSize == 0) {
        await Future<void>.delayed(Duration.zero);
      }
    }
    return Uint8List.fromList(utf8.encode(buffer.toString()));
  }

  static Future<void> download(List<TibahRefillRow> rows) async =>
      saveUppCsv(await bytes(rows), 'UPP_Tibah_Refill.csv');
}
