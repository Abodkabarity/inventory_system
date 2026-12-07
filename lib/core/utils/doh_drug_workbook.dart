import 'dart:convert';

import 'package:archive/archive.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter/services.dart';
import 'package:xml/xml.dart';
import 'package:xml/xml_events.dart';

import '../../domain/entities/doh_drug.dart';

class DohDrugFile {
  final List<Map<String, dynamic>> rows;
  final String releaseDate, effectiveDate, hash;
  const DohDrugFile(this.rows, this.releaseDate, this.effectiveDate, this.hash);
}

class DohDrugWorkbook {
  static const templateAsset = 'assets/templates/doh_drugs_template.xlsx';
  static const _namespace =
      'http://schemas.openxmlformats.org/spreadsheetml/2006/main';

  static Future<DohDrugFile> parse(
    Uint8List bytes, {
    void Function(int)? onProgress,
  }) async {
    try {
      final archive = ZipDecoder().decodeBytes(bytes);
      if (archive.files.fold<int>(0, (sum, part) => sum + part.size) >
          200 * 1024 * 1024) {
        throw const FormatException(
          'This workbook is too large to read in the browser.',
        );
      }
      final workbook = XmlDocument.parse(
        _text(_part(archive, 'xl/workbook.xml')),
      );
      final relationships = XmlDocument.parse(
        _text(_part(archive, 'xl/_rels/workbook.xml.rels')),
      );
      final targets = {
        for (final element
            in relationships.descendants.whereType<XmlElement>().where(
              (e) => e.name.local == 'Relationship',
            ))
          element.getAttribute('Id'): element.getAttribute('Target')!,
      };
      final sheets = <String, String>{};
      for (final sheet in workbook.descendants.whereType<XmlElement>().where(
        (e) => e.name.local == 'sheet',
      )) {
        final id = sheet.attributes
            .firstWhere((a) => a.name.local == 'id')
            .value;
        final target = targets[id]!;
        sheets[sheet.getAttribute('name')!] = target.startsWith('/')
            ? target.substring(1)
            : 'xl/$target';
      }
      if (sheets.length != 2 ||
          !sheets.keys.toSet().containsAll(['Version', 'Drugs'])) {
        throw const FormatException(
          'Use the DOH XLSX template with Version and Drugs sheets.',
        );
      }
      final macDates = workbook.descendants.whereType<XmlElement>().any(
        (e) =>
            e.name.local == 'workbookPr' &&
            ['1', 'true'].contains(e.getAttribute('date1904')),
      );
      final sharedPart = archive.findFile('xl/sharedStrings.xml');
      final shared = sharedPart == null
          ? <String>[]
          : XmlDocument.parse(_text(sharedPart)).descendants
                .whereType<XmlElement>()
                .where((e) => e.name.local == 'si')
                .map(
                  (e) => e.descendants
                      .whereType<XmlElement>()
                      .where((t) => t.name.local == 't')
                      .map((t) => t.innerText)
                      .join(),
                )
                .toList();
      final version = await _rows(
        _part(archive, sheets['Version']!),
        shared,
      ).toList();
      final meaningful = version
          .where((row) => row.any((value) => value != null))
          .toList();
      if (meaningful.length != 2 ||
          !_sameHeader(meaningful.first, const [
            'Release Date',
            'Effective Date',
          ])) {
        throw const FormatException(
          'The Version sheet must contain Release Date and Effective Date.',
        );
      }
      final release = _date(meaningful[1].elementAtOrNull(0), macDates);
      final effective = _date(meaningful[1].elementAtOrNull(1), macDates);
      if (release == null || effective == null) {
        throw const FormatException(
          'Release Date and Effective Date are required in the Version sheet.',
        );
      }
      final result = <Map<String, dynamic>>[];
      final codes = <String, int>{};
      var excelRow = 0;
      await for (final values in _rows(
        _part(archive, sheets['Drugs']!),
        shared,
      )) {
        excelRow++;
        if (excelRow == 1) {
          if (!_sameHeader(
            values,
            dohDrugFields.map((field) => field.label).toList(),
          )) {
            throw const FormatException(
              'The Drugs sheet must match the 32 DOH column names and their order.',
            );
          }
          continue;
        }
        if (values.every((value) => value == null)) continue;
        if (values.skip(dohDrugFields.length).any((value) => value != null)) {
          throw FormatException(
            'Unexpected extra data at Excel row $excelRow.',
          );
        }
        final record = <String, dynamic>{'source_row': result.length + 1};
        for (var i = 0; i < dohDrugFields.length; i++) {
          final field = dohDrugFields[i];
          final value = values.elementAtOrNull(i);
          try {
            record[field.key] = switch (field.kind) {
              DohDrugFieldKind.text => value,
              DohDrugFieldKind.number => _number(value),
              DohDrugFieldKind.date => _date(value, macDates),
            };
          } on FormatException {
            throw FormatException(
              'Invalid ${field.label} at Excel row $excelRow.',
            );
          }
        }
        final code = record['drug_code'] as String?;
        if (code == null || code.trim().isEmpty) {
          throw FormatException('Drug Code is missing at Excel row $excelRow.');
        }
        if (codes.containsKey(code)) {
          throw FormatException(
            'Duplicate Drug Code $code at rows ${codes[code]} and $excelRow.',
          );
        }
        codes[code] = excelRow;
        result.add(record);
        if (result.length % 500 == 0) {
          onProgress?.call(result.length);
          await Future<void>.delayed(Duration.zero);
        }
      }
      if (result.isEmpty) {
        throw const FormatException('The Drugs sheet has no drug records.');
      }
      onProgress?.call(result.length);
      return DohDrugFile(
        result,
        release,
        effective,
        sha256.convert(bytes).toString(),
      );
    } on FormatException {
      rethrow;
    } catch (_) {
      throw const FormatException(
        'Could not read this workbook. Choose a DOH XLSX file using the same template.',
      );
    }
  }

