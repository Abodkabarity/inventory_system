import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mobile_order_picking/core/app_theme.dart';
import 'package:mobile_order_picking/core/preparation_employee_id.dart';
import 'package:mobile_order_picking/presentation/bloc/mobile_order_bloc.dart';
import 'package:mobile_order_picking/presentation/pages/branch_select_page.dart';
import 'live_workspace_test.dart' show LiveRepository;

const recent = ['Abod', '1025', '001200', '14.52', '1452', 'EMP1025'];

class EmployeeRepository extends LiveRepository {
  final saved = <String>[];
  @override
  Future<List<String>> loadPickerNames(DateTime date) async => recent;
  @override
  Future<void> savePickerName(DateTime date, String name) async =>
      saved.add(name);
}

class EmployeeBloc extends MobileOrderBloc {
  EmployeeBloc(EmployeeRepository repo, {String previous = ''})
    : super(repo, currentWorkDate: () => DateTime(2026, 12, 15)) {
    emit(
      state.copyWith(
        status: MobileOrderStatus.branchSelection,
        date: DateTime(2026, 12, 15),
        branches: repo.branches,
        selectedBranch: 'TEST',
        pickerName: previous,
        pickerNames: recent,
      ),
    );
  }
}

Future<(EmployeeRepository, EmployeeBloc)> open(
  WidgetTester t, {
  String previous = '',
}) async {
  t.view.physicalSize = const Size(390, 844);
  t.view.devicePixelRatio = 1;
  addTearDown(t.view.resetPhysicalSize);
  addTearDown(t.view.resetDevicePixelRatio);
  final repo = EmployeeRepository();
  repo.live.stream.listen((_) {}); // Drain the fake stream so close completes.
  final bloc = EmployeeBloc(repo, previous: previous);
  addTearDown(() async {
    await bloc.close();
    await repo.live.close();
  });
  await t.pumpWidget(
    MaterialApp(
      theme: AppTheme.light(),
      home: BlocProvider<MobileOrderBloc>.value(
        value: bloc,
        child: const BranchSelectPage(),
      ),
    ),
  );
  await t.pumpAndSettle();
  await t.ensureVisible(find.byKey(const ValueKey('preparation-employee-id')));
  return (repo, bloc);
}

void main() {
  test(
    'employee IDs stay exact strings; signs, fractions and names cannot start preparation',
    () {
      for (final valid in ['1025', '1200', '1452', '001025', '0']) {
        expect(isPreparationEmployeeId(valid), true);
      }
      for (final bad in [
        '',
        'Name',
        'EMP1025',
        '12.5',
        '12,5',
        '-1025',
        '+1025',
        '1e3',
        ' 1025',
        '1025 ',
        '12 00',
        '1025\n',
        '1025\t',
      ]) {
        expect(isPreparationEmployeeId(bad), false);
      }
    },
  );
  testWidgets(
    'numeric keyboard, Employee ID hint and invalid paste rejection preserve the previous ID',
    (t) async {
      final (repo, bloc) = await open(t);
      final field = find.byKey(const ValueKey('preparation-employee-id'));
      final widget = t.widget<TextField>(field);
      expect(widget.decoration!.hintText, 'Employee ID');
      expect(
        widget.keyboardType,
        const TextInputType.numberWithOptions(signed: false, decimal: false),
      );
      for (final id in ['1025', '1200', '1452', '001025']) {
        await t.enterText(field, id);
        await t.pumpAndSettle();
        expect(t.widget<TextField>(field).controller!.text, id);
        expect(bloc.state.pickerName, id);
      }
      for (final bad in [
        'Abod',
        '12.5',
        '12,5',
        '-1200',
        '+1200',
        'EMP1025',
        '12 00',
        '1025\t',
      ]) {
        await t.enterText(field, bad);
        await t.pumpAndSettle();
        expect(t.widget<TextField>(field).controller!.text, '001025');
        expect(bloc.state.pickerName, '001025');
      }
      expect(repo.saved, isEmpty);
      expect(repo.orderLoads, 0);
      await t.enterText(field, '');
      await t.pumpAndSettle();
      expect(bloc.state.canContinue, false);
      await t.pumpWidget(const SizedBox());
    },
  );
  testWidgets(
    'numeric recent IDs work; old names cannot bypass validation and remain stored untouched',
    (t) async {
      final (repo, bloc) = await open(t, previous: 'Abod');
      final field = find.byKey(const ValueKey('preparation-employee-id'));
      expect(t.widget<TextField>(field).controller!.text, isEmpty);
      expect(bloc.state.pickerName, 'Abod');
      expect(bloc.state.canContinue, false);
      expect(bloc.state.pickerNames, recent);
      expect(find.widgetWithText(ChoiceChip, 'Abod'), findsNothing);
      expect(find.widgetWithText(ChoiceChip, '14.52'), findsNothing);
      bloc.add(OrderRequested());
      await t.pumpAndSettle();
      expect(repo.orderLoads, 0);
      expect(repo.saved, isEmpty);
      await t.ensureVisible(find.widgetWithText(ChoiceChip, '001200'));
      await t.tap(find.widgetWithText(ChoiceChip, '001200'));
      await t.pumpAndSettle();
      expect(t.widget<TextField>(field).controller!.text, '001200');
      await t.tap(find.text('New ID'));
      await t.pumpAndSettle();
      expect(bloc.state.pickerName, isEmpty);
      expect(t.widget<TextField>(field).focusNode!.hasFocus, true);
      await t.enterText(field, '001025');
      await t.pumpAndSettle();
      bloc.add(OrderRequested());
      await t.pumpAndSettle();
      expect(repo.saved, ['001025']);
      expect(repo.orderLoads, 1);
      expect(bloc.state.status, MobileOrderStatus.categorySelection);
      expect(bloc.state.pickerName, '001025');
      expect(t.takeException(), isNull);
      await t.pumpWidget(const SizedBox());
    },
  );
}
