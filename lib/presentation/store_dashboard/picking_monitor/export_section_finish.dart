class ExportSectionFinish {
  final String scope, signature;
  final int products;
  final bool ready, finished;
  const ExportSectionFinish({
    required this.scope,
    required this.signature,
    required this.products,
    required this.ready,
    required this.finished,
  });
  factory ExportSectionFinish.fromJson(Map<String, dynamic> j) =>
      ExportSectionFinish(
        scope: j['scope'] as String,
        signature: j['signature'] as String,
        products: (j['products'] as num).toInt(),
        ready: j['ready'] == true,
        finished: j['finished'] == true,
      );
}