  static Stream<List<String?>> _rows(
    ArchiveFile file,
    List<String> shared,
  ) async* {
    var values = <String?>[];
    var column = 0;
    String? cellType;
    var cellText = StringBuffer();
    var insideCell = false, readingValue = false;
    var processed = 0;
    void finishCell() {
      final raw = cellText.isEmpty ? null : cellText.toString();
      final value = cellType == 's' && raw != null
          ? shared[int.parse(raw)]
          : raw;
      while (values.length <= column) {
        values.add(null);
      }
      values[column] = value;
      column++;
      insideCell = false;
      readingValue = false;
    }

    for (final event in parseEvents(_text(file), validateNesting: true)) {
      if (event is XmlStartElementEvent) {
        final local = event.name.split(':').last;
        String? attribute(String name) => event.attributes
            .where((a) => a.name.split(':').last == name)
            .firstOrNull
            ?.value;
        if (local == 'row') {
          values = [];
          column = 0;
        } else if (local == 'c') {
          final reference = attribute('r');
          if (reference != null) column = _column(reference);
          cellType = attribute('t');
          if (cellType == 'e') {
            throw const FormatException(
              'The workbook contains an Excel error cell.',
            );
          }
          cellText = StringBuffer();
          insideCell = true;
          if (event.isSelfClosing) finishCell();
        } else if (insideCell && local == 'f') {
          throw const FormatException(
            'Use values in the DOH template rather than formula cells.',
          );
        } else if (insideCell && (local == 'v' || local == 't')) {
          readingValue = !event.isSelfClosing;
        }
      } else if (event is XmlTextEvent && insideCell && readingValue) {
        cellText.write(event.value);
      } else if (event is XmlEndElementEvent) {
        final local = event.name.split(':').last;
        if (local == 'c' && insideCell) finishCell();
        if (local == 'v' || local == 't') readingValue = false;
        if (local == 'row') {
          yield values;
          if (++processed % 500 == 0) await Future<void>.delayed(Duration.zero);
        }
      }
    }
  }

  static bool _sameHeader(List<String?> actual, List<String> expected) =>
      actual.take(expected.length).toList().join('\u0000') ==
          expected.join('\u0000') &&
      actual.length >= expected.length &&
      actual.skip(expected.length).every((value) => value == null);

  static int _column(String reference) {
    var result = 0;
    for (final c in reference.toUpperCase().codeUnits.takeWhile(
      (c) => c >= 65 && c <= 90,
    )) {
      result = result * 26 + c - 64;
    }
    return result - 1;
  }

  static String? _number(String? value) {
    if (value == null || value.trim().isEmpty) return null;
    var result = value.trim();
    if (RegExp(r'^[+-]?\d{1,3}(,\d{3})+(\.\d+)?$').hasMatch(result)) {
      result = result.replaceAll(',', '');
    }
    if (!RegExp(
      r'^[+-]?(?:\d+(?:\.\d*)?|\.\d+)(?:[eE][+-]?\d+)?$',
    ).hasMatch(result)) {
      throw const FormatException('Invalid numeric value.');
    }
    return result;
  }

