import 'dart:async';

import 'package:daily_order/domain/entities/app_user.dart';
import 'package:daily_order/domain/repositories/auth_repository.dart';
import 'package:daily_order/domain/usecases/sign_in.dart';
import 'package:daily_order/domain/usecases/sign_out.dart';
import 'package:daily_order/presentation/auth/bloc/auth_bloc.dart';
import 'package:daily_order/presentation/store_dashboard/widgets/store_logout_button.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';

class LogoutRepository implements AuthRepository {
  int calls = 0;
  bool fail = false;
  Completer<void>? pending;
  @override
  Future<void> signOut() async {
    calls++;
    await pending?.future;
    if (fail) throw StateError('offline');
  }

  @override
  Future<void> signIn(String email, String password) async {}
  @override
  AppUser? getCurrentUserBasic() => null;
  @override
  Future<AppUser?> getMe() async => null;
}

Future<void> open(WidgetTester tester, LogoutRepository repository) async {
  final auth = AuthBloc(
    signIn: SignIn(repository),
    signOut: SignOut(repository),
  );
  final router = GoRouter(
    initialLocation: '/store',
    routes: [
      GoRoute(
        path: '/store',
        builder: (_, _) => const Scaffold(
          body: Center(child: SizedBox(width: 230, child: StoreLogoutButton())),
        ),
      ),
      GoRoute(
        path: '/login',
        builder: (_, _) => const Scaffold(body: Text('Sign-in page')),
      ),
    ],
  );
  addTearDown(auth.close);
  addTearDown(router.dispose);
  await tester.pumpWidget(
    BlocProvider.value(
      value: auth,
      child: MaterialApp.router(routerConfig: router),
    ),
  );
  await tester.pumpAndSettle();
}

void main() {
  testWidgets(
    'cancel preserves Store and repeated clicks open one confirmation',
    (tester) async {
      final repository = LogoutRepository();
      await open(tester, repository);
      final tap = tester
          .widget<InkWell>(
            find.descendant(
              of: find.byType(StoreLogoutButton),
              matching: find.byType(InkWell),
            ),
          )
          .onTap!;
      tap();
      tap();
      await tester.pumpAndSettle();
      expect(find.byType(AlertDialog), findsOneWidget);
      expect(
        tester.widget<AlertDialog>(find.byType(AlertDialog)).backgroundColor,
        Colors.white,
      );
      expect(repository.calls, 0);
      final confirm = tester.widget<FilledButton>(
        find.widgetWithText(FilledButton, 'Log out'),
      );
      expect(confirm.style!.foregroundColor!.resolve({}), Colors.white);
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      expect(repository.calls, 0);
      expect(find.byType(StoreLogoutButton), findsOneWidget);
      expect(find.text('Sign-in page'), findsNothing);
    },
  );

  testWidgets(
    'confirmed logout disables repeat actions and navigates only after success',
    (tester) async {
      final repository = LogoutRepository()..pending = Completer<void>();
      await open(tester, repository);
      await tester.tap(find.text('Log out'));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(FilledButton, 'Log out'));
      await tester.pump(const Duration(milliseconds: 400));
      expect(repository.calls, 1);
      expect(find.text('Logging out...'), findsOneWidget);
      expect(find.text('Sign-in page'), findsNothing);
      await tester.tap(find.text('Logging out...'));
      await tester.pump(const Duration(milliseconds: 100));
      expect(repository.calls, 1);
      repository.pending!.complete();
      await tester.pumpAndSettle();
      expect(find.text('Sign-in page'), findsOneWidget);
      expect(repository.calls, 1);
    },
  );

  testWidgets(
    'failed logout stays in Store with temporary error and allows explicit retry',
    (tester) async {
      final repository = LogoutRepository()..fail = true;
      await open(tester, repository);
      await tester.tap(find.text('Log out'));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(FilledButton, 'Log out'));
      await tester.pumpAndSettle();
      expect(repository.calls, 1);
      expect(find.text('Sign-in page'), findsNothing);
      expect(find.byType(StoreLogoutButton), findsOneWidget);
      expect(find.text('Logout failed. Please try again.'), findsOneWidget);
      expect(
        tester.widget<SnackBar>(find.byType(SnackBar)).duration,
        const Duration(seconds: 5),
      );
      await tester.pump(const Duration(seconds: 5));
      await tester.pumpAndSettle();
      expect(find.byType(SnackBar), findsNothing);
      repository.fail = false;
      await tester.tap(find.text('Log out'));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(FilledButton, 'Log out'));
      await tester.pumpAndSettle();
      expect(repository.calls, 2);
      expect(find.text('Sign-in page'), findsOneWidget);
    },
  );
}
