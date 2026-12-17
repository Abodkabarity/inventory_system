import 'dart:js_interop';

@JS('pickStoreLedger')
external JSPromise<JSObject?> _pick();

Future<Map<String, dynamic>?> pickLedgerFile() async {
  final result = (await _pick().toDart)?.dartify();
  if (result == null) return null;
  return Map<String, dynamic>.from(result as Map);
}
