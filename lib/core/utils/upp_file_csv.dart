import 'dart:convert';
import 'dart:typed_data';
import 'package:crypto/crypto.dart';
import '../config/data_batch_config.dart';
import '../../domain/entities/upp_file.dart';

class UppCsvFile {
  final List<Map<String, dynamic>> rows;
  final String hash;
  const UppCsvFile(this.rows, this.hash);
}

class UppFileCsv {
  static Future<UppCsvFile> parse(
    UppFileDefinition file,
    Uint8List bytes, {
    void Function(int)? onProgress,
  }) async {
    if (bytes.length > 80 * 1024 * 1024) {
      throw const FormatException('Choose a CSV file smaller than 80 MB.');
    }
    var text = utf8.decode(bytes).replaceFirst(RegExp('^\uFEFF'), '');
    final rows = <Map<String, dynamic>>[], identities = <String>{};
    var values = <String>[], cell = StringBuffer();
    var quoted = false, closed = false, started = false, record = 0;
    void endCell() {
      values.add(cell.toString());
      cell = StringBuffer();
      closed = false;
      started = false;
    }

    void endRow() {
      endCell();
      record++;
      if (record == 1) {
        if (values.length != file.fields.length ||
            List.generate(
              values.length,
              (i) => values[i] == file.fields[i].label,
            ).contains(false)) {
          throw FormatException(
            'Use the ${file.title} CSV template with its exact column names and order.',
          );
        }
      } else if (!(values.length == 1 && values.single.isEmpty)) {
        if (values.length != file.fields.length) {
          throw FormatException('Incorrect column count at CSV row $record.');
        }
        final row = <String, dynamic>{'source_row': rows.length + 1};
        for (var i = 0; i < values.length; i++) {
          final field = file.fields[i], value = values[i];
          try {
            row[field.key] = _value(value, field.kind);
          } on FormatException {
            throw FormatException('Invalid ${field.label} at CSV row $record.');
          }
        }
        if (file.keys.any((key) => (row[key] as String).trim().isEmpty)) {
          throw FormatException(
            'Missing record identifier at CSV row $record.',
          );
        }
        final identity = jsonEncode(file.keys.map((key) => row[key]).toList());
        if (!identities.add(identity)) {
          throw FormatException(
            'Duplicate record at CSV row $record: ${file.rowKey(row)}.',
          );
        }
        rows.add(row);
      }
      values = [];
    }

    for (var i = 0; i < text.length; i++) {
      final char = text[i];
      if (quoted) {
        if (char == '"') {
          if (i + 1 < text.length && text[i + 1] == '"') {
            cell.write('"');
            i++;
          } else {
            quoted = false;
            closed = true;
          }
        } else {
          cell.write(char);
        }
      } else if (char == ',') {
        endCell();
      } else if (char == '\r' || char == '\n') {
        if (char == '\r' && i + 1 < text.length && text[i + 1] == '\n') i++;
        endRow();
        if (record % DataBatchConfig.batchSize == 0) {
          onProgress?.call(rows.length);
          await Future<void>.delayed(Duration.zero);
        }
      } else if (char == '"' && !started && !closed) {
        quoted = true;
        started = true;
      } else {
        if (closed || char == '"') {
          throw FormatException('Invalid CSV quoting near row ${record + 1}.');
        }
        cell.write(char);
        started = true;
      }
    }
    if (quoted) {
      throw const FormatException('The CSV contains an unclosed quoted field.');
    }
    if (started || closed || values.isNotEmpty || cell.isNotEmpty) endRow();
    if (rows.isEmpty) {
      throw const FormatException('The CSV has no records to import.');
    }
    onProgress?.call(rows.length);
    return UppCsvFile(rows, sha256.convert(bytes).toString());
  }

  static String _value(String value, UppFileFieldKind kind) {
    if (kind == UppFileFieldKind.text) {
      return value.replaceAll('\r\n', '\n').replaceAll('\r', '\n');
    }
    if (kind == UppFileFieldKind.number) {
      if (!RegExp(
        r'^[+-]?(?:\d+(?:\.\d*)?|\.\d+)(?:[eE][+-]?\d+)?$',
      ).hasMatch(value)) {
        throw const FormatException('Expected a number.');
      }
      return value;
    }
    final pattern = kind == UppFileFieldKind.date
        ? RegExp(r'^\d{4}-\d{2}-\d{2}$')
        : RegExp(r'^\d{4}-\d{2}-\d{2} \d{2}:\d{2}:\d{2}(?:\.\d{1,6})?$');
    if (!pattern.hasMatch(value)) {
      throw const FormatException('Invalid date format.');
    }
    final date = DateTime.tryParse(value.replaceFirst(' ', 'T'));
    if (date == null ||
        date.toIso8601String().substring(0, 10) != value.substring(0, 10) ||
        (kind == UppFileFieldKind.timestamp &&
            date.toIso8601String().substring(11, 19) !=
                value.substring(11, 19))) {
      throw const FormatException('Invalid calendar date or time.');
    }
    return value;
  }

  static String _cell(Object? value) {
    final text = value?.toString() ?? '';
    return RegExp('[,"\r\n]').hasMatch(text)
        ? '"${text.replaceAll('"', '""')}"'
        : text;
  }

  static String line(Iterable<Object?> values) => values.map(_cell).join(',');
  static Future<Uint8List> encode(
    UppFileDefinition file,
    List<Map<String, dynamic>> rows,
  ) async {
    final text = StringBuffer(
      '${line(file.fields.map((field) => field.label))}\r\n',
    );
    for (var i = 0; i < rows.length; i++) {
      text.write('${line(file.fields.map((field) => rows[i][field.key]))}\r\n');
      if (i % DataBatchConfig.batchSize == 0) {
        await Future<void>.delayed(Duration.zero);
      }
    }
    return Uint8List.fromList(utf8.encode(text.toString()));
  }

  static Future<Uint8List> report(
    UppFileDefinition file,
    UppFileImport job,
    List<UppFileChange> changes,
  ) async {
    final text = StringBuffer(
      '${line(['File', 'Dataset', 'Change', 'Record Key', 'Field', 'Before', 'After'])}\r\n',
    );
    void append(
      String kind,
      String key,
      String field,
      Object? before,
      Object? after,
    ) => text.write(
      '${line([job.fileName, file.table, kind, key, field, before, after])}\r\n',
    );
    append(
      'Summary',
      '',
      'Records',
      job.count('before_total'),
      job.count('after_total'),
    );
    for (final key in ['added', 'updated', 'unchanged', 'not_in_file']) {
      append('Summary', '', key, '', job.count(key));
    }
    for (var i = 0; i < changes.length; i++) {
      final change = changes[i], before = change.before, after = change.after;
      if (change.kind == 'not_in_file') {
        append('Retained', change.key, 'Record', 'Existing', 'Retained');
      }
      for (final key in change.fields) {
        append(
          change.kind,
          change.key,
          file.fields.firstWhere((field) => field.key == key).label,
          before[key],
          after[key],
        );
      }
      if (i % 4000 == 0) await Future<void>.delayed(Duration.zero);
    }
    return Uint8List.fromList(utf8.encode(text.toString()));
  }
}
