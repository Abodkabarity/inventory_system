enum UppFileFieldKind { text, number, date, timestamp }

class UppFileField {
  final String key, label;
  final UppFileFieldKind kind;
  const UppFileField(this.key, this.label, [this.kind = UppFileFieldKind.text]);
}

class UppFileDefinition {
  final String id, title, table, description;
  final List<UppFileField> fields;
  final List<String> keys;
  const UppFileDefinition(
    this.id,
    this.title,
    this.table,
    this.description,
    this.fields,
    this.keys,
  );
  String get exportName => '$table.csv';
  String rowKey(Map<String, dynamic> row) =>
      keys.map((key) => row[key]?.toString() ?? '').join(' · ');
}

const uppFileDefinitions = [
  UppFileDefinition(
    'disbursements',
    'All disbursements',
    'UPP_all_disbursements',
    'Disbursed Qty by facility and product.',
    [
      UppFileField('facility_identifier', 'Facility Identifier'),
      UppFileField('product_identifier', 'Product Identifier'),
      UppFileField('total_quantity', 'Total Quantity', UppFileFieldKind.number),
    ],
    ['facility_identifier', 'product_identifier'],
  ),
  UppFileDefinition(
    'fulfillments',
    'Fulfillments',
    'UPP_fulfillments',
    'Delivery records and fulfilled product Qty.',
    [
      UppFileField('date', 'Date', UppFileFieldKind.date),
      UppFileField('distributor', 'Distributor'),
      UppFileField('provider', 'Provider'),
      UppFileField('status', 'Status'),
      UppFileField('rdn_number', 'RDN Number'),
      UppFileField('product_code', 'Product Code'),
      UppFileField('product_name', 'Product Name'),
      UppFileField('quantity', 'Quantity', UppFileFieldKind.number),
      UppFileField('created_at', 'Created At', UppFileFieldKind.timestamp),
      UppFileField('updated_at', 'Updated At', UppFileFieldKind.timestamp),
      UppFileField('exported_on', 'Exported On', UppFileFieldKind.timestamp),
    ],
    ['rdn_number', 'product_code'],
  ),
  UppFileDefinition(
    'replenishments',
    'Pending replenishments',
    'UPP_pending_replenishments',
    'Outstanding replenishment Qty by provider and drug.',
    [
      UppFileField('provider', 'Provider'),
      UppFileField('drug_code', 'Drug Code'),
      UppFileField('drug_generic_name', 'Drug Generic Name'),
      UppFileField(
        'to_be_replenished',
        'To be Replenished',
        UppFileFieldKind.number,
      ),
      UppFileField('exported_on', 'Exported On', UppFileFieldKind.timestamp),
    ],
    ['provider', 'drug_code'],
  ),
];

class UppFileOverview {
  final UppFileDefinition definition;
  final int rows;
  final Map<String, dynamic>? lastImport;
  const UppFileOverview(this.definition, this.rows, this.lastImport);
}

class UppFileImport {
  final Map<String, dynamic> values;
  const UppFileImport(this.values);
  String get id => values['id'] as String;
  String get status => values['status'] as String;
  String get fileName => values['file_name'] as String;
  int get expected => countValue(values['expected_rows']);
  int get compared => countValue(values['review_after']);
  Map<String, dynamic> get summary =>
      Map<String, dynamic>.from(values['summary'] as Map? ?? {});
  int count(String key) => countValue(summary[key]);
  static int countValue(Object? value) => int.tryParse('$value') ?? 0;
}

class UppFileChange {
  final Map<String, dynamic> values;
  const UppFileChange(this.values);
  int get id => UppFileImport.countValue(values['id']);
  String get key => values['row_key'] as String;
  String get kind => values['kind'] as String;
  Map<String, dynamic> get before =>
      Map<String, dynamic>.from(values['before_row'] as Map? ?? {});
  Map<String, dynamic> get after =>
      Map<String, dynamic>.from(values['after_row'] as Map? ?? {});
  List<String> get fields => List<String>.from(values['fields'] as List? ?? []);
}

abstract class UppFilesRepository {
  Future<List<UppFileOverview>> overview();
  Future<List<Map<String, dynamic>>> exportRows(
    UppFileDefinition file, {
    void Function(int, int)? onProgress,
  });
  Future<UppFileImport> beginImport(
    UppFileDefinition file,
    String name,
    String hash,
    int rows,
  );
  Future<void> stage(
    UppFileDefinition file,
    String id,
    List<Map<String, dynamic>> rows,
  );
  Future<UppFileImport> validate(UppFileDefinition file, String id);
  Future<UppFileImport> apply(UppFileDefinition file, String id);
  Future<List<UppFileChange>> changes(
    UppFileDefinition file,
    UppFileImport job,
  );
}
