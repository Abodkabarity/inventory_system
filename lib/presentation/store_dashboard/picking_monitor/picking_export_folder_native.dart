import 'dart:typed_data';
import 'picking_export_folder_api.dart';

PickingExportFolderBackend createExportFolderBackend() => _NativeFolders();

class _NativeFolders implements PickingExportFolderBackend {
  @override
  bool get isWeb => false;
  @override
  Future<ExportFolderReply> load() async =>
      const ExportFolderReply(supported: false);
  @override
  Future<ExportFolderReply> choose() async =>
      const ExportFolderReply(supported: false);
  @override
  Future<ExportFolderReply> begin(String date, String branch) async =>
      const ExportFolderReply(supported: false);
  @override
  Future<ExportFolderReply> save(
    String ticket,
    Uint8List bytes,
    String name,
  ) async => const ExportFolderReply(supported: false);
  @override
  Future<void> end(String ticket) async {}
}
