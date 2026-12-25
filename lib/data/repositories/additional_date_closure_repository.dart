import 'package:supabase_flutter/supabase_flutter.dart';

import '../../domain/entities/additional_date_closure.dart';

abstract interface class AdditionalDateClosureRepository {
  Future<AdditionalDateClosures> load();
  Future<AdditionalDateClosures> create({
    required DateTime firstDay,
    required DateTime lastDay,
    required String message,
  });
  Future<AdditionalDateClosures> cancel(String id);
}

class SupabaseAdditionalDateClosureRepository
    implements AdditionalDateClosureRepository {
  const SupabaseAdditionalDateClosureRepository(this.client);

  final SupabaseClient client;

  Future<AdditionalDateClosures> _request(
    String name, [
    Map<String, dynamic>? params,
  ]) async => AdditionalDateClosures.fromJson(
    Map<String, dynamic>.from(await client.rpc(name, params: params) as Map),
  );

  @override
  Future<AdditionalDateClosures> load() =>
      _request('get_additional_date_closures');

  @override
  Future<AdditionalDateClosures> create({
    required DateTime firstDay,
    required DateTime lastDay,
    required String message,
  }) => _request('create_additional_date_closure', {
    'p_first_day': orderDayKey(firstDay),
    'p_last_day': orderDayKey(lastDay),
    'p_message': message.trim(),
  });

  @override
  Future<AdditionalDateClosures> cancel(String id) =>
      _request('cancel_additional_date_closure', {'p_id': id});
}
