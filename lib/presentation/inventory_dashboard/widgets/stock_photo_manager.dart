import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';

import '../../../data/datasources/remote/stock_product_image_service.dart';

/// Only provided by editable Overview, never by View or Zone.
class StockPhotoAccess extends InheritedWidget {
  final StockProductImageService service;
  final String name;
  const StockPhotoAccess({
    super.key,
    required this.service,
    required this.name,
    required super.child,
  });
  static StockPhotoAccess? of(BuildContext context) =>
      context.getInheritedWidgetOfExactType<StockPhotoAccess>();
  @override
  bool updateShouldNotify(StockPhotoAccess oldWidget) =>
      service != oldWidget.service || name != oldWidget.name;
}

class StockPhotoManager extends StatefulWidget {
  final String sku, name;
  final List<String> initial;
  final StockProductImageService service;
  final ValueChanged<List<String>> onChange;
  const StockPhotoManager({
    super.key,
    required this.sku,
    required this.name,
    required this.initial,
    required this.service,
    required this.onChange,
  });
  @override
  State<StockPhotoManager> createState() => _StockPhotoManagerState();
}

const _ink = Color(0xFF132C49),
    _muted = Color(0xFF586B84),
    _blue = Color(0xFF145EC9),
    _line = Color(0xFFDFE6EF),
    _red = Color(0xFFB72D3C),
    _pale = Color(0xFFEAF3FF);

class _StockPhotoManagerState extends State<StockPhotoManager> {
  final _transform = TransformationController();
  final _scroll = ScrollController();
  late List<String> _photos = widget.initial;
  int _index = 0;
  String? _progress = 'Checking photos…', _notice;
  bool _warning = false;
  bool get _busy => _progress != null;
  bool get _website =>
      _photos.any((url) => Uri.parse(url).host == 'alainpharmacy-ae.gumlet.io');
  @override
  void initState() {
    super.initState();
    _refresh();
  }

  @override
  void dispose() {
    _transform.dispose();
    _scroll.dispose();
    super.dispose();
  }

  void _finish(String? message, {bool warning = false}) {
    if (mounted) {
      setState(() {
        _progress = null;
        _notice = message;
        _warning = warning;
      });
    }
  }

