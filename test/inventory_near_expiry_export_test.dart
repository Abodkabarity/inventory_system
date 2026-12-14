import 'dart:convert';
import 'package:archive/archive.dart';
import 'package:daily_order/core/utils/inventory_near_expiry_export.dart';
import 'package:daily_order/core/utils/store_branch_identity_registry.dart';
import 'package:daily_order/data/repositories/inventory_near_expiry_repository.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:xml/xml.dart';
import 'inventory_near_expiry_repository_test.dart';

void main() {
  test(
    'XLSX preserves unresolved project rows and exports explicit saved merges as one row',
    () async {
      final reader = InventoryExpiryFakeReader();
      reader.entries['SAMA'] = [
        receivedEntry('a', quantity: 3, project: 'Front shelves'),
        receivedEntry('b', quantity: 1, project: 'Back store'),
        receivedEntry('c', quantity: 1, unit: 'STRIP', project: 'Back store'),
      ];
      final repository = InventoryNearExpiryRepository(reader);
      Future<List<(double, String)>> exportedRows() async {
        final report = await repository.load(DateTime(2026, 12));
        final zip = ZipDecoder().decodeBytes(
          buildInventoryNearExpiryExcel(report, report.rows),
        );
        XmlDocument xml(String path) => XmlDocument.parse(
          utf8.decode(zip.findFile(path)!.content as List<int>),
        );
        final strings = xml(
          'xl/sharedStrings.xml',
        ).findAllElements('si').map((e) => e.innerText).toList();
        final rows = xml(
          'xl/worksheets/sheet1.xml',
        ).findAllElements('row').skip(1);
        return [
          for (final row in rows)
            (
              double.parse(
                row
                    .findElements('c')
                    .singleWhere((c) => c.getAttribute('r')!.startsWith('E'))
                    .getElement('v')!
                    .innerText,
              ),
              strings[int.parse(
                row
                    .findElements('c')
                    .singleWhere((c) => c.getAttribute('r')!.startsWith('G'))
                    .getElement('v')!
                    .innerText,
              )],
            ),
        ];
      }

      var rows = await exportedRows();
      expect(rows.length, 2);
      expect(rows.singleWhere((r) => r.$2 == 'Front shelves').$1, 3);
      expect(
        rows.singleWhere((r) => r.$2 == 'Back store').$1,
        closeTo(1 + 1 / 3, .000001),
      );
      reader.entries['SAMA'] = [
        receivedEntry('a', quantity: 4 + 1 / 3, project: 'Front shelves'),
      ];
      rows = await exportedRows();
      expect(rows.length, 1);
      expect(rows.single.$1, closeTo(4 + 1 / 3, .000001));
    },
  );
  test(
    'typed XLSX exports matching products plus complete branch follow-up and group71 labels',
    () async {
      StoreBranchIdentityRegistry.groups.value = {'SAMA': '71'};
      addTearDown(() => StoreBranchIdentityRegistry.groups.value = {});
      final report = await InventoryNearExpiryRepository(
        InventoryExpiryFakeReader(),
      ).load(DateTime(2026, 12));
      final bytes = buildInventoryNearExpiryExcel(report, [
        report.rows.singleWhere((r) => r.first.itemCode == 'P1'),
      ]);
      final zip = ZipDecoder().decodeBytes(bytes);
      String file(String name) =>
          utf8.decode(zip.findFile(name)!.content as List<int>);
      for (final entry in zip.files.where((f) => f.name.endsWith('.xml'))) {
        expect(
          () => XmlDocument.parse(utf8.decode(entry.content as List<int>)),
          returnsNormally,
        );
      }
      final strings = file('xl/sharedStrings.xml');
      expect(strings, contains('71 SAMA'));
      expect(strings, contains('In progress'));
      expect(strings, contains('Not started'));
      expect(strings, isNot(contains('draft-secret')));
      expect(strings, isNot(contains('Eye Drops')));
      final products = XmlDocument.parse(file('xl/worksheets/sheet1.xml'));
      final branches = XmlDocument.parse(file('xl/worksheets/sheet2.xml'));
      final sharedStrings = XmlDocument.parse(
        strings,
      ).findAllElements('si').map((e) => e.innerText).toList();
      expect(
        products
            .findAllElements('row')
            .first
            .findElements('c')
            .map((c) => sharedStrings[int.parse(c.getElement('v')!.innerText)]),
        [
          'Branch',
          'Item Code',
          'Product',
          'Expiry Month',
          'Quantity',
          'Unit',
          'Projects',
          'Confirmed at (UAE)',
          'Review Month',
        ],
      );
      expect(products.findAllElements('row').length, 2);
      expect(branches.findAllElements('row').length, 4);
      XmlElement cell(String ref) => products
          .findAllElements('c')
          .firstWhere((c) => c.getAttribute('r') == ref);
      expect(
        double.parse(cell('E2').getElement('v')!.innerText),
        closeTo(1 + 2 / 3, .000001),
      );
      expect(cell('E2').getAttribute('t'), isNot('s'));
      expect(cell('D2').getAttribute('t'), isNot('s'));
      expect(cell('H2').getAttribute('t'), isNot('s'));
      expect(cell('I2').getAttribute('t'), isNot('s'));
      expect(
        sharedStrings[int.parse(cell('F2').getElement('v')!.innerText)],
        'BOX',
      );
      expect(
        sharedStrings[int.parse(cell('G2').getElement('v')!.innerText)],
        'one',
      );
      expect(
        products.findAllElements('autoFilter').single.getAttribute('ref'),
        'A1:I2',
      );
      expect(
        branches.findAllElements('autoFilter').single.getAttribute('ref'),
        'A1:G4',
      );
    },
  );
  test(
    'no confirmed products still exports branch status; missing conversion refuses report',
    () async {
      final reader = InventoryExpiryFakeReader()..confirmations.clear();
      final report = await InventoryNearExpiryRepository(
        reader,
      ).load(DateTime(2026, 12));
      expect(
        buildInventoryNearExpiryExcel(report, []).length,
        greaterThan(100),
      );
      reader.confirmations['SAMA'] = '2026-12-04T08:15:00Z';
      reader.catalog = [];
      final invalid = await InventoryNearExpiryRepository(
        reader,
      ).load(DateTime(2026, 12));
      expect(
        () => buildInventoryNearExpiryExcel(invalid, invalid.rows),
        throwsStateError,
      );
    },
  );
}
