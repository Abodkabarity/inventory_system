enum ScannerResultKind { matched, notFound, barcodeUnreadable }

class ScannerResult {
  final ScannerResultKind kind;
  final String barcode;
  const ScannerResult.matched(this.barcode) : kind = ScannerResultKind.matched;
  const ScannerResult.notFound()
    : kind = ScannerResultKind.notFound,
      barcode = '';
  const ScannerResult.barcodeUnreadable()
    : kind = ScannerResultKind.barcodeUnreadable,
      barcode = '';
}
