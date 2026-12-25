import 'package:supabase_flutter/supabase_flutter.dart';
import '../../domain/entities/additional_routing_settings.dart';

abstract interface class AdditionalRoutingRepository {
  Future<AdditionalRoutingSettings> load();
  Future<AdditionalRoutingSettings> save(AdditionalRoutingSettings settings);
}

class SupabaseAdditionalRoutingRepository
    implements AdditionalRoutingRepository {
  SupabaseAdditionalRoutingRepository(this.client);
  final SupabaseClient client;
  @override
  Future<AdditionalRoutingSettings> load() async =>
      AdditionalRoutingSettings.fromJson(
        Map<String, dynamic>.from(
          await client.rpc('get_additional_order_day_settings'),
        ),
      );
  @override
  Future<AdditionalRoutingSettings> save(
    AdditionalRoutingSettings settings,
  ) async {
    if (settings.error != null) throw FormatException(settings.error!);
    final data = await client.rpc(
      'save_additional_order_day_settings',
      params: {
        'p_expected_revision': settings.revision,
        'p_schedule': settings.schedule,
      },
    );
    return AdditionalRoutingSettings.fromJson(Map<String, dynamic>.from(data));
  }
}
