import 'dart:typed_data';

class ExportFolderReply {
  final bool supported, cancelled;
  final String name, ticket, path;
  const ExportFolderReply({
    this.supported = true,
    this.cancelled = false,
    this.name = '',
    this.ticket = '',
    this.path = '',
  });
}

class ExportFolderException implements Exception {
  final String code, message;
  const ExportFolderException(this.code, this.message);
}

abstract class PickingExportFolderBackend {
  bool get isWeb;
  Future<ExportFolderReply> load();
  Future<ExportFolderReply> choose();
  Future<ExportFolderReply> begin(String date, String branch);
  Future<ExportFolderReply> save(String ticket, Uint8List bytes, String name);
  Future<void> end(String ticket);
}
