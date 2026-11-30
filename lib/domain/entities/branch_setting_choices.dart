import 'branch_setting.dart';

/// Suggestions come only from saved branch records, never unsaved form input.
class BranchSettingChoices {
  BranchSettingChoices(List<BranchSetting> rows)
    : _rows = List.unmodifiable(rows);
  final List<BranchSetting> _rows;

  static List<String> _options(Iterable<String> values) =>
      values.map((v) => v.trim()).where((v) => v.isNotEmpty).toSet().toList()
        ..sort((a, b) => a.toLowerCase().compareTo(b.toLowerCase()));

  late final List<String> zones = _options(_rows.map((b) => b.zone));
  late final List<String> areas = _options(_rows.map((b) => b.area));
  late final List<String> types = _options(_rows.map((b) => b.branchType));
  late final List<String> managers = _options(_rows.map((b) => b.zoneManager));
  late final List<String> managerEmails = _options(
    _rows.map((b) => b.zoneManagerEmail),
  );

  ({String manager, String email}) defaultsForZone(String zone) {
    final rows = _rows.where((b) => b.zone.trim() == zone.trim()).toList();
    final names = _options(rows.map((b) => b.zoneManager));
    if (names.length != 1) return (manager: '', email: '');
    final emails = _options(
      rows
          .where((b) => b.zoneManager.trim() == names.single)
          .map((b) => b.zoneManagerEmail),
    );
    return (
      manager: names.single,
      email: emails.length == 1 ? emails.single : '',
    );
  }

  String emailForManager(String manager, {required String zone}) {
    final rows = _rows
        .where((b) => b.zoneManager.trim() == manager.trim())
        .toList();
    final inZone = rows.where((b) => b.zone.trim() == zone.trim()).toList();
    final emails = _options(
      (inZone.isNotEmpty ? inZone : rows).map((b) => b.zoneManagerEmail),
    );
    return emails.length == 1 ? emails.single : '';
  }
}
