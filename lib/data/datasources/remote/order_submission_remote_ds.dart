import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:uuid/uuid.dart';

import '../../../domain/entities/order_submission_snapshot.dart';

abstract class OrderSubmissionPendingStore {
  Future<String?> read(String key);
  Future<void> write(String key, String value);
  Future<void> remove(String key);
}

class _PreferencesStore implements OrderSubmissionPendingStore {
  @override
  Future<String?> read(String key) async =>
      (await SharedPreferences.getInstance()).getString(key);

  @override
  Future<void> write(String key, String value) async {
    if (!await (await SharedPreferences.getInstance()).setString(key, value)) {
      throw StateError(
        'The submission could not be saved safely. Please retry.',
      );
    }
  }

  @override
  Future<void> remove(String key) async {
    await (await SharedPreferences.getInstance()).remove(key);
  }
}

/// One durable request per account/branch/cycle. A lost response is recovered
/// with its original UUID and review token before another review or reset.
class OrderSubmissionRemoteDs {
  final SupabaseClient client;
  final OrderSubmissionPendingStore pending;
  final String? Function() actorId;
  final Duration? requestTimeout;

  OrderSubmissionRemoteDs(
    this.client, {
    OrderSubmissionPendingStore? pending,
    String? Function()? actorId,
    this.requestTimeout,
  }) : pending = pending ?? _PreferencesStore(),
       actorId = actorId ?? (() => client.auth.currentUser?.id);

  String _key(String date, String branch) {
    final actor = actorId();
    if (actor == null) throw StateError('Please sign in again.');
    return 'order_submit_v1:${Uri.encodeComponent(actor)}:$date:${Uri.encodeComponent(branch)}';
  }

  Future<dynamic> _rpc(String name, Map<String, dynamic> params) async {
    final request = client.rpc(name, params: params);
    final timeout = requestTimeout;
    return timeout == null ? await request : await request.timeout(timeout);
  }

  bool _definitive(PostgrestException error) =>
      error.code == 'PT409' || error.code == '22023';

  Future<void> _send(String key, Map<String, dynamic> intent) async {
    final params = Map<String, dynamic>.from(intent['params'] as Map);
    try {
      final raw = await _rpc('submit_order_saved_drafts', params);
      final result = Map<String, dynamic>.from(raw as Map);
      if (result['request_id'] != params['p_request_id'] ||
          result['run_date'] != params['p_run_date'] ||
          result['branch'] != params['p_branch'] ||
          result['status'] != 'submitted' ||
          result['applied_count'] != intent['draft_count']) {
        throw const FormatException(
          'The submission response is unconfirmed. Retry to check its saved result.',
        );
      }
      await pending.remove(key);
    } on PostgrestException catch (error) {
      if (_definitive(error)) await pending.remove(key);
      rethrow;
    }
  }

  Future<OrderSubmissionSnapshot> prepare({
    required String runDate,
    required String branch,
  }) async {
    final key = _key(runDate, branch);
    final frozen = await pending.read(key);
    if (frozen != null) {
      await _send(key, Map<String, dynamic>.from(jsonDecode(frozen) as Map));
    }
    final raw = await _rpc('get_order_submission_drafts', {
      'p_run_date': runDate,
      'p_branch': branch,
    });
    return OrderSubmissionSnapshot.fromMap(
      Map<String, dynamic>.from(raw as Map),
      runDate: runDate,
      branch: branch,
    );
  }

  Future<OrderSubmissionSnapshot> reset(
    OrderSubmissionSnapshot snapshot,
    List<String> itemCodes,
  ) async {
    if (await pending.read(_key(snapshot.runDate, snapshot.branch)) != null) {
      throw StateError(
        'The last submission is unconfirmed. Check it before changing saved edits.',
      );
    }
    final raw = await client.rpc(
      'reset_order_submission_drafts',
      params: {
        'p_run_date': snapshot.runDate,
        'p_branch': snapshot.branch,
        'p_review_token': snapshot.reviewToken,
        'p_item_codes': itemCodes,
      },
    );
    return OrderSubmissionSnapshot.fromMap(
      Map<String, dynamic>.from(raw as Map),
      runDate: snapshot.runDate,
      branch: snapshot.branch,
    );
  }

  Future<void> submit(OrderSubmissionSnapshot snapshot) async {
    final key = _key(snapshot.runDate, snapshot.branch);
    final frozen = await pending.read(key);
    if (frozen != null) {
      await _send(key, Map<String, dynamic>.from(jsonDecode(frozen) as Map));
      return;
    }
    final intent = {
      'draft_count': snapshot.drafts.length,
      'params': {
        'p_run_date': snapshot.runDate,
        'p_branch': snapshot.branch,
        'p_review_token': snapshot.reviewToken,
        'p_request_id': const Uuid().v4(),
      },
    };
    await pending.write(key, jsonEncode(intent));
    await _send(key, intent);
  }
}
