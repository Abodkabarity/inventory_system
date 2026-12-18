import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:flutter/foundation.dart' show compute;
import 'package:xml/xml_events.dart';

enum OnlineMasterSheet {
  products('Product Level', 40, 0, 1, 26),
  branches('Branch Level', 26, 2, 3, 8);

  const OnlineMasterSheet(
    this.title,
    this.width,
    this.code,
    this.name,
    this.rank,
  );

  final String title;
  final int width, code, name, rank;

  List<int> get displayOrder => switch (this) {
    products => const [
      26,
      1,
      0,
      32,
      7,
      33,
      38,
      37,
      39,
      8,
      9,
      10,
      11,
      2,
      22,
      23,
      24,
      25,
      31,
      34,
      35,
      36,
      28,
      29,
      30,
      6,
      27,
      12,
      13,
      14,
      15,
      16,
      17,
      18,
      19,
      20,
      21,
      3,
      4,
      5,
    ],
    branches => const [
      8,
      3,
      0,
      2,
      18,
      22,
      21,
      16,
      17,
      23,
      24,
      25,
      9,
      10,
      11,
      12,
      13,
      20,
      19,
      4,
      1,
      14,
      15,
      5,
      6,
      7,
    ],
  };

  String label(int column, String original) {
    if (column == rank) return 'Final Rank';
    if (this == products) {
      if (column >= 7 && column <= 11) return '$original\n180 days';
      if (column >= 12 && column <= 16) {
        return '$original\nDaily avg. · 180 days';
      }
      if (column >= 17 && column <= 21) {
        return '$original\nDaily avg. · 365 days';
      }
    } else if (column >= 9 && column <= 13) {
      return '$original\n90 days';
    }
    return original;
  }
}

class OnlineMasterTable {
  const OnlineMasterTable(this.headers, this.rows);
  final List<String> headers;
  final List<List<Object?>> rows;
}

Future<OnlineMasterTable> readOnlineMasterTable(
  Uint8List bytes,
  OnlineMasterSheet sheet,
) => compute(_read, (bytes, sheet), debugLabel: sheet.title);

Future<OnlineMasterTable> _read((Uint8List, OnlineMasterSheet) input) async {
  final (bytes, sheet) = input;
  final archive = ZipDecoder().decodeBytes(bytes);
  // The prepared export writes Product Level first and uses inline strings.
  final xml = archive.find('xl/worksheets/sheet${sheet.index + 1}.xml');
  if (xml == null) throw FormatException('Missing ${sheet.title} worksheet');
  final content = xml.content;
  final repeatedStrings = <String, String>{};
  final rows = <List<Object?>>[];
  List<String>? headers;
  var rowNumber = 0;
  var column = -1;
  var numeric = false;
  var reading = false;
  List<Object?>? row;
  var text = StringBuffer();

  Stream<List<int>> chunks() async* {
    const size = 131072;
    for (var i = 0; i < content.length; i += size) {
      if (i % (size * 8) == 0) await Future<void>.delayed(Duration.zero);
      yield Uint8List.sublistView(
        content,
        i,
        math.min(i + size, content.length),
      );
    }
  }

  await for (final batch in chunks().transform(utf8.decoder).toXmlEvents()) {
    for (final event in batch) {
      if (event is XmlStartElementEvent) {
        if (event.name == 'row') {
          rowNumber++;
          if (rowNumber >= 4) row = List<Object?>.filled(sheet.width, null);
        } else if (row != null && event.name == 'c') {
          column = _column(
            event.attributes.firstWhere((a) => a.name == 'r').value,
          );
          if (column >= sheet.width) {
            throw FormatException('Unexpected column in ${sheet.title}');
          }
          numeric = !event.attributes.any((a) => a.name == 't');
          reading = false;
        } else if (column >= 0 && (event.name == 'v' || event.name == 't')) {
          text = StringBuffer();
          reading = !event.isSelfClosing;
        }
      } else if (reading && event is XmlTextEvent) {
        text.write(event.value);
      } else if (event is XmlEndElementEvent) {
        if (reading && (event.name == 'v' || event.name == 't')) {
          final value = text.toString();
          row![column] = numeric
              ? num.parse(value)
              : repeatedStrings.putIfAbsent(value, () => value);
          reading = false;
        } else if (event.name == 'c') {
          column = -1;
        } else if (event.name == 'row' && row != null) {
          if (rowNumber == 4) {
            headers = row.cast<String>();
          } else {
            rows.add(row);
          }
          row = null;
          column = -1;
        }
      }
    }
  }
  if (headers == null ||
      headers[sheet.rank] != 'Final Rank' ||
      headers[sheet.code] != 'Item Code' ||
      headers[sheet.name] != 'Item Name') {
    throw FormatException('The ${sheet.title} columns could not be read');
  }
  return OnlineMasterTable(headers, rows);
}

int _column(String address) {
  var column = 0;
  for (var i = 0; i < address.length; i++) {
    final code = address.codeUnitAt(i);
    if (code < 65 || code > 90) break;
    column = column * 26 + code - 64;
  }
  return column - 1;
}
