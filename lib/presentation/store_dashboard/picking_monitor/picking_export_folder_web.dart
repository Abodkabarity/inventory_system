import 'dart:js_interop';
import 'dart:typed_data';
import 'picking_export_folder_api.dart';

@JS('pickingExportFolders')
external _FolderApi? get _api;

extension type _FolderApi._(JSObject _) implements JSObject {
  external JSPromise<_FolderReply> load();
  external JSPromise<_FolderReply> choose();
  external JSPromise<_FolderReply> begin(String date, String branch);
  external JSPromise<_FolderReply> save(
    String ticket,
    JSUint8Array bytes,
    String name,
  );
  external JSPromise<_FolderReply> end(String ticket);
}

extension type _FolderReply._(JSObject _) implements JSObject {
  external bool? get ok;
  external bool? get supported;
  external bool? get cancelled;
  external String? get name;
  external String? get ticket;
  external String? get path;
  external String? get code;
  external String? get message;
}

PickingExportFolderBackend createExportFolderBackend() => _BrowserFolders();

class _BrowserFolders implements PickingExportFolderBackend {
  @override
  bool get isWeb => true;
  _FolderApi get api =>
      _api ??
      (throw const ExportFolderException(
        'unsupported',
        'Folder saving needs Chrome or Edge. Refresh the app and try again.',
      ));
  Future<ExportFolderReply> decode(JSPromise<_FolderReply> request) async {
    final value = await request.toDart;
    if (value.cancelled == true) {
      return const ExportFolderReply(cancelled: true);
    }
    if (value.ok != true) {
      throw ExportFolderException(
        value.code ?? 'write',
        value.message ??
            'Could not save the file. Change the export folder and try again.',
      );
    }
    return ExportFolderReply(
      supported: value.supported ?? true,
      name: value.name ?? '',
      ticket: value.ticket ?? '',
      path: value.path ?? '',
    );
  }

  @override
  Future<ExportFolderReply> load() => _api == null
      ? Future.value(const ExportFolderReply(supported: false))
      : decode(api.load());
  @override
  Future<ExportFolderReply> choose() => decode(api.choose());
  @override
  Future<ExportFolderReply> begin(String date, String branch) =>
      decode(api.begin(date, branch));
  @override
  Future<ExportFolderReply> save(String ticket, Uint8List bytes, String name) =>
      decode(api.save(ticket, bytes.toJS, name));
  @override
  Future<void> end(String ticket) async {
    await decode(api.end(ticket));
  }
}
