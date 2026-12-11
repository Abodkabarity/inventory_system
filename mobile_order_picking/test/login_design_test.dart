import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mobile_order_picking/core/app_theme.dart';
import 'package:mobile_order_picking/presentation/bloc/mobile_order_bloc.dart';
import 'package:mobile_order_picking/presentation/pages/login_page.dart';
import 'batch_pick_dialog_test.dart' show FakeRepository;

class LoginBloc extends MobileOrderBloc {
  final submissions = <LoginSubmitted>[];
  LoginBloc() : super(FakeRepository()) {
    show(MobileOrderStatus.unauthenticated);
  }
  void show(MobileOrderStatus status, {String error = ''}) =>
      emit(state.copyWith(status: status, error: error));
  @override
  void add(MobileOrderEvent event) {
    if (event is LoginSubmitted) {
      submissions.add(event);
      return;
    }
    super.add(event);
  }
}

void main() {
  testWidgets(
    'reference login keeps password private, keyboard navigation and exact submit payload',
    (t) async {
      t.view.physicalSize = const Size(390, 844);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.resetPhysicalSize);
      addTearDown(t.view.resetDevicePixelRatio);
      final bloc = LoginBloc();
      addTearDown(bloc.close);
      await t.pumpWidget(
        MaterialApp(
          theme: AppTheme.light(),
          home: BlocProvider<MobileOrderBloc>.value(
            value: bloc,
            child: const LoginPage(),
          ),
        ),
      );
      await t.pumpAndSettle();
      await expectLater(
        find.byType(LoginPage),
        matchesGoldenFile('goldens/store_picking_login.png'),
      );
      final email = find.byKey(const ValueKey('login-email'));
      final password = find.byKey(const ValueKey('login-password'));
      expect(t.widget<TextField>(password).obscureText, isTrue);
      await t.enterText(email, '  operator@example.test  ');
      await t.testTextInput.receiveAction(TextInputAction.next);
      await t.pumpAndSettle();
      expect(t.widget<TextField>(password).focusNode!.hasFocus, isTrue);
      await t.enterText(password, '  test password  ');
      await t.tap(find.byTooltip('Show password'));
      await t.pumpAndSettle();
      expect(t.widget<TextField>(password).obscureText, isFalse);
      expect(
        t.widget<TextField>(password).controller!.text,
        '  test password  ',
      );
      await t.tap(find.byTooltip('Hide password'));
      await t.pumpAndSettle();
      expect(t.widget<TextField>(password).obscureText, isTrue);
      await t.testTextInput.receiveAction(TextInputAction.done);
      await t.pumpAndSettle();
      expect(bloc.submissions.single.email, 'operator@example.test');
      expect(bloc.submissions.single.password, '  test password  ');
      bloc.show(MobileOrderStatus.authenticating);
      await t.pump();
      await t.pump(const Duration(milliseconds: 32));
      expect(find.text('Checking...'), findsOneWidget);
      expect(
        t
            .widget<FilledButton>(find.byKey(const ValueKey('login-submit')))
            .onPressed,
        isNull,
      );
      expect(t.widget<TextField>(email).enabled, isFalse);
      bloc.show(
        MobileOrderStatus.unauthenticated,
        error: 'Unable to sign in. Please retry.',
      );
      await t.pumpAndSettle();
      expect(find.text('Unable to sign in. Please retry.'), findsOneWidget);
      expect(
        t.widget<TextField>(email).controller!.text,
        '  operator@example.test  ',
      );
      expect(t.takeException(), isNull);
      await t.pumpWidget(const SizedBox());
    },
  );

  testWidgets(
    'small login with large text keeps focus and reachable action above keyboard',
    (t) async {
      t.view.physicalSize = const Size(320, 568);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.resetPhysicalSize);
      addTearDown(t.view.resetDevicePixelRatio);
      final bloc = LoginBloc();
      addTearDown(bloc.close);
      var keyboard = false;
      Widget app() => MaterialApp(
        theme: AppTheme.light(),
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context).copyWith(
            textScaler: const TextScaler.linear(1.3),
            viewInsets: EdgeInsets.only(bottom: keyboard ? 180 : 0),
          ),
          child: child!,
        ),
        home: BlocProvider<MobileOrderBloc>.value(
          value: bloc,
          child: const LoginPage(),
        ),
      );
      await t.pumpWidget(app());
      await t.pumpAndSettle();
      final password = find.byKey(const ValueKey('login-password'));
      await t.ensureVisible(password);
      await t.enterText(password, 'test value');
      keyboard = true;
      await t.pumpWidget(app());
      await t.pumpAndSettle();
      expect(t.widget<TextField>(password).controller!.text, 'test value');
      expect(t.widget<TextField>(password).focusNode!.hasFocus, isTrue);
      await t.ensureVisible(find.byKey(const ValueKey('login-submit')));
      await t.pumpAndSettle();
      expect(
        t.getRect(find.byKey(const ValueKey('login-submit'))).bottom,
        lessThanOrEqualTo(568 - 180),
      );
      expect(t.takeException(), isNull);
      await t.pumpWidget(const SizedBox());
    },
  );
}
