import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'core/app_theme.dart';
import 'core/supabase_config.dart';
import 'data/mobile_order_local_data_source.dart';
import 'data/mobile_order_remote_data_source.dart';
import 'data/mobile_order_repository_impl.dart';
import 'domain/mobile_order_repository.dart';
import 'presentation/bloc/mobile_order_bloc.dart';
import 'presentation/pages/app_shell.dart';
import 'updates/android_updates.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await Supabase.initialize(
    url: SupabaseConfig.supabaseUrl,
    publishableKey: SupabaseConfig.anonKey,
  );

  final repository = MobileOrderRepositoryImpl(
    MobileOrderRemoteDataSource(Supabase.instance.client),
    MobileOrderLocalDataSource(),
  );

  AndroidUpdates? updates;
  if (!kIsWeb && defaultTargetPlatform == TargetPlatform.android) {
    try {
      updates = AndroidUpdates(
        SupabaseUpdateSource(
          Supabase.instance.client,
          SupabaseConfig.supabaseUrl,
        ),
        AndroidUpdatePlatform(),
        await SharedPreferences.getInstance().timeout(
          const Duration(seconds: 3),
        ),
      );
    } catch (error) {
      debugPrint('Update preferences unavailable (${error.runtimeType}).');
    }
  }
  runApp(MobileOrderPickingApp(repository: repository, updates: updates));
}

class MobileOrderPickingApp extends StatelessWidget {
  final MobileOrderRepository repository;
  final AndroidUpdates? updates;

  const MobileOrderPickingApp({
    super.key,
    required this.repository,
    this.updates,
  });

  @override
  Widget build(BuildContext context) {
    return RepositoryProvider.value(
      value: repository,
      child: BlocProvider(
        create: (_) => MobileOrderBloc(repository)..add(AppStarted()),
        child: MaterialApp(
          debugShowCheckedModeBanner: false,
          title: 'Store Picking',
          theme: AppTheme.light(),
          home: AppShell(updates: updates),
        ),
      ),
    );
  }
}
