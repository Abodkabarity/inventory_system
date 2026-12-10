import 'dart:convert';
import 'package:shared_preferences/shared_preferences.dart';
import 'correction_attempt.dart';

class CorrectionRecoveryStore {
  final String? Function() userId;
  CorrectionRecoveryStore(this.userId);
  String _prefix(String line) {
    final uid = userId();
    if (uid == null) throw StateError('Sign in before saving.');
    return 'store_pick_correction_v1:$uid:$line:';
  }

  Future<CorrectionAttempt?> pending(String line) async {
    final prefix = _prefix(line), prefs = await SharedPreferences.getInstance();
    await prefs.reload();
    final attempts = <CorrectionAttempt>[];
    for (final key in prefs.getKeys().where((k) => k.startsWith(prefix))) {
      final raw = prefs.getString(key);
      if (raw == null) continue;
      final a = CorrectionAttempt.fromJson(
        Map<String, dynamic>.from(jsonDecode(raw) as Map),
      );
      if (a.item.lineId != line || key != '$prefix${a.requestId}') {
        throw const FormatException('Saved request does not match this item.');
      }
      attempts.add(a);
    }
    attempts.sort((a, b) => a.createdAt.compareTo(b.createdAt));
    return attempts.isEmpty ? null : attempts.first;
  }

  Future<void> remember(CorrectionAttempt a) async {
    final key = '${_prefix(a.item.lineId!)}${a.requestId}',
        prefs = await SharedPreferences.getInstance();
    if (!await prefs.setString(key, jsonEncode(a.toJson()))) {
      throw StateError('Could not prepare this save.');
    }
  }

  Future<void> clear(String line, String requestId) async {
    final key = '${_prefix(line)}$requestId',
        prefs = await SharedPreferences.getInstance();
    await prefs.remove(key);
  }
}
