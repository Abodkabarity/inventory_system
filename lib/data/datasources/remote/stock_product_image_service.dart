import 'dart:convert';
import 'dart:typed_data';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import '../../../core/config/supabase_config.dart';

enum PhotoAction { refresh, add, replace, primary, delete }

typedef GalleryResult = ({List<String> images, String outcome});
typedef GalleryTransport =
    Future<Map<String, dynamic>> Function(
      String sku,
      PhotoAction action,
      List<String> order,
      String? target,
      Uint8List? bytes,
    );

/// Resolves archived galleries independently of stock/detail queries.
class StockProductImageService {
  static final _services = Expando<StockProductImageService>();
  static StockProductImageService forClient(SupabaseClient client) =>
      _services[client] ??= StockProductImageService(
        scope: () => client.auth.currentUser?.id ?? 'signed-out',
        lookup: (sku) async => Map<String, dynamic>.from(
          (await client.functions.invoke(
                'stock-product-gallery',
                body: {'sku': sku},
              )).data
              as Map,
        ),
        transport: (sku, action, order, target, bytes) async {
          final response = await client.functions.invoke(
            'stock-product-gallery',
            body:
                bytes ??
                {
                  'sku': sku,
                  'action': action.name,
                  'target': ?target,
                  if (target != null) 'expected': order,
                },
            headers: bytes == null
                ? null
                : {
                    'Content-Type': 'application/octet-stream',
                    'x-item-code': sku,
                    'x-replace-image': ?target,
                    if (target != null) 'x-gallery-order': order.join(','),
                  },
          );
          return Map<String, dynamic>.from(response.data as Map);
        },
        upload: (sku, bytes) async => Map<String, dynamic>.from(
          (await client.functions.invoke(
                'stock-product-gallery',
                body: bytes,
                headers: {
                  'Content-Type': 'application/octet-stream',
                  'x-item-code': sku,
                },
              )).data
              as Map,
        ),
      );
  final Future<Map<String, dynamic>> Function(String) lookup;
  final Future<Map<String, dynamic>> Function(String, Uint8List)? upload;
  final String Function()? scope;
  final GalleryTransport? transport;
  final _editing = <String, Object>{};
  final _pending = <String, Future<List<String>>>{};
  final _cache = <String, Map<String, dynamic>>{};
  Future<void>? _ready;
  SharedPreferences? _preferences;
  String? _activeScope;
  String get _key => 'stock_product_images_v3_${_activeScope ?? 'default'}';
  StockProductImageService({
    required this.lookup,
    this.upload,
    this.scope,
    this.transport,
  });
  Future<void> _restore() async {
    try {
      _preferences = await SharedPreferences.getInstance();
      final saved = jsonDecode(_preferences!.getString(_key) ?? '{}') as Map;
      for (final entry in saved.entries.take(250)) {
        _cache[entry.key.toString()] = Map<String, dynamic>.from(entry.value);
      }
    } catch (_) {
      /* In-memory caching remains available. */
    }
  }

  void _checkScope() {
    final current = scope?.call() ?? 'default';
    if (current == _activeScope) return;
    _activeScope = current;
    _cache.clear();
    _pending.clear();
    _editing.clear();
    _ready = null;
  }

  Future<String?> resolve(String sku) async {
    final images = await gallery(sku);
    return images.isEmpty ? null : images.first;
  }

  Future<List<String>> gallery(String rawSku) {
    _checkScope();
    final sku = rawSku.trim();
    if (!RegExp(r'^[A-Za-z0-9][A-Za-z0-9._-]{0,63}$').hasMatch(sku)) {
      return Future.value(const []);
    }
    final current = _pending[sku];
    if (current != null) return current;
    late Future<List<String>> task;
    task = _resolve(sku, () => identical(_pending[sku], task)).whenComplete(() {
      if (identical(_pending[sku], task)) _pending.remove(sku);
    });
    return _pending[sku] = task;
  }

  static bool validImage(String? image) {
    final uri = Uri.tryParse(image ?? '');
    if (uri == null || uri.scheme != 'https') return false;
    final storageHost = Uri.tryParse(SupabaseConfig.supabaseUrl)?.host;
    final host = (storageHost?.isNotEmpty ?? false)
        ? storageHost!
        : 'rzvxjkbraufqbfhvftcy.supabase.co';
    return (uri.host == host &&
            uri.path.startsWith(
              '/storage/v1/object/sign/stock-product-images/',
            ) &&
            uri.queryParameters.containsKey('token')) ||
        (uri.host == 'alainpharmacy-ae.gumlet.io' &&
            uri.path.startsWith('/media/catalog/product/') &&
            !uri.path.toLowerCase().contains('placeholder'));
  }

