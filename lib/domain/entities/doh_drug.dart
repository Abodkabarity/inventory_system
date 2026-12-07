enum DohDrugFieldKind { text, number, date }

class DohDrugField {
  final String key, label;
  final DohDrugFieldKind kind;
  const DohDrugField(this.key, this.label, [this.kind = DohDrugFieldKind.text]);
}

const dohDrugFields = [
  DohDrugField('drug_code', 'Drug Code'),
  DohDrugField('insurance_plan', 'Insurance Plan'),
  DohDrugField('package_name', 'Package Name'),
  DohDrugField('generic_code', 'Generic Code'),
  DohDrugField('generic_name', 'Generic Name'),
  DohDrugField('strength', 'Strength'),
  DohDrugField('dosage_form', 'Dosage Form'),
  DohDrugField('package_size', 'Package Size'),
  DohDrugField('dispense_mode', 'Dispense Mode'),
  DohDrugField(
    'package_price_to_public',
    'Package Price to Public',
    DohDrugFieldKind.number,
  ),
  DohDrugField(
    'package_price_to_pharmacy',
    'Package Price to Pharmacy',
    DohDrugFieldKind.number,
  ),
  DohDrugField(
    'unit_price_to_public',
    'Unit Price to Public',
    DohDrugFieldKind.number,
  ),
  DohDrugField(
    'unit_price_to_pharmacy',
    'Unit Price to Pharmacy',
    DohDrugFieldKind.number,
  ),
  DohDrugField('status', 'Status'),
  DohDrugField(
    'delete_effective_date',
    'Delete Effective Date',
    DohDrugFieldKind.date,
  ),
  DohDrugField('last_change_date', 'Last Change Date', DohDrugFieldKind.date),
  DohDrugField('agent_name', 'Agent Name'),
  DohDrugField('manufacturer_name', 'Manufacturer Name'),
  DohDrugField(
    'insurance_coverage_for_government_funded_program',
    'Insurance Coverage For Government Funded Program',
  ),
  DohDrugField('upp_scope', 'UPP Scope'),
  DohDrugField(
    'included_in_thiqa_abm_other_than_1_7_drug_formulary',
    'Included in Thiqa/ ABM - other than 1&7- Drug Formulary',
  ),
  DohDrugField(
    'included_in_basic_drug_formulary',
    'Included In Basic Drug Formulary',
  ),
  DohDrugField(
    'included_in_abm_1_drug_formulary',
    'Included In ABM 1 Drug Formulary',
  ),
  DohDrugField(
    'included_in_abm_7_drug_formulary',
    'Included In ABM 7 Drug Formulary',
  ),
  DohDrugField('unit_markup', 'Unit Markup', DohDrugFieldKind.number),
  DohDrugField('package_markup', 'Package Markup', DohDrugFieldKind.number),
  DohDrugField(
    'thiqa_max_reimbursement_price_package',
    'Thiqa Max. Reimbursement Price (Package)',
    DohDrugFieldKind.number,
  ),
  DohDrugField(
    'thiqa_co_pay_amount_package',
    'Thiqa co-pay amount (package)',
    DohDrugFieldKind.number,
  ),
  DohDrugField(
    'basic_co_pay_amount_package',
    'Basic co-pay amount (package)',
    DohDrugFieldKind.number,
  ),
  DohDrugField(
    'upp_effective_date',
    'UPP Effective Date',
    DohDrugFieldKind.date,
  ),
  DohDrugField('upp_updated_date', 'UPP Updated Date', DohDrugFieldKind.date),
  DohDrugField('upp_expiry_date', 'UPP Expiry Date', DohDrugFieldKind.date),
];

int dohInt(Object? value) => int.tryParse('$value') ?? 0;

class DohDrug {
  final Map<String, dynamic> values;
  DohDrug(Map<String, dynamic> values) : values = Map.unmodifiable(values);
  String text(String key) => values[key]?.toString() ?? '';
  String get code => text('drug_code');
  String get name => text('package_name');
  int get sourceRow => dohInt(values['source_row']);
}

class DohDrugRegister {
  final List<DohDrug> rows;
  final Map<String, dynamic> summary;
  const DohDrugRegister(this.rows, this.summary);
}

class DohDrugImport {
  final Map<String, dynamic> values;
  const DohDrugImport(this.values);
  String get id => values['id'] as String;
  String get fileName => values['file_name'] as String;
  String get status => values['status'] as String;
  Map<String, dynamic> get summary =>
      Map<String, dynamic>.from(values['summary'] as Map? ?? const {});
  int count(String key) => dohInt(summary[key]);
  String get releaseDate => values['release_date'] as String;
  String get effectiveDate => values['effective_date'] as String;
  bool get replacesCatalog => summary['mode'] == 'snapshot';
}

class DohDrugChange {
  final Map<String, dynamic> values;
  const DohDrugChange(this.values);
  int get id => dohInt(values['id']);
  String get code => values['drug_code'] as String;
  String get kind => values['kind'] as String;
  String get label => switch (kind) {
    'added' => 'New',
    'removed' => 'Removed',
    'code_changed' => 'Code changed',
    'not_in_file' => 'Retained',
    _ => 'Updated',
  };
  String get previousCode => before['drug_code']?.toString() ?? '';
  String get newCode => after['drug_code']?.toString() ?? '';
  String get codeLabel =>
      kind == 'code_changed' ? '$previousCode → $newCode' : code;
  Map<String, dynamic> get before =>
      Map<String, dynamic>.from(values['before_row'] as Map? ?? const {});
  Map<String, dynamic> get after =>
      Map<String, dynamic>.from(values['after_row'] as Map? ?? const {});
  List<String> get fields => List<String>.from(values['fields'] as List);
  String get name =>
      (after['package_name'] ?? before['package_name'] ?? '').toString();
}

abstract class DohDrugRepository {
  Future<DohDrugRegister> fetchAll({void Function(int, int)? onProgress});
  Future<DohDrugImport> beginImport({
    required String fileName,
    required String fileHash,
    required String releaseDate,
    required String effectiveDate,
    required int rowCount,
  });
  Future<void> stageRows(String id, List<Map<String, dynamic>> rows);
  Future<DohDrugImport> review(
    String id, {
    void Function(int, int)? onProgress,
  });
  Future<DohDrugImport> apply(String id);
  Future<List<DohDrugImport>> imports();
  Future<List<DohDrugChange>> changes(DohDrugImport job);
}