  void _select(int index) {
    _transform.value = Matrix4.identity();
    setState(() {
      _index = index;
      if (!_busy && !_website) {
        _notice = null;
        _warning = false;
      }
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_scroll.hasClients) return;
      final start = index * 80.0;
      final pos = _scroll.position;
      if (start < pos.pixels ||
          start + 72 > pos.pixels + pos.viewportDimension) {
        _scroll.animateTo(
          (start - 20).clamp(0.0, pos.maxScrollExtent),
          duration: const Duration(milliseconds: 180),
          curve: Curves.easeOut,
        );
      }
    });
  }

  Future<String> _save(PhotoAction action, [Uint8List? bytes]) async {
    final result = await widget.service.manage(
      widget.sku,
      action,
      _photos,
      _index,
      bytes: bytes,
    );
    if (!mounted) return result.outcome;
    if (action == PhotoAction.refresh && _website && result.images.isEmpty) {
      return 'importing';
    }
    _photos = result.images;
    final index = switch (action) {
      PhotoAction.primary => 0,
      PhotoAction.add when result.outcome == 'ok' => _photos.length - 1,
      _ => _index,
    };
    _select(_photos.isEmpty ? 0 : index.clamp(0, _photos.length - 1));
    widget.onChange(_photos);
    return result.outcome;
  }

  Future<void> _refresh() async {
    setState(() => _progress = 'Checking photos…');
    try {
      final result = await _save(PhotoAction.refresh);
      if (result == 'importing') {
        _finish(
          'Website preview. Refresh after the photos finish importing.',
          warning: true,
        );
      } else {
        _finish(null);
      }
    } catch (_) {
      _finish(
        'Could not refresh photos. Check your connection and retry.',
        warning: true,
      );
    }
  }

  Future<void> _change(PhotoAction action) async {
    if (_busy) return;
    final deleting = action == PhotoAction.delete;
    if (deleting) {
      final approved = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          backgroundColor: Colors.white,
          title: const Text('Delete photo?'),
          scrollable: true,
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              SizedBox(height: 110, child: _image(_photos[_index])),
              const SizedBox(height: 16),
              Text(
                _photos.length == 1
                    ? 'This product will have no photos.'
                    : _index == 0
                    ? 'The next photo will become the primary photo.'
                    : 'This will remove photo ${_index + 1} from this product.',
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Cancel'),
            ),
            FilledButton(
              style: FilledButton.styleFrom(backgroundColor: _red),
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('Delete photo'),
            ),
          ],
        ),
      );
      if (!mounted || approved != true) return;
    }
    setState(
      () =>
          _progress = deleting ? 'Deleting photo…' : 'Updating primary photo…',
    );
    try {
      final outcome = await _save(action);
      if (outcome == 'stale') {
        return _finish(
          'Photos changed elsewhere. Review the updated gallery.',
          warning: true,
        );
      }
      _finish(deleting ? 'Photo deleted' : 'Primary photo updated');
    } catch (_) {
      _finish(
        'Could not confirm the change. Refresh and try again.',
        warning: true,
      );
    }
  }

  Future<void> _pick({bool replace = false}) async {
    if (_busy) return;
    setState(() => _progress = 'Choosing photos…');
    try {
      final selection = await FilePicker.platform.pickFiles(
        type: FileType.custom,
        allowedExtensions: const ['jpg', 'jpeg', 'png', 'webp', 'gif', 'avif'],
        withData: true,
        allowMultiple: !replace,
        readSequential: true,
      );
      if (!mounted || selection == null || selection.files.isEmpty) {
        return _finish(null);
      }
      final files = selection.files;
      int saved = 0, duplicates = 0, failed = 0;
      String? firstError;
      for (final file in files) {
        if (!mounted) return;
        setState(
          () => _progress = replace
              ? 'Replacing photo…'
              : 'Uploading ${saved + duplicates + failed + 1} of ${files.length}…',
        );
        final bytes = file.bytes;
        if (file.size > 10485760 || bytes == null || bytes.isEmpty) {
          firstError ??= file.size > 10485760
              ? '${file.name} exceeds 10 MB.'
              : 'Could not read ${file.name}.';
          failed++;
          continue;
        }
        try {
          final result = await _save(
            replace ? PhotoAction.replace : PhotoAction.add,
            bytes,
          );
          if (result == 'stale') {
            return _finish(
              'Photos changed elsewhere. Review the updated gallery.',
              warning: true,
            );
          }
          if (result == 'duplicate') {
            duplicates++;
          } else {
            saved++;
          }
        } catch (_) {
          firstError ??= 'Check ${file.name} and your connection.';
          failed++;
        }
        if (replace) break;
      }
      _finish(
        [
          if (saved > 0)
            replace
                ? 'Photo replaced'
                : '$saved ${saved == 1 ? 'photo' : 'photos'} added',
          if (duplicates > 0) '$duplicates already in gallery',
          if (failed > 0) '$failed failed. $firstError',
        ].join(' · '),
        warning: failed > 0 || duplicates > 0,
      );
    } catch (_) {
      _finish(
        'Could not open the selected files. Please retry.',
        warning: true,
      );
    }
  }

  Widget _image(String url) => Image.network(
    url,
    fit: BoxFit.contain,
    webHtmlElementStrategy: WebHtmlElementStrategy.fallback,
    errorBuilder: (_, _, _) =>
        const Center(child: Icon(Icons.broken_image_outlined, color: _muted)),
    frameBuilder: (_, child, frame, sync) => frame != null || sync
        ? child
        : const Center(
            child: SizedBox.square(
              dimension: 20,
              child: CircularProgressIndicator(strokeWidth: 2),
            ),
          ),
  );

  void _zoom(double factor, Size size) {
    final matrix = _transform.value;
    final current = matrix.getMaxScaleOnAxis();
    final scale = (current * factor).clamp(1.0, 6.0);
    final center = size.center(Offset.zero);
    _transform.value = scale == 1
        ? Matrix4.identity()
        : (Matrix4.identity()
            ..setEntry(0, 0, scale)
            ..setEntry(1, 1, scale)
            ..setEntry(
              0,
              3,
              center.dx - (center.dx - matrix.storage[12]) * scale / current,
            )
            ..setEntry(
              1,
              3,
              center.dy - (center.dy - matrix.storage[13]) * scale / current,
            ));
  }

  Widget _preview() {
    if (_photos.isEmpty) {
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(
              Icons.add_photo_alternate_outlined,
              size: 50,
              color: _blue,
            ),
            const SizedBox(height: 12),
            const Text(
              'No photos yet',
              style: TextStyle(
                color: _ink,
                fontSize: 18,
                fontWeight: FontWeight.w700,
              ),
            ),
            if (!_busy)
              TextButton(onPressed: _pick, child: const Text('Choose photos')),
          ],
        ),
      );
    }
    return Column(
      children: [
        Expanded(
          child: Row(
            children: [
              if (_photos.length > 1)
                IconButton(
                  tooltip: 'Previous photo',
                  onPressed: _busy || _index == 0
                      ? null
                      : () => _select(_index - 1),
                  icon: const Icon(Icons.chevron_left),
                ),
              Expanded(
                child: LayoutBuilder(
                  builder: (_, box) => Stack(
                    fit: StackFit.expand,
                    children: [
                      InteractiveViewer(
                        transformationController: _transform,
                        maxScale: 6,
                        child: Padding(
                          padding: const EdgeInsets.only(bottom: 54),
                          child: SizedBox.expand(
                            child: _image(_photos[_index]),
                          ),
                        ),
                      ),
                      Positioned(
                        bottom: 6,
                        left: 0,
                        right: 0,
                        child: Center(
                          child: Material(
                            elevation: 0,
                            shadowColor: Colors.black26,
                            color: Colors.white,
                            shape: const StadiumBorder(
                              side: BorderSide(color: _line),
                            ),
                            child: ValueListenableBuilder<Matrix4>(
                              valueListenable: _transform,
                              builder: (_, matrix, _) {
                                final scale = matrix.getMaxScaleOnAxis();
                                return FittedBox(
                                  fit: BoxFit.scaleDown,
                                  child: Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      IconButton(
                                        tooltip: 'Zoom out',
                                        onPressed: scale > 1
                                            ? () => _zoom(1 / 1.5, box.biggest)
                                            : null,
                                        icon: const Icon(
                                          Icons.remove,
                                          size: 18,
                                        ),
                                      ),
                                      TextButton(
                                        onPressed: () => _transform.value =
                                            Matrix4.identity(),
                                        child: Text(
                                          '${(scale * 100).round()}%',
                                          style: const TextStyle(color: _ink),
                                        ),
                                      ),
                                      IconButton(
                                        tooltip: 'Zoom in',
                                        onPressed: scale < 6
                                            ? () => _zoom(1.5, box.biggest)
                                            : null,
                                        icon: const Icon(Icons.add, size: 18),
                                      ),
                                    ],
                                  ),
                                );
                              },
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              if (_photos.length > 1)
                IconButton(
                  tooltip: 'Next photo',
                  onPressed: _busy || _index == _photos.length - 1
                      ? null
                      : () => _select(_index + 1),
                  icon: const Icon(Icons.chevron_right),
                ),
            ],
          ),
        ),
        const SizedBox(height: 12),
        SizedBox(
          height: 86,
          child: Scrollbar(
            controller: _scroll,
            thumbVisibility: true,
            child: ListView.separated(
              padding: const EdgeInsets.only(bottom: 14),
              shrinkWrap: true,
              controller: _scroll,
              scrollDirection: Axis.horizontal,
              itemCount: _photos.length,
              separatorBuilder: (_, _) => const SizedBox(width: 8),
              itemBuilder: (_, i) => Tooltip(
                message: i == 0 ? 'Primary photo' : 'Photo ${i + 1}',
                child: InkWell(
                  key: ValueKey('photo-$i'),
                  borderRadius: BorderRadius.circular(12),
                  onTap: _busy ? null : () => _select(i),
                  child: Container(
                    width: 72,
                    decoration: BoxDecoration(
                      color: Colors.white,
                      border: Border.all(
                        color: _index == i ? _blue : _line,
                        width: _index == i ? 2 : 1,
                      ),
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: Stack(
                      fit: StackFit.expand,
                      children: [
                        Padding(
                          padding: const EdgeInsets.all(6),
                          child: _image(_photos[i]),
                        ),
                        if (i == 0)
                          const Positioned(
                            top: 2,
                            left: 2,
                            child: CircleAvatar(
                              radius: 10,
                              backgroundColor: _blue,
                              child: Icon(
                                Icons.star_rounded,
                                size: 15,
                                color: Colors.white,
                              ),
                            ),
                          ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }

  Widget _actions() {
    final locked = _busy || _website;
    Widget button(
      String label,
      IconData icon,
      VoidCallback? press, {
      Color color = _ink,
    }) => OutlinedButton.icon(
      style: OutlinedButton.styleFrom(
        alignment: Alignment.centerLeft,
        minimumSize: const Size(0, 46),
        foregroundColor: color,
        side: const BorderSide(color: _line),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
      ),
      onPressed: press,
      icon: Icon(icon, size: 19),
      label: Text(label),
    );
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Expanded(
              child: Text(
                _photos.isEmpty
                    ? 'Product gallery'
                    : 'Photo ${_index + 1} of ${_photos.length}',
                style: const TextStyle(
                  color: _ink,
                  fontWeight: FontWeight.w700,
                  fontSize: 17,
                ),
              ),
            ),
            if (_photos.isNotEmpty && _index == 0)
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
                decoration: BoxDecoration(
                  color: _pale,
                  borderRadius: BorderRadius.circular(8),
                ),
                child: const Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(Icons.star_rounded, color: _blue, size: 16),
                    SizedBox(width: 4),
                    Text(
                      'Primary',
                      style: TextStyle(
                        fontSize: 12,
                        color: _blue,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ],
                ),
              ),
          ],
        ),
        const SizedBox(height: 9),
        Text(
          _photos.isEmpty
              ? 'The first photo you add will be the primary photo.'
              : _index == 0
              ? 'This photo appears first in Overview.'
              : 'Set this photo as primary to show it first in Overview.',
          style: const TextStyle(color: _muted, height: 1.45, fontSize: 13),
        ),
        if (_photos.isNotEmpty) ...[
          const SizedBox(height: 18),
          if (_index != 0) ...[
            button(
              'Set as primary',
              Icons.star_outline_rounded,
              locked ? null : () => _change(PhotoAction.primary),
              color: _blue,
            ),
            const SizedBox(height: 9),
          ],
          button(
            'Replace photo',
            Icons.swap_horiz_rounded,
            locked ? null : () => _pick(replace: true),
          ),
          const SizedBox(height: 9),
          button(
            'Delete',
            Icons.delete_outline_rounded,
            locked ? null : () => _change(PhotoAction.delete),
            color: _red,
          ),
        ],
        const SizedBox(height: 22),
        const Divider(height: 1, color: _line),
        const SizedBox(height: 22),
        FilledButton.icon(
          onPressed: _busy ? null : _pick,
          style: FilledButton.styleFrom(
            backgroundColor: _blue,
            foregroundColor: Colors.white,
            minimumSize: const Size(0, 48),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(10),
            ),
          ),
          icon: const Icon(Icons.add_photo_alternate_outlined, size: 20),
          label: const Text(
            'Add photos',
            style: TextStyle(fontWeight: FontWeight.w700),
          ),
        ),
        const SizedBox(height: 10),
        const Text(
          'Select one or more files · 10 MB each\nJPG, PNG, WebP, GIF or AVIF',
          textAlign: TextAlign.center,
          style: TextStyle(color: _muted, fontSize: 12, height: 1.5),
        ),
        if (_busy || _notice != null) ...[
          const SizedBox(height: 14),
          Semantics(
            liveRegion: true,
            child: Row(
              children: [
                if (_busy)
                  const SizedBox.square(
                    dimension: 16,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                else
                  Icon(
                    _warning ? Icons.info_outline : Icons.check_circle_outline,
                    size: 18,
                    color: _warning ? _red : _blue,
                  ),
                const SizedBox(width: 7),
                Expanded(
                  child: Text(
                    _progress ?? _notice!,
                    style: TextStyle(
                      fontSize: 13,
                      color: _warning && !_busy ? _red : _ink,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
      ],
    );
  }

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: !_busy,
    child: Dialog(
      key: const ValueKey('stock-photo-manager'),
      insetPadding: const EdgeInsets.all(12),
      backgroundColor: Colors.white,
      surfaceTintColor: Colors.transparent,
      clipBehavior: Clip.antiAlias,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(22)),
      child: SizedBox(
        width: 980,
        height: MediaQuery.sizeOf(context).width < 760 ? double.infinity : 630,
        child: LayoutBuilder(
          builder: (_, box) {
            final narrow = box.maxWidth < 730 || box.maxHeight < 460;
            final header = Padding(
              padding: EdgeInsets.fromLTRB(narrow ? 16 : 24, 16, 10, 16),
              child: Row(
                children: [
                  if (!narrow) ...[
                    Container(
                      width: 44,
                      height: 44,
                      decoration: BoxDecoration(
                        color: _pale,
                        borderRadius: BorderRadius.circular(13),
                      ),
                      child: const Icon(
                        Icons.photo_library_outlined,
                        color: _blue,
                      ),
                    ),
                    const SizedBox(width: 14),
                  ],
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Text(
                          'Product photos',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            color: _ink,
                            fontWeight: FontWeight.w700,
                            fontSize: 21,
                          ),
                        ),
                        const SizedBox(height: 3),
                        Tooltip(
                          message: widget.name,
                          child: Text(
                            '${widget.sku}  ·  ${widget.name}',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(color: _muted, fontSize: 13),
                          ),
                        ),
                      ],
                    ),
                  ),
                  IconButton(
                    tooltip: 'Refresh photos',
                    onPressed: _busy ? null : _refresh,
                    icon: const Icon(Icons.refresh, size: 21),
                  ),
                  IconButton(
                    tooltip: 'Close photos',
                    onPressed: _busy ? null : () => Navigator.of(context).pop(),
                    icon: const Icon(Icons.close, size: 21),
                  ),
                ],
              ),
            );
            final preview = ColoredBox(
              color: const Color(0xFFF5F8FC),
              child: Padding(
                padding: EdgeInsets.all(narrow ? 8 : 18),
                child: _preview(),
              ),
            );
            if (narrow) {
              return Column(
                children: [
                  header,
                  Expanded(
                    child: SingleChildScrollView(
                      child: Column(
                        children: [
                          SizedBox(
                            height: _photos.isEmpty ? 200 : 330,
                            child: preview,
                          ),
                          Padding(
                            padding: const EdgeInsets.all(18),
                            child: _actions(),
                          ),
                        ],
                      ),
                    ),
                  ),
                ],
              );
            }
            return Column(
              children: [
                header,
                const Divider(height: 1, color: _line),
                Expanded(
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Expanded(child: preview),
                      const VerticalDivider(width: 1, color: _line),
                      SizedBox(
                        width: 310,
                        child: SingleChildScrollView(
                          padding: const EdgeInsets.all(24),
                          child: _actions(),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            );
          },
        ),
      ),
    ),
  );
}
