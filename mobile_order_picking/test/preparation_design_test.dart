import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mobile_order_picking/core/app_theme.dart';
import 'package:mobile_order_picking/presentation/bloc/mobile_order_bloc.dart';
import 'package:mobile_order_picking/presentation/pages/branch_select_page.dart';
import 'live_workspace_test.dart' show LiveRepository, TestBloc;

void main() {
  testWidgets(
    'preparation name and section action remain reachable with keyboard and large text',
    (t) async {
      t.view.physicalSize = const Size(320, 568);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.resetPhysicalSize);
      addTearDown(t.view.resetDevicePixelRatio);
      final repo = LiveRepository();
      final bloc = TestBloc(repo);
      bloc.add(BranchesRequested(date: bloc.state.date));
      addTearDown(() async {
        await bloc.close();
        await repo.live.close();
      });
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
          child: const BranchSelectPage(),
        ),
      );
      await t.pumpWidget(app());
      await t.pumpAndSettle();
      await t.ensureVisible(find.byType(TextField));
      await t.enterText(find.byType(TextField), 'New preparer');
      await t.pumpAndSettle();
      keyboard = true;
      await t.pumpWidget(app());
      await t.pumpAndSettle();
      expect(
        t.widget<TextField>(find.byType(TextField)).controller!.text,
        'New preparer',
      );
      expect(
        t.widget<TextField>(find.byType(TextField)).focusNode!.hasFocus,
        isTrue,
      );
      expect(bloc.state.pickerName, 'New preparer');
      expect(t.takeException(), isNull);
      keyboard = false;
      await t.pumpWidget(app());
      await t.pumpAndSettle();
      await t.ensureVisible(find.text('Choose section'));
      expect(t.getRect(find.text('Choose section')).bottom, lessThan(568));
      expect(repo.orderLoads, 0);
      expect(t.takeException(), isNull);
      await t.pumpWidget(const SizedBox());
    },
  );
}
