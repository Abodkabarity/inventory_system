import 'package:daily_order/domain/entities/branch_setting.dart';
import 'package:daily_order/domain/entities/branch_setting_choices.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:daily_order/core/utils/branch_setting_display.dart';
import 'package:daily_order/core/utils/store_branch_identity_registry.dart';

BranchSetting row(String zone, String manager, String email) =>
    BranchSetting.empty().copyWith(
      zone: zone,
      zoneManager: manager,
      zoneManagerEmail: email,
      area: 'Abu Dhabi',
      branchType: 'Online',
    );

void main() {
  test(
    'company uses saved branch_group and never infers APG for an unknown group',
    () {
      final original = BranchSetting.fromMap({
        'branch_name': 'East',
        'branch_group': '71',
      });
      expect(original.branchGroup, '71');
      expect(original.copyWith(area: 'New area').toMap()['branch_group'], '71');
      final apg = original.copyWith(branchGroup: 'APG');
      expect(apg.toMap()['branch_group'], 'APG');
      expect(apg.toMap()['branch_name'], 'East');
      expect(apg, isNot(original));
      final unknown = BranchSetting.fromMap({
        'branch_name': 'Unknown',
        'branch_group': null,
      });
      expect(unknown.branchGroup, isNull);
      expect(unknown.toMap().containsKey('branch_group'), false);
      expect(BranchSetting.empty().toMap().containsKey('branch_group'), false);
      addTearDown(() => StoreBranchIdentityRegistry.groups.value = const {});
      StoreBranchIdentityRegistry.groups.value = const {'EAST': 'APG'};
      expect(branchSettingDisplayName(original), '71 East');
      StoreBranchIdentityRegistry.groups.value = const {'EAST': '71'};
      expect(branchSettingDisplayName(apg), 'East');
      expect(original.branchName, 'East');
    },
  );
  test(
    'choices use distinct saved values; a coherent zone resolves manager and email',
    () {
      final choices = BranchSettingChoices([
        row(' East ', 'Mina', 'mina@example.test'),
        row('East', 'Mina', 'mina@example.test'),
        row('West', 'Sam', 'sam@example.test'),
        row('', '', ''),
      ]);
      expect(choices.zones, ['East', 'West']);
      expect(choices.areas, ['Abu Dhabi']);
      expect(choices.types, ['Online']);
      expect(choices.managers, ['Mina', 'Sam']);
      expect(choices.defaultsForZone('East'), (
        manager: 'Mina',
        email: 'mina@example.test',
      ));
      expect(choices.defaultsForZone('Missing'), (manager: '', email: ''));
      expect(
        choices.emailForManager('Sam', zone: 'New zone'),
        'sam@example.test',
      );
    },
  );
  test(
    'conflicting associations never silently pick a first manager or email',
    () {
      final choices = BranchSettingChoices([
        row('East', 'Mina', 'mina@example.test'),
        row('East', 'Sam', 'sam@example.test'),
        row('West', 'Sam', 'alternate@example.test'),
        row('West', 'Sam', 'another@example.test'),
      ]);
      expect(choices.defaultsForZone('East'), (manager: '', email: ''));
      expect(choices.defaultsForZone('West'), (manager: 'Sam', email: ''));
      expect(
        choices.emailForManager('Mina', zone: 'East'),
        'mina@example.test',
      );
      expect(choices.emailForManager('Sam', zone: 'East'), 'sam@example.test');
      expect(choices.emailForManager('Sam', zone: 'West'), '');
      expect(choices.emailForManager('Sam', zone: 'New zone'), '');
    },
  );
}
