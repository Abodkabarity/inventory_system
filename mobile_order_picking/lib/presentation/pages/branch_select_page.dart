import 'package:flutter/material.dart';
import 'package:picking_verification/employee_id.dart'
    show EmployeeIdInputFormatter;
import 'package:flutter_bloc/flutter_bloc.dart';
import '../../core/date_utils_uae.dart';
import '../../core/preparation_employee_id.dart';
import '../../core/store_branch_identity_registry.dart';
import '../../domain/entities.dart';
import '../../domain/picking_live.dart';
import '../bloc/mobile_order_bloc.dart';
import '../widgets/live_work_badge.dart';
import '../widgets/reservation_badge.dart';
import '../../verification/workspace_visuals.dart';
import 'preparation_review_archives.dart';

const _ink = Color(0xff113047);
const _accent = Color(0xff155b80);
const _line = Color(0xffd6e2e9);

class BranchSelectPage extends StatefulWidget {
  final VoidCallback? onHome;
  const BranchSelectPage({super.key, this.onHome});
  @override
  State<BranchSelectPage> createState() => _BranchSelectPageState();
}

class _BranchSelectPageState extends State<BranchSelectPage> {
  late final picker = TextEditingController(
    text:
        isPreparationEmployeeId(
          context.read<MobileOrderBloc>().state.pickerName,
        )
        ? context.read<MobileOrderBloc>().state.pickerName
        : '',
  );
  final focus = FocusNode();
  @override
  void dispose() {
    picker.dispose();
    focus.dispose();
    super.dispose();
  }

