class UppIndexEntry {
  final int sourceRow;
  final String itemCode;
  final String itemName;
  final String drugCode;
  final int linkedCodes;

  const UppIndexEntry({
    required this.sourceRow,
    required this.itemCode,
    required this.itemName,
    required this.drugCode,
    required this.linkedCodes,
  });

  factory UppIndexEntry.fromMap(Map<String, dynamic> row) => UppIndexEntry(
    sourceRow: (row['source_row'] as num).toInt(),
    itemCode: row['apg_item_code'] as String,
    itemName: row['item_name'] as String,
    drugCode: row['drug_code'] as String,
    linkedCodes: (row['linked_codes'] as num? ?? 1).toInt(),
  );

  String get identity => '$itemCode\u0000${drugCode.toLowerCase()}';

  bool matches(String query) => [
    itemCode,
    itemName,
    drugCode,
  ].any((value) => value.toLowerCase().contains(query.toLowerCase()));
}

class UppIndexRegister {
  final List<UppIndexEntry> rows;
  final int products;
  final int multipleProducts;

  const UppIndexRegister({
    required this.rows,
    required this.products,
    required this.multipleProducts,
  });
}

class UppIndexProduct {
  final String itemCode;
  final String itemName;
  final List<String> drugCodes;
  final String? catalogKey;
  final bool isBlocked;
  final bool duplicateCode;

  bool get showBlockBadge => isBlocked || duplicateCode;

  const UppIndexProduct({
    required this.itemCode,
    required this.itemName,
    required this.drugCodes,
    this.catalogKey,
    this.isBlocked = false,
    this.duplicateCode = false,
  });

  factory UppIndexProduct.fromMap(Map<String, dynamic> row) => UppIndexProduct(
    itemCode: row['item_code'] as String,
    itemName: row['item_name'] as String,
    drugCodes: List<String>.from(row['drug_codes'] as List? ?? const []),
    catalogKey: row['catalog_key'] as String?,
    isBlocked: row['is_block'] == true,
    duplicateCode: row['duplicate_code'] == true,
  );
}

abstract class UppIndexRepository {
  Future<UppIndexRegister> fetchAll();
  Future<UppIndexProduct> lookupProduct(String itemCode);
  Future<List<UppIndexProduct>> searchProducts(String query);
  Future<bool> addLink(String itemCode, String drugCode, {String? catalogKey});
}
