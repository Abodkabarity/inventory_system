import 'dart:convert';
import 'package:archive/archive.dart';
import 'package:xml/xml.dart';
import 'package:daily_order/core/utils/branch_settings_excel_exporter.dart';
import 'package:daily_order/core/utils/store_branch_identity_registry.dart';
import 'package:daily_order/domain/entities/branch_setting.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test(
    'weekly schedule counts unique weekdays, not aliases or invalid entries',
    () {
      final b = BranchSetting.empty();
      expect(b.ordersPerWeek, 0);
      expect(
        b
            .copyWith(orderDays: ['Monday', ' mon ', 'MONDAY', '', 'invalid'])
            .ordersPerWeek,
        1,
      );
      expect(
        b
            .copyWith(
              orderDays: [
                'Mon',
                'Tue',
                'Wednesday',
                'Thursday',
                'FRI',
                'Saturday',
                'Sunday',
              ],
            )
            .ordersPerWeek,
        7,
      );
      expect(
        b
            .copyWith(isActive: false, orderDays: ['Monday', 'Friday'])
            .ordersPerWeek,
        2,
      );
    },
  );

  test(
    'Excel includes every setting with typed numbers, dates and original branch identity',
    () {
      StoreBranchIdentityRegistry.groups.value = const {'EAST': 'APG'};
      addTearDown(() => StoreBranchIdentityRegistry.groups.value = const {});
      final original = BranchSetting.empty().copyWith(
        branchName: 'East',
        branchGroup: '71',
        email: 'east@example.test',
        zone: 'Zone 1',
        zoneManager: 'Manager',
        zoneManagerEmail: 'manager@example.test',
        area: 'Dubai',
        branchType: 'Online',
        orderDays: ['Monday', ' mon ', 'Wednesday', 'Friday'],
        maxAdjLimit: 72,
        orderIncreaseLimit: 11,
        orderEditLimit: 43,
        additionalOrderLimit: 19,
        submissionTrackingStartedOn: DateTime(2026, 11, 30),
      );
      final bytes = buildBranchSettingsExcel([
        original,
        BranchSetting.empty().copyWith(branchName: '=Literal', isActive: false),
      ]);
      final archive = ZipDecoder().decodeBytes(bytes);
      String part(String name) => utf8.decode(
        archive.files.singleWhere((f) => f.name == name).content as List<int>,
      );
      final strings = XmlDocument.parse(part('xl/sharedStrings.xml'))
          .findAllElements('si')
          .map((si) => si.findAllElements('t').map((t) => t.innerText).join())
          .toList();
      final sheet = XmlDocument.parse(part('xl/worksheets/sheet1.xml'));
      XmlElement cell(String address) => sheet
          .findAllElements('c')
          .singleWhere((c) => c.getAttribute('r') == address);
      String raw(String address) =>
          cell(address).findElements('v').single.innerText;
      String text(String address) => strings[int.parse(raw(address))];
      expect(sheet.findAllElements('row').length, 3);
      expect(text('J1'), 'Orders / Week');
      expect(text('R1'), 'Company');
      expect(text('R2'), '71');
      expect(text('A2'), 'East');
      expect(text('B2'), original.email);
      expect(text('C2'), 'Active');
      expect(text('D2'), original.zone);
      expect(text('E2'), original.zoneManager);
      expect(text('F2'), original.zoneManagerEmail);
      expect(text('G2'), original.area);
      expect(text('H2'), original.branchType);
      expect(text('I2'), original.orderDays.join(', '));
      expect(num.parse(raw('J2')), 3);
      for (final entry in {
        'K2': 21,
        'L2': 8,
        'M2': 72,
        'N2': 11,
        'O2': 43,
        'P2': 19,
      }.entries) {
        expect(num.parse(raw(entry.key)), entry.value);
        expect(cell(entry.key).getAttribute('t'), isNot('s'));
      }
      expect(double.tryParse(raw('Q2')), isNotNull);
      expect(cell('Q2').getAttribute('t'), isNot('s'));
      expect(text('A3'), '=Literal');
      expect(text('C3'), 'Inactive');
      expect(num.parse(raw('J3')), 0);
      expect(sheet.findAllElements('f'), isEmpty);
      expect(part('xl/styles.xml'), contains('dd/mm/yyyy'));
      expect(
        sheet.findAllElements('autoFilter').single.getAttribute('ref'),
        'A1:R3',
      );
      expect(
        sheet.findAllElements('pane').single.getAttribute('state'),
        'frozen',
      );
      expect(original.branchName, 'East');
      expect(original.orderDays.length, 4);
    },
  );
}
