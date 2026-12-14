import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:mobile_order_picking/domain/mobile_order_repository.dart';
import 'package:mobile_order_picking/domain/verification_account_access.dart';
import 'package:mobile_order_picking/domain/offline_picking.dart';
import 'package:mobile_order_picking/domain/entities.dart';
import 'package:mobile_order_picking/presentation/bloc/mobile_order_bloc.dart';
import 'package:mobile_order_picking/presentation/pages/app_shell.dart';
import 'package:mobile_order_picking/verification/verification_controller.dart';
import 'blind_verification_test.dart' show Gateway;

class ScannerAccountRepository extends Fake
    implements
        MobileOrderRepository,
        VerificationAccountAccess,
        OfflinePicking {
  bool signedIn = true;
  int profiles = 0, preparationCalls = 0, restores = 0, logouts = 0;
  @override
  bool get verificationOnly => signedIn;
  @override
  Session? get currentSession => signedIn
      ? Session(
          accessToken: 'test',
          tokenType: 'bearer',
          user: User(
            id: 'scanner',
            appMetadata: {},
            userMetadata: {},
            aud: 'authenticated',
            createdAt: '2026-01-01T00:00:00Z',
          ),
        )
      : null;
  @override
  Future<void> loadCachedAccountAccess() async {
    profiles++;
  }

  @override
  Future<void> signIn({required String email, required String password}) async {
    signedIn = true;
  }

  @override
  Future<void> signOut() async {
    signedIn = false;
    logouts++;
  }

  @override
  Future<void> ensureAllowedUser() async {}
  @override
  Future<Map<String, dynamic>?> resumeOffline() async {
    restores++;
    return null;
  }

  @override
  Future<List<BranchOption>> fetchBranchesForDate(DateTime date) async {
    preparationCalls++;
    return [];
  }
}

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));
  test(
    'scanner startup skips old preparation restoration and refuses preparation navigation',
    () async {
      final repo = ScannerAccountRepository();
      final bloc = MobileOrderBloc(repo);
      bloc.add(AppStarted());
      await bloc.stream.firstWhere(
        (s) => s.status == MobileOrderStatus.verificationOnly,
      );
      bloc.add(BranchesRequested(date: DateTime.now()));
      bloc.add(BranchSelected('A'));
      await Future<void>.delayed(const Duration(milliseconds: 40));
      expect(bloc.state.status, MobileOrderStatus.verificationOnly);
      expect(repo.restores, 0);
      expect(repo.preparationCalls, 0);
      bloc.add(LogoutRequested());
      await bloc.stream.firstWhere(
        (s) => s.status == MobileOrderStatus.unauthenticated,
      );
      expect(repo.logouts, 1);
      await bloc.close();
    },
  );
  test(
    'scanner login enters verification without fetching preparation directory',
    () async {
      final repo = ScannerAccountRepository()..signedIn = false;
      final bloc = MobileOrderBloc(repo);
      bloc.add(
        LoginSubmitted(email: 'scanner@example.com', password: 'secret'),
      );
      await bloc.stream.firstWhere(
        (s) => s.status == MobileOrderStatus.verificationOnly,
      );
      expect(repo.preparationCalls, 0);
      expect(bloc.state.branches, isEmpty);
      await bloc.close();
    },
  );
  testWidgets(
    'mobile scanner account opens identity first with no work-mode or preparation choice',
    (t) async {
      final repo = ScannerAccountRepository();
      final bloc = MobileOrderBloc(repo);
      final gateway = Gateway();
      await t.pumpWidget(
        BlocProvider.value(
          value: bloc,
          child: MaterialApp(
            home: AppShell(
              verificationFactory: () =>
                  VerificationController(gateway, '2026-12-10'),
            ),
          ),
        ),
      );
      bloc.add(AppStarted());
      await t.pumpAndSettle();
      expect(find.text('Who is scanning?'), findsOneWidget);
      expect(find.text('Order Preparation'), findsNothing);
      expect(find.text('Choose your work'), findsNothing);
      expect(repo.preparationCalls, 0);
      expect(repo.restores, 0);
      await t.pumpWidget(const SizedBox());
      await t.runAsync(bloc.close);
      await gateway.events.close();
    },
  );
}
