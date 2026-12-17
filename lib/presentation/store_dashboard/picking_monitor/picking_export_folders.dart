import 'package:flutter/foundation.dart';
import 'picking_excel_save.dart';
import 'picking_export_folder_api.dart';
import 'picking_export_folder_native.dart'
    if (dart.library.html) 'picking_export_folder_web.dart'
    as platform;
export 'picking_export_folder_api.dart';

class PickingExportDestination {
  final String ticket;
  final bool download;
  const PickingExportDestination(this.ticket, {this.download = false});
}

class PickingExportFolders extends ChangeNotifier {
  static final shared = PickingExportFolders(
    platform.createExportFolderBackend(),
  );
  final PickingExportFolderBackend backend;
  PickingExportFolders(this.backend);
  bool ready = false, supported = false, busy = false;
  String folderName = '', error = '';
  Future<void>? _loading;
  bool get isWeb => backend.isWeb;
  Future<void> load() => _loading ??= _load();
  Future<void> _load() async {
    try {
      final result = await backend.load();
      supported = result.supported;
      folderName = result.name;
    } on ExportFolderException catch (e) {
      error = e.message;
      supported = true;
    } finally {
      ready = true;
      notifyListeners();
    }
  }

  Future<bool> choose() async {
    if (!ready || busy) return false;
    busy = true;
    notifyListeners();
    try {
      final result = await backend.choose();
      if (result.cancelled) return false;
      folderName = result.name;
      error = '';
      return true;
    } finally {
      busy = false;
      notifyListeners();
    }
  }

  Future<PickingExportDestination?> begin(
    String date,
    String branch, {
    bool downloadOnly = false,
  }) async {
    if (!ready || busy) {
      throw const ExportFolderException(
        'busy',
        'Another export is in progress or the folder is loading. Please wait.',
      );
    }
    busy = true;
    notifyListeners();
    try {
      if (!isWeb || downloadOnly) {
        return const PickingExportDestination('', download: true);
      }
      final result = await backend.begin(date, branch);
      if (result.cancelled) {
        busy = false;
        notifyListeners();
        return null;
      }
      folderName = result.name;
      error = '';
      return PickingExportDestination(result.ticket);
    } catch (_) {
      busy = false;
      notifyListeners();
      rethrow;
    }
  }

  Future<String?> save(
    PickingExportDestination destination,
    Uint8List bytes,
    String name,
  ) async {
    if (destination.download) {
      return await savePickingExcel(bytes, name) ? name : null;
    }
    final result = await backend.save(destination.ticket, bytes, name);
    return result.path;
  }

  Future<void> end(PickingExportDestination destination) async {
    try {
      if (!destination.download) await backend.end(destination.ticket);
    } catch (_) {
      error = 'Refresh this page before the next export.';
    } finally {
      busy = false;
      notifyListeners();
    }
  }
}
