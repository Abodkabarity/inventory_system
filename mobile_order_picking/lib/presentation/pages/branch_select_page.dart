import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import '../../core/date_utils_uae.dart';
import '../../core/store_branch_identity_registry.dart';
import '../../domain/entities.dart';
import '../../domain/picking_live.dart';
import '../bloc/mobile_order_bloc.dart';
import '../widgets/live_work_badge.dart';
import '../widgets/reservation_badge.dart';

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
    text: context.read<MobileOrderBloc>().state.pickerName,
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

  Future<void> chooseDate() async {
    final bloc = context.read<MobileOrderBloc>();
    final selected = await showDatePicker(
      context: context,
      initialDate: bloc.state.date,
      firstDate: DateTime(2026),
      lastDate: todayUae().add(const Duration(days: 1)),
    );
    if (mounted && selected != null) {
      bloc.add(BranchesRequested(date: selected));
    }
  }

  @override
  Widget build(
    BuildContext context,
  ) => BlocConsumer<MobileOrderBloc, MobileOrderState>(
    listenWhen: (a, b) => a.pickerName != b.pickerName,
    listener: (_, s) {
      if (picker.text != s.pickerName) {
        picker.value = TextEditingValue(
          text: s.pickerName,
          selection: TextSelection.collapsed(offset: s.pickerName.length),
        );
      }
    },
    builder: (context, state) {
      final bloc = context.read<MobileOrderBloc>();
      final selected = state.branches
          .where((b) => b.name == state.selectedBranch)
          .firstOrNull;
      final busy = state.busyMessage.isNotEmpty;
      final current = DateUtils.isSameDay(operationalDateUae(), state.date);
      return Scaffold(
        appBar: AppBar(
          title: const Text(
            'Order preparation',
            style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700),
          ),
          leading: widget.onHome == null
              ? null
              : IconButton(
                  tooltip: 'Work modes',
                  onPressed: widget.onHome,
                  icon: const Icon(Icons.arrow_back),
                ),
          actions: [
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
        body: SafeArea(
          top: false,
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 640),
              child: ListView(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
                children: [
                  Container(
                    padding: const EdgeInsets.fromLTRB(18, 16, 12, 18),
                    decoration: BoxDecoration(
                      gradient: const LinearGradient(
                        colors: [Color(0xff133950), Color(0xff156581)],
                      ),
                      borderRadius: BorderRadius.circular(20),
                    ),
                    child: Row(
                      children: [
                        const Icon(
                          Icons.calendar_month_outlined,
                          color: Colors.white,
                          size: 26,
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                current
                                    ? 'Current work cycle'
                                    : 'Earlier work cycle',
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
                                  fontSize: 12,
                                ),
                              ),
                            ],
                          ),
                        ),
                        IconButton(
                          tooltip: 'Choose order date',
                          onPressed: busy ? null : chooseDate,
                          icon: const Icon(
                            Icons.edit_calendar_outlined,
                            color: Colors.white,
                          ),
                        ),
                      ],
                    ),
                  ),
                  if (!current)
                    Align(
                      alignment: Alignment.centerLeft,
                      child: TextButton.icon(
                        onPressed: busy
                            ? null
                            : () => bloc.add(
                                BranchesRequested(date: operationalDateUae()),
                              ),
                        icon: const Icon(Icons.today),
                        label: const Text('Open current work cycle'),
                      ),
                    ),
                  if (state.liveConnected == false)
                    const Align(
                      alignment: Alignment.centerLeft,
                      child: Padding(
                        padding: EdgeInsets.only(top: 8),
                        child: LiveWorkBadge(
                          text: 'Reconnecting…',
                          active: false,
                        ),
                      ),
                    ),
                  const SizedBox(height: 22),
                  Container(
                    padding: const EdgeInsets.all(18),
                    decoration: BoxDecoration(
                      color: Colors.white,
                      border: Border.all(color: _line),
                      borderRadius: BorderRadius.circular(22),
                      boxShadow: const [
                        BoxShadow(
                          color: Color(0x0c14394b),
                          blurRadius: 18,
                          offset: Offset(0, 5),
                        ),
                      ],
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        const Text(
                          'Choose branch',
                          style: TextStyle(
                            color: _ink,
                            fontSize: 25,
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                        const SizedBox(height: 5),
                        Text(
                          '${state.branches.length} submitted ${state.branches.length == 1 ? 'branch' : 'branches'}',
                          style: const TextStyle(color: Color(0xff536976)),
                        ),
                        const SizedBox(height: 14),
                        Material(
                          color: const Color(0xfff2f8fb),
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
                                    Icons.unfold_more_rounded,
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
                            fontSize: 17,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        const SizedBox(height: 10),
                        TextField(
                          controller: picker,
                          focusNode: focus,
                          textCapitalization: TextCapitalization.words,
                          onChanged: (v) => bloc.add(PickerNameChanged(v)),
                          decoration: const InputDecoration(
                            hintText: 'Enter your name',
                            prefixIcon: Icon(Icons.person_outline),
                          ),
                        ),
                        if (state.pickerNames.isNotEmpty) ...[
                          const SizedBox(height: 10),
                          Wrap(
                            spacing: 6,
                            runSpacing: 4,
                            children: [
                              for (final name in state.pickerNames)
                                ChoiceChip(
                                  label: Text(
                                    name,
                                    style: const TextStyle(color: Colors.black),
                                  ),
                                  selected:
                                      name.toLowerCase() ==
                                      state.pickerName.trim().toLowerCase(),
                                  onSelected: (_) =>
                                      bloc.add(PickerNameChanged(name)),
                                ),
                              ActionChip(
                                avatar: const Icon(
                                  Icons.person_add_alt_1,
                                  size: 16,
                                ),
                                label: const Text('New person'),
                                onPressed: () {
                                  bloc.add(const PickerNameChanged(''));
                                  focus.requestFocus();
                                },
                              ),
                            ],
                          ),
                        ],
                        const SizedBox(height: 22),
                        FilledButton.icon(
                          style: FilledButton.styleFrom(
                            backgroundColor: _accent,
                            minimumSize: const Size.fromHeight(50),
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(14),
                            ),
                          ),
                          onPressed: state.canContinue && !busy
                              ? () => bloc.add(OrderRequested())
                              : null,
                          icon: const Icon(Icons.arrow_forward_rounded),
                          label: const Text('Choose section'),
                        ),
                      ],
                    ),
                  ),
                ],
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
          text: 'Reserved offline',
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
