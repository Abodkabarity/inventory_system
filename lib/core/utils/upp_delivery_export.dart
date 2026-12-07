import 'dart:convert';
import 'dart:typed_data';
import '../config/data_batch_config.dart';
import '../../domain/entities/upp_delivery_note.dart';
import 'store_branch_identity_registry.dart';
import 'upp_csv_download.dart';

class UppDeliveryExport {
  static String _cell(Object? value) {
    final text = value?.toString() ?? '';
    return RegExp('[,"\r\n]').hasMatch(text)
        ? '"${text.replaceAll('"', '""')}"'
        : text;
  }

  static Future<Uint8List> bytes(List<UppDeliveryNote> rows) async {
    final text = StringBuffer(
      uppDeliveryFields.map((f) => _cell(f.label)).join(','),
    )..write('\r\n');
    for (var i = 0; i < rows.length; i++) {
      text.write(
        uppDeliveryFields
            .map(
              (f) => _cell(
                StoreBranchIdentityRegistry.exportValue(
                  f.key,
                  rows[i].values[f.key],
                ),
              ),
            )
            .join(','),
      );
      text.write('\r\n');
      if (i % DataBatchConfig.batchSize == 0) {
        await Future<void>.delayed(Duration.zero);
      }
    }
    return Uint8List.fromList(utf8.encode(text.toString()));
  }

  static Future<void> download(List<UppDeliveryNote> rows) async =>
      saveUppCsv(await bytes(rows), 'UPP_Delivery_Note.csv');
}