  Future<void> chooseBranch() async {
    final bloc = context.read<MobileOrderBloc>();
    final date = bloc.state.date;
    final selected = await showModalBottomSheet<String>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      constraints: const BoxConstraints(maxWidth: 620),
      backgroundColor: Colors.white,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(26)),
      ),
      builder: (_) =>
          BlocProvider.value(value: bloc, child: const _BranchDirectory()),
    );
    if (mounted &&
        selected != null &&
        date == bloc.state.date &&
        bloc.state.branches.any((b) => b.name == selected)) {
      bloc.add(BranchSelected(selected));
    }
  }

  @override
  Widget build(
    BuildContext context,
  ) => BlocConsumer<MobileOrderBloc, MobileOrderState>(
    listenWhen: (a, b) => a.pickerName != b.pickerName,
    listener: (_, s) {
      final employeeId = isPreparationEmployeeId(s.pickerName)
          ? s.pickerName
          : '';
      if (picker.text != employeeId) {
        picker.value = TextEditingValue(
          text: employeeId,
          selection: TextSelection.collapsed(offset: employeeId.length),
        );
      }
    },
    builder: (context, state) {
      final bloc = context.read<MobileOrderBloc>();
      final selected = state.branches
          .where((b) => b.name == state.selectedBranch)
          .firstOrNull;
      final busy = state.busyMessage.isNotEmpty;
      final employeeIds = state.pickerNames
          .where(isPreparationEmployeeId)
          .toList();
      return Scaffold(
        appBar: AppBar(
          backgroundColor: const Color(0xfffbfdff),
          surfaceTintColor: Colors.transparent,
          title: const Text(
            'Order Preparation',
            style: TextStyle(
              fontSize: 21,
              fontWeight: FontWeight.w800,
              color: workspaceNavy,
            ),
          ),
          leading: widget.onHome == null
              ? null
              : IconButton(
                  tooltip: 'Work modes',
                  onPressed: widget.onHome,
                  icon: const Icon(Icons.arrow_back),
                ),
          actions: [
            PreparationReviewButton(repository: bloc.repository),
            IconButton(
              tooltip: 'Refresh branches',
              onPressed: busy
                  ? null
                  : () => bloc.add(BranchesRequested(date: state.date)),
              icon: const Icon(Icons.refresh_rounded),
            ),
            IconButton(
              tooltip: 'Logout',
              onPressed: () => bloc.add(LogoutRequested()),
              icon: const Icon(Icons.logout_rounded),
            ),
          ],
        ),
        body: WorkspaceBackdrop(
          child: SafeArea(
            top: false,
            child: Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 640),
                child: ListView(
                  padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
                  children: [
                    WorkspaceWavePanel(
                      dark: true,
                      padding: const EdgeInsets.all(20),
                      child: Row(
                        children: [
                          const WorkspaceIcon(
                            Icons.calendar_month_outlined,
                            size: 54,
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  'Current work cycle',
                                  style: const TextStyle(
                                    color: Colors.white,
                                    fontWeight: FontWeight.w700,
                                    fontSize: 16,
                                  ),
                                ),
                                const SizedBox(height: 4),
                                Text(
                                  workCycleLabel(state.date),
                                  style: const TextStyle(
                                    color: Color(0xffd4ecf4),
                                    fontSize: 14,
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                    if (state.liveConnected == false)
                      Align(
                        alignment: Alignment.centerLeft,
                        child: Padding(
                          padding: EdgeInsets.only(top: 8),
                          child: LiveWorkBadge(
                            text: state.liveConnectionLabel,
                            active: false,
                          ),
                        ),
                      ),
                    const SizedBox(height: 22),
                    Container(
                      padding: const EdgeInsets.all(22),
                      decoration: BoxDecoration(
                        color: Colors.white,
                        border: Border.all(color: _line),
                        borderRadius: BorderRadius.circular(26),
                        boxShadow: const [
                          BoxShadow(
                            color: Color(0x181d76aa),
                            blurRadius: 26,
                            offset: Offset(0, 10),
                          ),
                        ],
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Row(
                            children: [
                              const WorkspaceIcon(
                                Icons.inventory_2_outlined,
                                size: 60,
                              ),
                              const SizedBox(width: 16),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    const Text(
                                      'Choose branch',
                                      style: TextStyle(
                                        color: _ink,
                                        fontSize: 27,
                                        fontWeight: FontWeight.w800,
                                        letterSpacing: -.6,
                                      ),
                                    ),
                                    const SizedBox(height: 6),
                                    Text(
                                      '${state.branches.length} submitted ${state.branches.length == 1 ? 'branch' : 'branches'}',
                                      style: const TextStyle(
                                        color: workspaceMuted,
                                        fontSize: 15,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 10),
                          const SizedBox(height: 14),
                          Material(
                            color: const Color(0xffedf8ff),
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(14),
                              side: const BorderSide(color: _line),
                            ),
                            child: InkWell(
                              key: const ValueKey('open-branch-directory'),
                              borderRadius: BorderRadius.circular(14),
                              onTap: busy || state.branches.isEmpty
                                  ? null
                                  : chooseBranch,
                              child: Padding(
                                padding: const EdgeInsets.all(14),
                                child: Row(
                                  children: [
                                    const Icon(
                                      Icons.storefront_outlined,
                                      color: _accent,
                                    ),
                                    const SizedBox(width: 12),
                                    Expanded(
                                      child: selected == null
                                          ? Text(
                                              state.branches.isEmpty
                                                  ? 'No submitted branches'
                                                  : 'Select a branch',
                                              style: const TextStyle(
                                                color: _ink,
                                                fontWeight: FontWeight.w700,
                                              ),
                                            )
                                          : _BranchDetails(
                                              branch: selected,
                                              pickers: state.processingPickers(
                                                selected.name,
                                              ),
                                            ),
                                    ),
                                    const Icon(
                                      Icons.expand_more_rounded,
                                      color: _accent,
                                      size: 20,
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          ),
                          const Padding(
                            padding: EdgeInsets.symmetric(vertical: 18),
                            child: Divider(height: 1, color: _line),
                          ),
                          const Text(
                            'Prepared by',
                            style: TextStyle(
                              color: _ink,
                              fontSize: 21,
                              fontWeight: FontWeight.w800,
                            ),
                          ),
                          const SizedBox(height: 10),
                          TextField(
                            key: const ValueKey('preparation-employee-id'),
                            controller: picker,
                            focusNode: focus,
                            style: const TextStyle(
                              fontSize: 20,
                              color: workspaceNavy,
                              fontWeight: FontWeight.w600,
                            ),
                            keyboardType: const TextInputType.numberWithOptions(
                              signed: false,
                              decimal: false,
                            ),
                            textInputAction: TextInputAction.done,
                            autocorrect: false,
                            enableSuggestions: false,
                            inputFormatters: const [EmployeeIdInputFormatter()],
                            onChanged: (v) => bloc.add(PickerNameChanged(v)),
                            decoration: const InputDecoration(
                              hintText: 'Employee ID',
                              prefixIcon: Icon(
                                Icons.person_outline,
                                color: workspaceNavy,
                              ),
                              filled: true,
                              fillColor: Color(0xffedf8ff),
                            ),
                          ),
                          if (employeeIds.isNotEmpty) ...[
                            const SizedBox(height: 10),
                            Wrap(
                              spacing: 6,
                              runSpacing: 4,
                              children: [
                                for (final name in employeeIds)
                                  ChoiceChip(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 12,
                                      vertical: 11,
                                    ),
                                    selectedColor: const Color(0xffc4e8ef),
                                    shape: RoundedRectangleBorder(
                                      borderRadius: BorderRadius.circular(12),
                                    ),
                                    label: Text(
                                      name,
                                      style: const TextStyle(
                                        color: Colors.black,
                                      ),
                                    ),
                                    selected:
                                        name.toLowerCase() ==
                                        state.pickerName.trim().toLowerCase(),
                                    onSelected: (_) =>
                                        bloc.add(PickerNameChanged(name)),
                                  ),
                                ActionChip(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 12,
                                    vertical: 11,
                                  ),
                                  shape: RoundedRectangleBorder(
                                    borderRadius: BorderRadius.circular(12),
                                  ),
                                  avatar: const Icon(
                                    Icons.person_add_alt_1,
                                    size: 16,
                                  ),
                                  label: const Text('New ID'),
                                  onPressed: () {
                                    bloc.add(const PickerNameChanged(''));
                                    focus.requestFocus();
                                  },
                                ),
                              ],
                            ),
                          ],
                          const SizedBox(height: 22),
                          WorkspacePrimaryButton(
                            label: 'Choose section',
                            icon: Icons.arrow_forward_rounded,
                            onPressed: state.canContinue && !busy
                                ? () => bloc.add(OrderRequested())
                                : null,
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      );
    },
  );
}

class _BranchDetails extends StatelessWidget {
  final BranchOption branch;
  final List<String> pickers;
  const _BranchDetails({required this.branch, required this.pickers});
  @override
  Widget build(BuildContext context) {
    final badges = <Widget>[
      if (branch.completionLabel.isNotEmpty)
        LiveWorkBadge(
          text: branch.completionLabel,
          compact: true,
          completed: !branch.partiallyCompleted,
          partial: branch.partiallyCompleted,
        ),
      if (pickers.isNotEmpty)
        const LiveWorkBadge(text: 'In progress', compact: true),
      if (branch.categories.any((c) => c.reservedOffline))
        const LiveWorkBadge(
          text: 'Reserved for device',
          icon: Icons.lock_outline_rounded,
          active: false,
          compact: true,
        ),
      if (!branch.fullyCompleted && branch.mixedReservations)
        for (final c in branch.categories.where((c) => !c.completed))
          ReservationBadge(
            readiness: c.reservation,
            section: c.category,
            compact: true,
          )
      else if (!branch.fullyCompleted &&
          branch.reservation != ReservationReadiness.unknown)
        ReservationBadge(readiness: branch.reservation, compact: true),
    ];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          StoreBranchIdentityRegistry.displayName(branch.name),
          style: const TextStyle(
            color: Colors.black,
            fontSize: 16,
            fontWeight: FontWeight.w700,
          ),
        ),
        if (pickers.isNotEmpty)
          Text(
            pickers.join(', '),
            style: const TextStyle(color: Colors.black, fontSize: 13),
          ),
        if (badges.isNotEmpty) ...[
          const SizedBox(height: 6),
          Wrap(spacing: 5, runSpacing: 4, children: badges),
        ],
      ],
    );
  }
}

class _BranchDirectory extends StatefulWidget {
  const _BranchDirectory();
  @override
  State<_BranchDirectory> createState() => _BranchDirectoryState();
}

class _BranchDirectoryState extends State<_BranchDirectory> {
  String query = '';
  @override
  Widget build(BuildContext context) => Padding(
    padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
    child: FractionallySizedBox(
      heightFactor: .89,
      child: SafeArea(
        top: false,
        child: BlocBuilder<MobileOrderBloc, MobileOrderState>(
          builder: (context, state) {
            final rows = state.branches
                .where(
                  (b) =>
                      '${StoreBranchIdentityRegistry.displayName(b.name)} ${b.name}'
                          .toLowerCase()
                          .contains(query),
                )
                .toList();
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Center(
                  child: Container(
                    width: 36,
                    height: 4,
                    margin: const EdgeInsets.only(top: 10),
                    decoration: BoxDecoration(
                      color: _line,
                      borderRadius: BorderRadius.circular(4),
                    ),
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(20, 8, 8, 4),
                  child: Row(
                    children: [
                      const Expanded(
                        child: Text(
                          'Submitted branches',
                          style: TextStyle(
                            color: _ink,
                            fontSize: 22,
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                      ),
                      IconButton(
                        tooltip: 'Close',
                        onPressed: () => Navigator.pop(context),
                        icon: const Icon(Icons.close),
                      ),
                    ],
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 0, 16, 10),
                  child: TextField(
                    onChanged: (v) =>
                        setState(() => query = v.trim().toLowerCase()),
                    decoration: const InputDecoration(
                      prefixIcon: Icon(Icons.search),
                      hintText: 'Search branches',
                    ),
                    textInputAction: TextInputAction.search,
                  ),
                ),
                Expanded(
                  child: rows.isEmpty
                      ? const Center(child: Text('No matching branches'))
                      : ListView.separated(
                          padding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
                          keyboardDismissBehavior:
                              ScrollViewKeyboardDismissBehavior.onDrag,
                          itemCount: rows.length,
                          separatorBuilder: (_, _) => const Divider(
                            height: 1,
                            indent: 16,
                            endIndent: 16,
                            color: _line,
                          ),
                          itemBuilder: (context, i) {
                            final b = rows[i];
                            final selected = b.name == state.selectedBranch;
                            return Material(
                              color: selected
                                  ? const Color(0xffedf6fa)
                                  : Colors.white,
                              borderRadius: BorderRadius.circular(12),
                              child: InkWell(
                                borderRadius: BorderRadius.circular(12),
                                onTap: () => Navigator.pop(context, b.name),
                                child: Padding(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 14,
                                    vertical: 13,
                                  ),
                                  child: Row(
                                    children: [
                                      Expanded(
                                        child: _BranchDetails(
                                          branch: b,
                                          pickers: state.processingPickers(
                                            b.name,
                                          ),
                                        ),
                                      ),
                                      const SizedBox(width: 8),
                                      Icon(
                                        selected
                                            ? Icons.check_circle
                                            : Icons.chevron_right,
                                        color: selected
                                            ? _accent
                                            : const Color(0xff869aa5),
                                        size: 20,
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                            );
                          },
                        ),
                ),
              ],
            );
          },
        ),
      ),
    ),
  );
}