  static String? _date(String? value, bool macDates) {
    if (value == null || value.trim().isEmpty) return null;
    final text = value.trim();
    final serial = double.tryParse(text);
    DateTime? date;
    if (serial != null) {
      if (!serial.isFinite ||
          serial != serial.floorToDouble() ||
          serial < 1 ||
          serial > 2958465) {
        throw const FormatException('Invalid Excel date.');
      }
      date = (macDates ? DateTime.utc(1904) : DateTime.utc(1899, 12, 30)).add(
        Duration(days: serial.toInt()),
      );
    } else {
      final iso = RegExp(r'^(\d{4})-(\d{2})-(\d{2})$').firstMatch(text);
      final dmy = RegExp(
        r'^(\d{1,2})[/-](\d{1,2})[/-](\d{4})$',
      ).firstMatch(text);
      if (iso == null && dmy == null) {
        throw const FormatException('Invalid date.');
      }
      final year = int.parse(iso?.group(1) ?? dmy!.group(3)!);
      final month = int.parse(iso?.group(2) ?? dmy!.group(2)!);
      final day = int.parse(iso?.group(3) ?? dmy!.group(1)!);
      date = DateTime.utc(year, month, day);
      if (date.year != year || date.month != month || date.day != day) {
        throw const FormatException('Invalid date.');
      }
    }
    return date.toIso8601String().substring(0, 10);
  }

  static Future<Uint8List> build({
    required List<DohDrug> rows,
    required String releaseDate,
    required String effectiveDate,
    Uint8List? template,
  }) async {
    template ??= (await rootBundle.load(templateAsset)).buffer.asUint8List();
    final archive = ZipDecoder().decodeBytes(template), output = Archive();
    for (final part in archive.files) {
      if (!part.isFile) continue;
      if (!part.name.startsWith('xl/worksheets/')) {
        output.addFile(part);
        continue;
      }
      final document = XmlDocument.parse(_text(part));
      final data = document.descendants.whereType<XmlElement>().firstWhere(
        (e) => e.name.local == 'sheetData',
      );
      final prototypes = data.childElements.toList();
      final styles = prototypes[1].childElements
          .map((e) => e.getAttribute('s') ?? '0')
          .toList();
      final buffer = StringBuffer(prototypes.first.toXmlString());
      if (part.name.endsWith('/sheet.xml')) {
        buffer.write(
          '<row r="2">${_exportCell(0, 2, releaseDate, DohDrugFieldKind.date, styles[0])}${_exportCell(1, 2, effectiveDate, DohDrugFieldKind.date, styles[1])}</row>',
        );
      } else {
        for (var i = 0; i < rows.length; i++) {
          buffer.write('<row r="${i + 2}">');
          for (var c = 0; c < dohDrugFields.length; c++) {
            final field = dohDrugFields[c];
            buffer.write(
              _exportCell(
                c,
                i + 2,
                rows[i].values[field.key]?.toString(),
                field.kind,
                styles[c],
              ),
            );
          }
          buffer.write('</row>');
          if (i % 500 == 0) await Future<void>.delayed(Duration.zero);
        }
      }
      final xml = document.toXmlString();
      final oldData = data.toXmlString();
      final replacement = '<sheetData xmlns="$_namespace">$buffer</sheetData>';
      final encoded = utf8.encode(xml.replaceFirst(oldData, replacement));
      output.addFile(ArchiveFile(part.name, encoded.length, encoded));
    }
    return Uint8List.fromList(ZipEncoder().encode(output));
  }

  static String _exportCell(
    int column,
    int row,
    String? value,
    DohDrugFieldKind kind,
    String style,
  ) {
    var number = column + 1, letters = '';
    while (number > 0) {
      letters = String.fromCharCode(65 + (number - 1) % 26) + letters;
      number = (number - 1) ~/ 26;
    }
    final reference = '$letters$row';
    if (value == null) return '<c r="$reference" s="$style"/>';
    if (kind == DohDrugFieldKind.text) {
      final escaped = value
          .replaceAll('&', '&amp;')
          .replaceAll('<', '&lt;')
          .replaceAll('>', '&gt;');
      return '<c r="$reference" s="$style" t="inlineStr"><is><t xml:space="preserve">$escaped</t></is></c>';
    }
    final date = kind == DohDrugFieldKind.date ? DateTime.parse(value) : null;
    final raw = date != null
        ? DateTime.utc(
            date.year,
            date.month,
            date.day,
          ).difference(DateTime.utc(1899, 12, 30)).inDays.toString()
        : _number(value)!;
    return '<c r="$reference" s="$style"><v>$raw</v></c>';
  }

  static ArchiveFile _part(Archive archive, String name) =>
      archive.findFile(name) ??
      (throw FormatException('Missing workbook part $name.'));
  // XML 1.0 normalizes physical CRLF/CR before parsing. Match Excel and the
  // original server import without trimming or changing the cell's text.
  static String _text(ArchiveFile file) =>
      utf8.decode(file.content).replaceAll('\r\n', '\n').replaceAll('\r', '\n');
}