  List<String> _images(Map<String, dynamic> result) => <String>{
    for (final value in (result['images'] as List? ?? [result['image_url']]))
      if (value is String && validImage(value)) value,
  }.toList(growable: false);
  Future<void> _save(String sku, List<String> images, Duration ttl) async {
    _cache.remove(sku);
    if (_cache.length >= 250) _cache.remove(_cache.keys.first);
    _cache[sku] = {
      'images': images,
      'until': DateTime.now().add(ttl).millisecondsSinceEpoch,
    };
    try {
      await _preferences?.setString(_key, jsonEncode(_cache));
    } catch (_) {
      /* Browser storage optional. */
    }
  }

  Future<List<String>> _resolve(String sku, bool Function() current) async {
    final requestScope = _activeScope;
    await (_ready ??= _restore());
    if (!current()) return _cached(sku);
    final saved = _cache[sku];
    if (saved != null &&
        (saved['until'] as num? ?? 0) > DateTime.now().millisecondsSinceEpoch) {
      return (saved['images'] as List? ?? [])
          .whereType<String>()
          .where(validImage)
          .toList();
    }
    try {
      final result = await lookup(sku).timeout(const Duration(seconds: 30));
      if (result['sku'] != sku) {
        throw StateError('Unexpected product image response');
      }
      final images = _images(result);
      if (!current()) return _cached(sku);
      if (_activeScope == requestScope) {
        if (result['status'] == 'found' && images.isNotEmpty) {
          final seconds = (result['expires_in'] as num? ?? 86400).toInt().clamp(
            1,
            60,
          );
          await _save(sku, images, Duration(seconds: seconds));
        } else if (result['status'] == 'not_found') {
          await _save(sku, const [], const Duration(minutes: 1));
        }
      }
      return _activeScope == requestScope ? images : const [];
    } catch (_) {
      return const [];
    }
  }

  List<String> _cached(String sku) =>
      (_cache[sku]?['images'] as List? ?? const [])
          .whereType<String>()
          .where(validImage)
          .toList();

  static String photoId(String sku, String url) {
    final path = Uri.parse(url).pathSegments;
    if (!validImage(url) ||
        path.length < 2 ||
        path[path.length - 2] != sku ||
        !RegExp(
          r'^[0-9a-f]{64}\.(jpg|png|webp|gif|avif)$',
        ).hasMatch(path.last)) {
      throw StateError('Refresh the photos before editing.');
    }
    return path.last.split('.').first;
  }

  Future<GalleryResult> manage(
    String sku,
    PhotoAction action,
    List<String> photos,
    int index, {
    Uint8List? bytes,
  }) async {
    _checkScope();
    final owner = _activeScope;
    final send = transport;
    if (send == null) throw StateError('Gallery editing unavailable');
    final binary = action == PhotoAction.add || action == PhotoAction.replace;
    if (binary != (bytes != null) ||
        (bytes != null && (bytes.isEmpty || bytes.length > 10485760))) {
      throw StateError('Choose an image up to 10 MB.');
    }
    final targeted = action != PhotoAction.add && action != PhotoAction.refresh;
    final order = targeted
        ? photos.map((url) => photoId(sku, url)).toList()
        : <String>[];
    final token = _editing[sku] = Object();
    bool valid() =>
        _activeScope == owner &&
        (scope?.call() ?? 'default') == owner &&
        identical(_editing[sku], token);
    try {
      await (_ready ??= _restore());
      if (!valid()) throw StateError('Gallery changed');
      final result = await send(
        sku,
        action,
        order,
        targeted ? order[index] : null,
        bytes,
      ).timeout(const Duration(seconds: 60));
      final images = _images(result);
      final outcome = result['outcome'];
      if (!valid() ||
          result['sku'] != sku ||
          !const ['ok', 'duplicate', 'stale'].contains(outcome) ||
          result['images'] is! List ||
          images.length != (result['images'] as List).length ||
          images.map((url) => photoId(sku, url)).toSet().length !=
              images.length ||
          (images.isEmpty && result['status'] != 'not_found')) {
        throw StateError('Invalid gallery response');
      }
      _pending.remove(sku);
      await _save(sku, images, const Duration(minutes: 1));
      if (!valid()) throw StateError('Gallery changed');
      return (images: images, outcome: outcome as String);
    } finally {
      if (identical(_editing[sku], token)) _editing.remove(sku);
    }
  }

  Future<List<String>> addImage(String sku, Uint8List bytes) async {
    _checkScope();
    await (_ready ??= _restore());
    if (bytes.isEmpty || bytes.length > 10 * 1024 * 1024) {
      throw StateError('Choose an image under 10 MB.');
    }
    if (upload == null) throw StateError('Image upload is unavailable.');
    final result = await upload!(
      sku,
      bytes,
    ).timeout(const Duration(seconds: 60));
    final images = _images(result);
    if (result['sku'] != sku || images.isEmpty) {
      throw StateError('The image could not be saved. Please retry.');
    }
    _pending.remove(sku);
    await _save(sku, images, const Duration(minutes: 1));
    return images;
  }
}
