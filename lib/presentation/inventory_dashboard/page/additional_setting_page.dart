import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import '../../../data/repositories/additional_routing_repository.dart';
import '../../../data/repositories/additional_date_closure_repository.dart';
import '../widgets/additional_date_closures_panel.dart';
import '../../../domain/entities/additional_routing_settings.dart';
import '../../widgets/dashboard_theme.dart';

const _ink = Color(0xFF102344);
const _accent = Color(0xFF2468BE);
const _muted = Color(0xFF64748B);
const _line = Color(0xFFE6EAF2);
const _soft = Color(0xFFEEF5FE);
const _palette = DashboardPalette(
  header: [Color(0xFF0C2855), Color(0xFF215CAA), Color(0xFF0A2A5B)],
  accent: _accent,
  wave: Color(0xFF408FEF),
  edge: Color(0xFFA3CEFF),
  glow: Color(0xFF58A9FA),
  surface: _soft,
  border: _line,
);

class AdditionalSettingPage extends StatefulWidget {
  const AdditionalSettingPage({
    super.key,
    this.repository,
    this.dateClosuresRepository,
  });
  final AdditionalRoutingRepository? repository;
  final AdditionalDateClosureRepository? dateClosuresRepository;
  @override
  State<AdditionalSettingPage> createState() => _AdditionalSettingPageState();
}

class _AdditionalSettingPageState extends State<AdditionalSettingPage> {
  late final AdditionalRoutingRepository _repository =
      widget.repository ??
      SupabaseAdditionalRoutingRepository(Supabase.instance.client);
  late final AdditionalDateClosureRepository? _dateClosuresRepository =
      widget.dateClosuresRepository ??
      (widget.repository == null
          ? SupabaseAdditionalDateClosureRepository(Supabase.instance.client)
          : null);
  AdditionalRoutingSettings? _saved, _draft;
  bool _loading = true, _saving = false;
  String? _error;
  int _previewDay = 6, _previewMinute = 1080;
  bool _nonFormulary = false;
  bool get _dirty => _saved != null && !_draft!.sameSchedule(_saved!);
  int get _changed => _saved == null
      ? 0
      : _draft!.days
            .where(
              (d) =>
                  d.toJson().toString() !=
                  _saved!.days[d.day - 1].toJson().toString(),
            )
            .length;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final settings = await _repository.load();
      if (mounted) {
        setState(() {
          _saved = settings;
          _draft = settings;
        });
      }
    } catch (_) {
      if (mounted) {
        setState(
          () => _error =
              'Unable to load settings. Check your connection and Inventory access, then retry.',
        );
      }
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _reload() async {
    if (_dirty &&
        !await _confirm(
          'Reload saved settings?',
          'Your unsaved changes will be discarded.',
          'Reload',
        )) {
      return;
    }
    await _load();
  }

  Future<bool> _confirm(
    String title,
    String description,
    String action,
  ) async =>
      await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          backgroundColor: Colors.white,
          title: Text(
            title,
            style: const TextStyle(color: _ink, fontWeight: FontWeight.w800),
          ),
          content: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 460),
            child: SingleChildScrollView(child: Text(description)),
          ),
          actions: [
            TextButton(
              style: TextButton.styleFrom(foregroundColor: Colors.black),
              onPressed: () => Navigator.pop(context, false),
              child: const Text('Cancel'),
            ),
            FilledButton(
              style: _primaryStyle,
              onPressed: () => Navigator.pop(context, true),
              child: Text(action),
            ),
          ],
        ),
      ) ??
      false;

  Future<void> _save() async {
    if (!_dirty || _saving || _draft!.error != null) return;
    final changes = _draft!.days.where(
      (d) =>
          d.toJson().toString() != _saved!.days[d.day - 1].toJson().toString(),
    );
    if (!await _confirm(
      'Save routing schedule?',
      '${changes.map((d) => '${d.name} — ${d.summary}${d.closedWindows.isEmpty ? '' : ' · Closed ${d.closedWindows.map((w) => '${AdditionalRoutingSettings.clockLabel(w.start)}–${AdditionalRoutingSettings.clockLabel(w.end)}').join(', ')}'}').join('\n\n')}\n\nApplies immediately to new branch requests when submitted. Existing requests keep their status. NON FORMULARY still requires Inventory approval.',
      'Save schedule',
    )) {
      return;
    }
    if (!mounted) return;
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      final saved = await _repository.save(_draft!);
      if (!mounted) return;
      setState(() {
        _saved = saved;
        _draft = saved;
      });
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Additional routing schedule saved.')),
      );
    } on PostgrestException catch (e) {
      if (mounted) {
        setState(
          () => _error = e.code == 'PT409'
              ? 'Another user updated this schedule. Your changes are still here. Reload the latest settings before editing again.'
              : 'Settings were not saved. Check your connection and Inventory access, then retry.',
        );
      }
    } catch (_) {
      if (mounted) {
        setState(
          () => _error =
              'Could not confirm the save. Your changes are still here. Reload to check the saved schedule before retrying.',
        );
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _edit(AdditionalDayRule day) async {
    final result = await showDialog<AdditionalDayRule>(
      context: context,
      builder: (_) => _DayEditor(day: day),
    );
    if (result != null && mounted) {
      setState(() => _draft = _draft!.withDay(result));
    }
  }

  Future<void> _copy(AdditionalDayRule source) async {
    final chosen = <int>{};
    final result = await showDialog<bool>(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, update) => AlertDialog(
          backgroundColor: Colors.white,
          title: Text(
            'Copy ${source.name}',
            style: const TextStyle(fontWeight: FontWeight.w800, color: _ink),
          ),
          content: SizedBox(
            width: 360,
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(source.summary, style: const TextStyle(color: _muted)),
                  const SizedBox(height: 12),
                  for (final day in _draft!.days.where(
                    (d) => d.day != source.day,
                  ))
                    CheckboxListTile(
                      dense: true,
                      contentPadding: EdgeInsets.zero,
                      activeColor: _accent,
                      title: Text(day.name),
                      value: chosen.contains(day.day),
                      onChanged: (v) => update(
                        () => v! ? chosen.add(day.day) : chosen.remove(day.day),
                      ),
                    ),
                ],
              ),
            ),
          ),
          actions: [
            TextButton(
              style: TextButton.styleFrom(foregroundColor: Colors.black),
              onPressed: () => Navigator.pop(context),
              child: const Text('Cancel'),
            ),
            FilledButton(
              style: _primaryStyle,
              onPressed: chosen.isEmpty
                  ? null
                  : () => Navigator.pop(context, true),
              child: const Text('Copy to selected'),
            ),
          ],
        ),
      ),
    );
    if (result == true && mounted) {
      setState(() {
        for (final day in chosen) {
          _draft = _draft!.withDay(source.forDay(day));
        }
      });
    }
  }

  @override
  Widget build(BuildContext context) => Theme(
    data: Theme.of(context).copyWith(
      textButtonTheme: TextButtonThemeData(
        style: TextButton.styleFrom(foregroundColor: Colors.black),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: OutlinedButton.styleFrom(foregroundColor: Colors.black),
      ),
      iconButtonTheme: const IconButtonThemeData(
        style: ButtonStyle(
          foregroundColor: WidgetStatePropertyAll(Colors.black),
        ),
      ),
    ),
    child: ColoredBox(
      color: const Color(0xFFF5F7FC),
      child: Column(
        children: [
          Expanded(
            child: _loading
                ? const Center(child: CircularProgressIndicator(color: _accent))
                : _draft == null
                ? Center(
                    child: Padding(
                      padding: const EdgeInsets.all(24),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          const Icon(
                            Icons.cloud_off_rounded,
                            size: 40,
                            color: _muted,
                          ),
                          const SizedBox(height: 16),
                          Text(
                            _error ?? 'Settings unavailable',
                            textAlign: TextAlign.center,
                          ),
                          const SizedBox(height: 16),
                          FilledButton(
                            style: _primaryStyle,
                            onPressed: _load,
                            child: const Text('Retry'),
                          ),
                        ],
                      ),
                    ),
                  )
                : LayoutBuilder(
                    builder: (context, constraints) => SingleChildScrollView(
                      padding: EdgeInsets.all(
                        constraints.maxWidth < 600 ? 16 : 28,
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          _header(),
                          const SizedBox(height: 24),
                          if (_error != null)
                            Padding(
                              padding: const EdgeInsets.only(bottom: 16),
                              child: _notice(_error!, Icons.info_outline),
                            ),
                          if (_dateClosuresRepository
                              case final repository?) ...[
                            AdditionalDateClosuresPanel(repository: repository),
                            const SizedBox(height: 16),
                          ],
                          _weekendSummary(),
                          const SizedBox(height: 16),
                          _week(),
                          const SizedBox(height: 16),
                          Material(
                            color: Colors.white,
                            borderRadius: BorderRadius.circular(16),
                            child: ExpansionTile(
                              title: const Text('Test a day and time'),
                              leading: const Icon(Icons.schedule_outlined),
                              children: [
                                Padding(
                                  padding: const EdgeInsets.fromLTRB(
                                    12,
                                    0,
                                    12,
                                    16,
                                  ),
                                  child: _inspector(),
                                ),
                              ],
                            ),
                          ),
                          const SizedBox(height: 20),
                          Text(
                            _saved!.updatedAt == null
                                ? 'Current schedule · UAE time (UTC+4)'
                                : 'Last saved ${DateFormat('dd MMM yyyy, HH:mm').format(_saved!.updatedAt!.toUtc().add(const Duration(hours: 4)))} UAE${_saved!.updatedBy == null ? '' : ' · ${_saved!.updatedBy}'}',
                            style: const TextStyle(color: _muted, fontSize: 12),
                          ),
                        ],
                      ),
                    ),
                  ),
          ),
          if (_draft != null && !_loading) _footer(),
        ],
      ),
    ),
  );

  Future<void> _chooseEditDay() async {
    final selected = await showDialog<AdditionalDayRule>(
      context: context,
      builder: (context) => SimpleDialog(
        backgroundColor: Colors.white,
        title: const Text(
          'Edit schedule',
          style: TextStyle(color: _ink, fontWeight: FontWeight.w800),
        ),
        children: [
          for (final day in _draft!.days)
            SimpleDialogOption(
              onPressed: () => Navigator.pop(context, day),
              child: Row(
                children: [
                  const Icon(
                    Icons.calendar_today_outlined,
                    color: Colors.black,
                    size: 16,
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Text(
                      day.name,
                      style: const TextStyle(
                        color: Colors.black,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                  const Icon(
                    Icons.chevron_right,
                    color: Colors.black,
                    size: 18,
                  ),
                ],
              ),
            ),
        ],
      ),
    );
    if (mounted && selected != null) await _edit(selected);
  }

  Widget _header() {
    final weekdayCycle = _draft!.withWeekdayCycle();
    final actions = Wrap(
      spacing: 10,
      runSpacing: 8,
      children: [
        OutlinedButton.icon(
          style: OutlinedButton.styleFrom(
            foregroundColor: Colors.white,
            backgroundColor: const Color(0xFF153D73),
            disabledForegroundColor: const Color(0xFFB5CAE4),
            side: const BorderSide(color: Color(0xFFA8C7ED)),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(11),
            ),
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 13),
          ),
          onPressed: _saving || weekdayCycle.sameSchedule(_draft!)
              ? null
              : () => setState(() => _draft = weekdayCycle),
          icon: const Icon(Icons.schedule_rounded, size: 17),
          label: const Text('Set weekdays to 17:00–21:00 Store'),
        ),
        FilledButton.icon(
          style: FilledButton.styleFrom(
            backgroundColor: Colors.white,
            foregroundColor: Colors.black,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(11),
            ),
            padding: const EdgeInsets.symmetric(horizontal: 15, vertical: 13),
          ),
          onPressed: _saving ? null : _chooseEditDay,
          icon: const Icon(Icons.edit_outlined, size: 17),
          label: const Text('Edit schedule'),
        ),
      ],
    );
    Widget title(bool compact) => Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          'Additional Order Settings',
          style: TextStyle(
            color: Colors.white,
            fontSize: compact ? 23 : 31,
            fontWeight: FontWeight.w800,
            letterSpacing: -.7,
          ),
        ),
        const SizedBox(height: 5),
        const Text(
          'Manage routing rules and weekly order windows.',
          style: TextStyle(color: Color(0xFFE0ECFA), fontSize: 14),
        ),
      ],
    );
    return ClipRRect(
      borderRadius: BorderRadius.circular(17),
      child: DashboardWaveHeader(
        palette: _palette,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 22),
          child: LayoutBuilder(
            builder: (context, box) {
              final wide =
                  box.maxWidth >= 950 &&
                  MediaQuery.textScalerOf(context).scale(14) <= 16;
              return Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (wide)
                    Row(
                      children: [
                        Expanded(child: title(false)),
                        const SizedBox(width: 16),
                        actions,
                      ],
                    )
                  else ...[
                    title(true),
                    const SizedBox(height: 14),
                    actions,
                  ],
                  const SizedBox(height: 17),
                  Wrap(
                    spacing: 16,
                    runSpacing: 8,
                    children: [
                      _headerLabel(Icons.schedule_outlined, 'UAE time · UTC+4'),
                      _headerLabel(Icons.storefront_outlined, 'All branches'),
                      _headerLabel(
                        Icons.calendar_month_outlined,
                        'Order cycle · 21:00 to 21:00',
                      ),
                    ],
                  ),
                ],
              );
            },
          ),
        ),
      ),
    );
  }

  Widget _headerLabel(IconData icon, String text) => Row(
    mainAxisSize: MainAxisSize.min,
    children: [
      Icon(icon, color: const Color(0xFFD3E7FF), size: 16),
      const SizedBox(width: 7),
      Text(
        text,
        style: const TextStyle(
          color: Colors.white,
          fontSize: 12,
          fontWeight: FontWeight.w600,
        ),
      ),
    ],
  );

  static const _dayColumnWidth = 112.0;
  static const _actionsColumnWidth = 130.0;

  Widget _weekendSummary() {
    final periods = _draft!.weekendPeriods();
    return Container(
      key: const ValueKey('weekend-summary'),
      padding: const EdgeInsets.fromLTRB(17, 14, 17, 15),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: _line),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Wrap(
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: 12,
            runSpacing: 4,
            children: [
              const Text(
                'Weekend routing',
                style: TextStyle(
                  color: _ink,
                  fontSize: 18,
                  fontWeight: FontWeight.w800,
                ),
              ),
              Text(
                _dirty ? 'Draft · UAE time' : 'UAE time',
                style: const TextStyle(color: _muted, fontSize: 12),
              ),
            ],
          ),
          const SizedBox(height: 9),
          for (var i = 0; i < periods.length; i++) ...[
            if (i > 0) const SizedBox(height: 6),
            _weekendRow(periods[i]),
          ],
        ],
      ),
    );
  }

  String _weekendTime(int minute) {
    final day =
        AdditionalDayRule.names[minute ~/ AdditionalRoutingSettings.cycleEnd];
    final clockHour = (minute % AdditionalRoutingSettings.cycleEnd) ~/ 60;
    final hour = (clockHour + 11) % 12 + 1;
    final mm = (minute % 60).toString().padLeft(2, '0');
    return '$day $hour:$mm ${clockHour < 12 ? 'AM' : 'PM'}';
  }

  Widget _weekendRow(AdditionalCyclePeriod period) {
    final outcome = period.outcome;
    final range =
        '${_weekendTime(period.start)} to ${_weekendTime(period.end)}';
    return DecoratedBox(
      decoration: BoxDecoration(
        color: Color.lerp(outcome.background, Colors.white, .42),
        borderRadius: BorderRadius.circular(9),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
        child: LayoutBuilder(
          builder: (context, box) {
            final label = Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(outcome.icon, size: 17, color: outcome.foreground),
                const SizedBox(width: 6),
                Text(
                  outcome.title,
                  style: TextStyle(
                    color: outcome.foreground,
                    fontWeight: FontWeight.w800,
                    fontSize: 13,
                  ),
                ),
              ],
            );
            final detail = Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  range,
                  style: const TextStyle(
                    color: _ink,
                    fontWeight: FontWeight.w700,
                    fontSize: 14,
                  ),
                ),
                if (period.message case final message?)
                  Text(
                    message,
                    style: TextStyle(color: outcome.foreground, fontSize: 12),
                  ),
              ],
            );
            if (box.maxWidth < 560) {
              return Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [label, const SizedBox(height: 4), detail],
              );
            }
            return Row(
              children: [
                SizedBox(width: 160, child: label),
                Expanded(child: detail),
              ],
            );
          },
        ),
      ),
    );
  }

  Widget _week() => Container(
    decoration: BoxDecoration(
      color: Colors.white,
      borderRadius: BorderRadius.circular(19),
      border: Border.all(color: _line),
      boxShadow: const [
        BoxShadow(
          color: Color(0x0D173C69),
          blurRadius: 24,
          offset: Offset(0, 8),
        ),
      ],
    ),
    child: LayoutBuilder(
      builder: (context, box) {
        final aligned =
            box.maxWidth >= 960 &&
            MediaQuery.textScalerOf(context).scale(14) <= 16;
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(22, 17, 22, 16),
              child: Wrap(
                alignment: WrapAlignment.spaceBetween,
                spacing: 14,
                runSpacing: 12,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  const Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Weekly routing schedule',
                        style: TextStyle(
                          color: _ink,
                          fontSize: 23,
                          fontWeight: FontWeight.w800,
                          letterSpacing: -.4,
                        ),
                      ),
                      SizedBox(height: 4),
                      Text(
                        'Each cycle runs from 21:00 the previous day to 21:00 on the listed day.',
                        style: TextStyle(color: _muted, fontSize: 13),
                      ),
                    ],
                  ),
                  const Wrap(
                    spacing: 6,
                    runSpacing: 5,
                    children: [
                      _PeriodChip(outcome: AdditionalCycleOutcome.approval),
                      _PeriodChip(outcome: AdditionalCycleOutcome.direct),
                      _PeriodChip(outcome: AdditionalCycleOutcome.closed),
                    ],
                  ),
                ],
              ),
            ),
            if (aligned)
              const DecoratedBox(
                decoration: BoxDecoration(
                  color: Color(0xFFF7FAFE),
                  border: Border(top: BorderSide(color: _line)),
                ),
                child: Padding(
                  padding: EdgeInsets.symmetric(horizontal: 14),
                  child: Row(
                    children: [
                      SizedBox(width: _dayColumnWidth + 6),
                      Expanded(child: _CycleAxis()),
                      SizedBox(width: _actionsColumnWidth + 8),
                    ],
                  ),
                ),
              ),
            for (final day in _draft!.days) _dayRow(day, aligned: aligned),
            const Padding(
              padding: EdgeInsets.fromLTRB(20, 14, 20, 15),
              child: Text(
                'Edit changes the full order day, from 21:00 the previous evening to 21:00 on the listed day. NON FORMULARY needs Inventory approval during open hours.',
                style: TextStyle(color: _muted, fontSize: 11),
              ),
            ),
          ],
        );
      },
    ),
  );

  Widget _dayRow(AdditionalDayRule day, {required bool aligned}) {
    final changed =
        day.toJson().toString() !=
        _saved!.days[day.day - 1].toJson().toString();
    final periods = _draft!.cyclePeriods(day.day);
    final messages = periods.map((period) => period.message).nonNulls.toSet();
    final heading = Container(
      alignment: Alignment.centerLeft,
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
      decoration: BoxDecoration(
        color: const Color(0xFFEEF3FA),
        borderRadius: BorderRadius.circular(9),
      ),
      child: Text(
        changed ? '${day.name}  •' : day.name,
        style: const TextStyle(
          fontWeight: FontWeight.w800,
          color: _ink,
          fontSize: 14,
        ),
      ),
    );
    final actions = Row(
      mainAxisSize: MainAxisSize.min,
      mainAxisAlignment: MainAxisAlignment.end,
      children: [
        IconButton.outlined(
          key: ValueKey('copy-${day.day}'),
          tooltip: 'Copy ${day.name} to other days',
          style: IconButton.styleFrom(
            foregroundColor: Colors.black,
            side: const BorderSide(color: Color(0xFFBFCDE0)),
            visualDensity: VisualDensity.compact,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(9),
            ),
          ),
          onPressed: _saving ? null : () => _copy(day),
          icon: const Icon(Icons.copy_outlined, size: 16),
        ),
        const SizedBox(width: 6),
        OutlinedButton.icon(
          key: ValueKey('edit-${day.day}'),
          style: OutlinedButton.styleFrom(
            foregroundColor: Colors.black,
            side: const BorderSide(color: Color(0xFFBFCDE0)),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(9),
            ),
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
          ),
          onPressed: _saving ? null : () => _edit(day),
          icon: const Icon(Icons.edit_outlined, size: 15),
          label: const Text('Edit'),
        ),
      ],
    );
    final notes = [
      for (final message in messages)
        Padding(
          padding: const EdgeInsets.only(top: 6),
          child: Text(
            'Branch message: $message',
            style: const TextStyle(fontSize: 12, color: _muted),
          ),
        ),
    ];
    final details = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Wrap(
          spacing: 6,
          runSpacing: 6,
          children: [
            for (final period in periods)
              _PeriodChip(time: _rangeLabel(period), outcome: period.outcome),
          ],
        ),
        ...notes,
      ],
    );
    return Container(
      key: ValueKey('cycle-${day.day}'),
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
      decoration: const BoxDecoration(
        border: Border(top: BorderSide(color: _line)),
      ),
      child: aligned
          ? Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                SizedBox(width: _dayColumnWidth, child: heading),
                const SizedBox(width: 6),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      _CycleTrack(periods: periods),
                      ...notes,
                    ],
                  ),
                ),
                const SizedBox(width: 8),
                SizedBox(width: _actionsColumnWidth, child: actions),
              ],
            )
          : Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Expanded(child: heading),
                    const SizedBox(width: 6),
                    actions,
                  ],
                ),
                const SizedBox(height: 6),
                details,
              ],
            ),
    );
  }

  Widget _inspector() {
    final day = _draft!.days[_previewDay - 1];
    final offset = AdditionalRoutingSettings.fromClock(_previewMinute);
    final closure = day.closureAt(offset);
    final direct = !_nonFormulary && day.directAt(offset);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Container(
          padding: const EdgeInsets.all(22),
          decoration: BoxDecoration(
            color: _soft,
            borderRadius: BorderRadius.circular(20),
            border: Border.all(color: const Color(0xFFDCE3FF)),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const Row(
                children: [
                  Icon(Icons.route_outlined, color: _accent, size: 20),
                  SizedBox(width: 10),
                  Text(
                    'Routing preview',
                    style: TextStyle(
                      color: _ink,
                      fontSize: 17,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              Text(
                _dirty
                    ? 'Previewing your unsaved schedule.'
                    : 'Try a day and time before making changes.',
                style: const TextStyle(fontSize: 12, color: _muted),
              ),
              const SizedBox(height: 20),
              DropdownButtonFormField<int>(
                initialValue: _previewDay,
                isExpanded: true,
                decoration: _input('Day'),
                items: List.generate(
                  7,
                  (i) => DropdownMenuItem(
                    value: i + 1,
                    child: Text(
                      AdditionalDayRule.names[i],
                      style: const TextStyle(fontSize: 13),
                    ),
                  ),
                ),
                onChanged: (v) => setState(() => _previewDay = v!),
              ),
              const SizedBox(height: 12),
              OutlinedButton.icon(
                style: OutlinedButton.styleFrom(
                  foregroundColor: Colors.black,
                  padding: const EdgeInsets.all(16),
                ),
                onPressed: () async {
                  final time = await showTimePicker(
                    context: context,
                    initialTime: TimeOfDay(
                      hour: _previewMinute ~/ 60,
                      minute: _previewMinute % 60,
                    ),
                  );
                  if (time != null && mounted) {
                    setState(
                      () => _previewMinute = time.hour * 60 + time.minute,
                    );
                  }
                },
                icon: const Icon(Icons.schedule, size: 18),
                label: Text(
                  '${minuteLabel(_previewMinute)} UAE · ${_previewMinute >= AdditionalRoutingSettings.cycleStart ? 'Previous day' : 'Order day'}',
                ),
              ),
              const SizedBox(height: 8),
              Material(
                color: Colors.transparent,
                child: SwitchListTile.adaptive(
                  contentPadding: EdgeInsets.zero,
                  activeThumbColor: _accent,
                  title: const Text(
                    'NON FORMULARY',
                    style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700),
                  ),
                  value: _nonFormulary,
                  onChanged: (v) => setState(() => _nonFormulary = v),
                ),
              ),
              const SizedBox(height: 16),
              AnimatedSwitcher(
                duration: MediaQuery.disableAnimationsOf(context)
                    ? Duration.zero
                    : const Duration(milliseconds: 180),
                child: Container(
                  key: ValueKey('$direct-$_nonFormulary-$closure'),
                  width: double.infinity,
                  padding: const EdgeInsets.all(18),
                  decoration: BoxDecoration(
                    color: Colors.white,
                    borderRadius: BorderRadius.circular(14),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Icon(
                        closure != null
                            ? Icons.lock_outline
                            : direct
                            ? Icons.local_shipping_outlined
                            : Icons.fact_check_outlined,
                        color: _accent,
                      ),
                      const SizedBox(height: 10),
                      Text(
                        closure != null
                            ? 'Additional Orders closed'
                            : direct
                            ? 'Sent To Store'
                            : 'Pending For Inventory Approval',
                        style: const TextStyle(
                          color: _ink,
                          fontSize: 16,
                          fontWeight: FontWeight.w800,
                          height: 1.4,
                        ),
                      ),
                      const SizedBox(height: 8),
                      Text(
                        closure ??
                            (_nonFormulary
                                ? 'NON FORMULARY always needs approval.'
                                : direct
                                ? 'A new request goes directly to the Store queue.'
                                : 'Inventory must review the request first.'),
                        style: const TextStyle(
                          color: _muted,
                          fontSize: 12,
                          height: 1.5,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 20),
        _notice(
          'These rules apply to branch Additional Orders. Requests created by Inventory continue to go directly to Store.',
          Icons.info_outline,
        ),
        const SizedBox(height: 14),
        _notice(
          'Changing the schedule does not resend or move existing requests.',
          Icons.lock_outline,
        ),
      ],
    );
  }

  Widget _notice(String text, IconData icon) => Row(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Icon(icon, size: 17, color: _muted),
      const SizedBox(width: 10),
      Expanded(
        child: Text(
          text,
          style: const TextStyle(fontSize: 12, color: _muted, height: 1.6),
        ),
      ),
    ],
  );

  Widget _footer() => Container(
    decoration: const BoxDecoration(
      color: Colors.white,
      border: Border(top: BorderSide(color: _line)),
    ),
    child: SafeArea(
      top: false,
      child: LayoutBuilder(
        builder: (context, box) {
          final compact = box.maxWidth < 520;
          final discard = !_dirty || _saving
              ? null
              : () => setState(() {
                  _draft = _saved;
                  _error = null;
                });
          final status = Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                _dirty ? Icons.edit_note_rounded : Icons.check_circle_outline,
                color: _accent,
                size: 18,
              ),
              const SizedBox(width: 6),
              Flexible(
                child: Text(
                  _dirty
                      ? '$_changed day${_changed == 1 ? '' : 's'} changed · Not saved'
                      : 'Saved schedule',
                  style: const TextStyle(
                    color: _ink,
                    fontWeight: FontWeight.w600,
                    fontSize: 12,
                  ),
                ),
              ),
            ],
          );
          final actions = Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              IconButton(
                tooltip: 'Reload saved settings',
                visualDensity: VisualDensity.compact,
                onPressed: _saving ? null : _reload,
                icon: const Icon(Icons.refresh_rounded, size: 19),
              ),
              if (compact)
                IconButton(
                  tooltip: 'Discard changes',
                  visualDensity: VisualDensity.compact,
                  onPressed: discard,
                  icon: const Icon(Icons.undo_rounded, size: 19),
                )
              else
                TextButton(
                  onPressed: discard,
                  child: const Text('Discard changes'),
                ),
              const SizedBox(width: 4),
              FilledButton.icon(
                key: const ValueKey('save-schedule'),
                style: compact
                    ? _primaryStyle.copyWith(
                        padding: const WidgetStatePropertyAll(
                          EdgeInsets.symmetric(horizontal: 10, vertical: 11),
                        ),
                      )
                    : _primaryStyle,
                onPressed: !_dirty || _saving ? null : _save,
                icon: _saving
                    ? const SizedBox(
                        width: 15,
                        height: 15,
                        child: CircularProgressIndicator(
                          strokeWidth: 2,
                          color: Colors.white,
                        ),
                      )
                    : const Icon(Icons.check_rounded, size: 17),
                label: Text(
                  _saving ? 'Saving…' : 'Save changes',
                  style: const TextStyle(fontSize: 12),
                ),
              ),
            ],
          );
          return Padding(
            padding: EdgeInsets.symmetric(
              horizontal: compact ? 10 : 22,
              vertical: compact ? 8 : 10,
            ),
            child: Row(
              children: [
                Expanded(child: status),
                const SizedBox(width: 6),
                actions,
              ],
            ),
          );
        },
      ),
    ),
  );
}

ButtonStyle get _primaryStyle => FilledButton.styleFrom(
  backgroundColor: _ink,
  foregroundColor: Colors.white,
  disabledBackgroundColor: const Color(0xFFE2E8F0),
  disabledForegroundColor: const Color(0xFF64748B),
  padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 18),
  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
);
InputDecoration _input(String label) => InputDecoration(
  labelText: label,
  filled: true,
  fillColor: Colors.white,
  contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
  border: OutlineInputBorder(
    borderRadius: BorderRadius.circular(10),
    borderSide: const BorderSide(color: _line),
  ),
  enabledBorder: OutlineInputBorder(
    borderRadius: BorderRadius.circular(10),
    borderSide: const BorderSide(color: _line),
  ),
);

String _clockLabel(int minute) => minute < 0
    ? '${minuteLabel(1440 + minute)} prev. day'
    : minuteLabel(minute);

String _rangeLabel(AdditionalCyclePeriod period) =>
    '${_clockLabel(period.start)} – ${_clockLabel(period.end)}';

extension on AdditionalCycleOutcome {
  String get title => switch (this) {
    AdditionalCycleOutcome.approval => 'Inventory approval',
    AdditionalCycleOutcome.direct => 'Direct to Store',
    AdditionalCycleOutcome.closed => 'Closed',
  };

  IconData get icon => switch (this) {
    AdditionalCycleOutcome.approval => Icons.fact_check_outlined,
    AdditionalCycleOutcome.direct => Icons.local_shipping_outlined,
    AdditionalCycleOutcome.closed => Icons.lock_outline,
  };

  Color get background => switch (this) {
    AdditionalCycleOutcome.approval => const Color(0xFFFFF0CF),
    AdditionalCycleOutcome.direct => const Color(0xFFD7F5EE),
    AdditionalCycleOutcome.closed => const Color(0xFFFFE9E8),
  };

  Color get foreground => switch (this) {
    AdditionalCycleOutcome.approval => const Color(0xFF724100),
    AdditionalCycleOutcome.direct => const Color(0xFF075B4E),
    AdditionalCycleOutcome.closed => const Color(0xFF9A2E2B),
  };
}

// One scale for all rows. The evening bands have extra room for their labels.
const _axisTicks = [
  (-180, 0.0),
  (0, .13),
  (360, .33),
  (720, .52),
  (1020, .71),
  (1200, .87),
  (1260, 1.0),
];

double _axisPosition(int minute) {
  for (var i = 1; i < _axisTicks.length; i++) {
    final (end, right) = _axisTicks[i];
    if (minute <= end) {
      final (start, left) = _axisTicks[i - 1];
      return left + (right - left) * (minute - start) / (end - start);
    }
  }
  return 1;
}

class _CycleAxis extends StatelessWidget {
  const _CycleAxis();

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) {
      const labelWidth = 60.0;
      return SizedBox(
        height: 46,
        child: Stack(
          children: [
            const Positioned.fill(
              child: CustomPaint(painter: _CycleGuides(top: 32)),
            ),
            for (final (minute, fraction) in _axisTicks)
              Positioned(
                left: (box.maxWidth * fraction - labelWidth / 2).clamp(
                  0.0,
                  box.maxWidth - labelWidth,
                ),
                top: 5,
                width: labelWidth,
                child: Text(
                  minute < 0 ? '21:00\nPrev. day' : minuteLabel(minute),
                  textAlign: fraction == 0
                      ? TextAlign.left
                      : fraction == 1
                      ? TextAlign.right
                      : TextAlign.center,
                  style: const TextStyle(
                    color: _ink,
                    fontSize: 11,
                    fontWeight: FontWeight.w700,
                    height: 1.15,
                  ),
                ),
              ),
          ],
        ),
      );
    },
  );
}

class _CycleGuides extends CustomPainter {
  const _CycleGuides({this.top = 0});
  final double top;

  @override
  void paint(Canvas canvas, Size size) {
    final pen = Paint()
      ..color = const Color(0xFFABC0DC)
      ..strokeWidth = 1;
    for (final (_, fraction) in _axisTicks) {
      final x = (size.width * fraction).clamp(.5, size.width - .5);
      for (var y = top; y < size.height; y += 5) {
        canvas.drawLine(
          Offset(x, y),
          Offset(x, (y + 2).clamp(top, size.height)),
          pen,
        );
      }
    }
  }

  @override
  bool shouldRepaint(covariant _CycleGuides oldDelegate) =>
      top != oldDelegate.top;
}

class _CycleTrack extends StatelessWidget {
  const _CycleTrack({required this.periods});
  final List<AdditionalCyclePeriod> periods;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) {
      final shortPeriods = periods
          .where(
            (period) =>
                box.maxWidth *
                    (_axisPosition(period.end) - _axisPosition(period.start)) <
                66,
          )
          .toList();
      final bar = SizedBox(
        height: 48,
        child: Stack(
          children: [
            const Positioned.fill(child: CustomPaint(painter: _CycleGuides())),
            for (final period in periods)
              Positioned(
                left: box.maxWidth * _axisPosition(period.start),
                right: box.maxWidth * (1 - _axisPosition(period.end)),
                top: 2,
                bottom: 2,
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 1),
                  child: _TimelineBlock(period: period),
                ),
              ),
          ],
        ),
      );
      if (shortPeriods.isEmpty) return bar;
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          bar,
          const SizedBox(height: 4),
          Wrap(
            spacing: 5,
            runSpacing: 4,
            children: [
              for (final period in shortPeriods)
                _PeriodChip(outcome: period.outcome, time: _rangeLabel(period)),
            ],
          ),
        ],
      );
    },
  );
}

class _TimelineBlock extends StatelessWidget {
  const _TimelineBlock({required this.period});
  final AdditionalCyclePeriod period;

  @override
  Widget build(BuildContext context) {
    final outcome = period.outcome;
    final range = _rangeLabel(period);
    return Tooltip(
      message: '${outcome.title} · $range',
      child: LayoutBuilder(
        builder: (context, box) {
          final showText = box.maxWidth >= 64;
          final showIcon = box.maxWidth >= 103;
          return DecoratedBox(
            decoration: BoxDecoration(
              gradient: LinearGradient(
                colors: [
                  Color.lerp(outcome.background, Colors.white, .18)!,
                  outcome.background,
                ],
              ),
              borderRadius: BorderRadius.circular(8),
            ),
            child: Padding(
              padding: EdgeInsets.symmetric(horizontal: showText ? 6 : 0),
              child: showText
                  ? Row(
                      children: [
                        if (showIcon) ...[
                          Icon(
                            outcome.icon,
                            color: outcome.foreground,
                            size: 17,
                          ),
                          const SizedBox(width: 6),
                        ],
                        Expanded(
                          child: Column(
                            mainAxisAlignment: MainAxisAlignment.center,
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                outcome.title,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  color: outcome.foreground,
                                  fontWeight: FontWeight.w800,
                                  fontSize: 11,
                                ),
                              ),
                              Text(
                                box.maxWidth < 115
                                    ? '${minuteLabel(period.start % 1440)}–${minuteLabel(period.end % 1440)}'
                                    : range,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  color: outcome.foreground,
                                  fontSize: 10,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                    )
                  : box.maxWidth >= 20
                  ? Center(
                      child: Icon(
                        outcome.icon,
                        size: 13,
                        color: outcome.foreground,
                      ),
                    )
                  : const SizedBox.shrink(),
            ),
          );
        },
      ),
    );
  }
}

class _PeriodChip extends StatelessWidget {
  const _PeriodChip({this.time, required this.outcome});
  final String? time;
  final AdditionalCycleOutcome outcome;

  @override
  Widget build(BuildContext context) => DecoratedBox(
    decoration: BoxDecoration(
      color: outcome.background,
      borderRadius: BorderRadius.circular(10),
    ),
    child: Padding(
      padding: const EdgeInsets.symmetric(vertical: 7, horizontal: 9),
      child: Wrap(
        crossAxisAlignment: WrapCrossAlignment.center,
        spacing: 5,
        runSpacing: 3,
        children: [
          Icon(outcome.icon, size: 15, color: outcome.foreground),
          Text(
            outcome.title,
            style: TextStyle(
              color: outcome.foreground,
              fontWeight: FontWeight.w700,
              fontSize: 11,
            ),
          ),
          if (time != null)
            Text(
              time!,
              style: TextStyle(color: outcome.foreground, fontSize: 11),
            ),
        ],
      ),
    ),
  );
}

class _EditableHours {
  _EditableHours(AdditionalTimeWindow window)
    : start = AdditionalRoutingSettings.clockLabel(window.start),
      end = AdditionalRoutingSettings.clockLabel(window.end);

  String start;
  String end;

  static final _clock = RegExp(r'^([0-9]{1,2}):?([0-9]{2})$');

  static int? _parse(String text, {required bool end}) {
    final match = _clock.firstMatch(text.trim());
    if (match == null) return null;
    final hour = int.parse(match[1]!);
    final minute = int.parse(match[2]!);
    if (hour == 24 && minute == 0) {
      return AdditionalRoutingSettings.fromClock(0, end: end);
    }
    if (hour >= 24 || minute >= 60) return null;
    return AdditionalRoutingSettings.fromClock(hour * 60 + minute, end: end);
  }

  AdditionalTimeWindow? get window {
    final from = _parse(start, end: false);
    final until = _parse(end, end: true);
    return from == null || until == null
        ? null
        : AdditionalTimeWindow(from, until);
  }
}

class _DayEditor extends StatefulWidget {
  const _DayEditor({required this.day});
  final AdditionalDayRule day;

  @override
  State<_DayEditor> createState() => _DayEditorState();
}

class _DayEditorState extends State<_DayEditor> {
  late var _mode = widget.day.mode;
  String get _previousDay => AdditionalDayRule.names[(widget.day.day + 5) % 7];
  late final _windows = widget.day.windows.map(_EditableHours.new).toList();
  late final _closed = widget.day.closedWindows
      .map(_EditableHours.new)
      .toList();
  late final _message = TextEditingController(text: widget.day.closedMessage);

  bool get _hasClosures =>
      _mode == AdditionalRoutingMode.closed || _closed.isNotEmpty;

  AdditionalDayRule get _rule => AdditionalDayRule(
    widget.day.day,
    _mode,
    _mode == AdditionalRoutingMode.windows
        ? _windows.map((period) => period.window).nonNulls.toList()
        : const [],
    _mode == AdditionalRoutingMode.closed
        ? const []
        : _closed.map((period) => period.window).nonNulls.toList(),
    _message.text,
  );

  String? get _editorError {
    final active = [
      if (_mode == AdditionalRoutingMode.windows) ..._windows,
      if (_mode != AdditionalRoutingMode.closed) ..._closed,
    ];
    if (active.any((period) => period.window == null)) {
      return 'Enter a valid start and end in 24-hour time, such as 17:00.';
    }
    return _rule.error;
  }

  @override
  void dispose() {
    _message.dispose();
    super.dispose();
  }

  void _selectMode(AdditionalRoutingMode mode) {
    setState(() {
      _mode = mode;
      if (mode == AdditionalRoutingMode.windows && _windows.isEmpty) {
        _windows.add(
          _EditableHours(
            const AdditionalTimeWindow(
              AdditionalRoutingSettings.storeStart,
              AdditionalRoutingSettings.cycleEnd,
            ),
          ),
        );
      }
    });
  }

  Widget _modeOptions() => LayoutBuilder(
    builder: (context, box) {
      final wide = box.maxWidth >= 495;
      return Wrap(
        spacing: 9,
        runSpacing: 8,
        children: [
          for (final (mode, title, description, icon, color) in const [
            (
              AdditionalRoutingMode.approval,
              'Inventory approval',
              'Approval required for the order day',
              Icons.fact_check_outlined,
              Color(0xFF8C560B),
            ),
            (
              AdditionalRoutingMode.direct,
              'Direct to Store',
              'Send directly for the order day',
              Icons.local_shipping_outlined,
              Color(0xFF087161),
            ),
            (
              AdditionalRoutingMode.windows,
              'Scheduled Store hours',
              'Approval outside the chosen times',
              Icons.schedule_outlined,
              _accent,
            ),
            (
              AdditionalRoutingMode.closed,
              'Close the full order day',
              'Block branch Additional Orders',
              Icons.lock_outline,
              Color(0xFF9A2E2B),
            ),
          ])
            SizedBox(
              width: wide ? (box.maxWidth - 9) / 2 : box.maxWidth,
              child: Semantics(
                selected: _mode == mode,
                child: OutlinedButton(
                  key: ValueKey('mode-${mode.name}'),
                  onPressed: () => _selectMode(mode),
                  style: OutlinedButton.styleFrom(
                    foregroundColor: Colors.black,
                    backgroundColor: _mode == mode
                        ? color.withValues(alpha: .08)
                        : Colors.white,
                    side: BorderSide(
                      color: _mode == mode
                          ? color.withValues(alpha: .58)
                          : _line,
                    ),
                    padding: const EdgeInsets.symmetric(
                      horizontal: 11,
                      vertical: 9,
                    ),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(11),
                    ),
                  ),
                  child: Row(
                    children: [
                      Container(
                        width: 31,
                        height: 31,
                        decoration: BoxDecoration(
                          color: color.withValues(alpha: .10),
                          borderRadius: BorderRadius.circular(8),
                        ),
                        child: Icon(icon, color: color, size: 17),
                      ),
                      const SizedBox(width: 9),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              title,
                              style: const TextStyle(
                                fontSize: 13,
                                fontWeight: FontWeight.w800,
                              ),
                            ),
                            const SizedBox(height: 2),
                            Text(
                              description,
                              style: const TextStyle(
                                color: _muted,
                                fontSize: 11,
                              ),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(width: 5),
                      Icon(
                        _mode == mode
                            ? Icons.check_circle_rounded
                            : Icons.radio_button_unchecked,
                        color: _mode == mode ? color : const Color(0xFF8294AA),
                        size: 17,
                      ),
                    ],
                  ),
                ),
              ),
            ),
        ],
      );
    },
  );

  Widget _clockInput({
    required _EditableHours period,
    required bool end,
    required bool compact,
    required bool closing,
    required int index,
  }) {
    final name = end ? 'End' : 'Start';
    final offset = _EditableHours._parse(
      end ? period.end : period.start,
      end: end,
    );
    final color = const Color(0xFFCDD9E8);
    return TextFormField(
      key: ValueKey(
        '${closing ? 'closing' : 'store'}-${end ? 'end' : 'start'}-$index',
      ),
      initialValue: end ? period.end : period.start,
      onChanged: (text) => setState(() {
        if (end) {
          period.end = text;
        } else {
          period.start = text;
        }
      }),
      keyboardType: TextInputType.datetime,
      textInputAction: TextInputAction.next,
      autocorrect: false,
      selectAllOnFocus: true,
      style: const TextStyle(
        color: _ink,
        fontSize: 17,
        fontWeight: FontWeight.w800,
        fontFeatures: [FontFeature.tabularFigures()],
      ),
      decoration: InputDecoration(
        labelText: compact ? name : null,
        hintText: 'HH:MM',
        helperText: offset == null
            ? ' '
            : offset < 180
            ? _previousDay
            : widget.day.name,
        helperStyle: const TextStyle(color: _muted, fontSize: 10),
        hintStyle: const TextStyle(
          color: _muted,
          fontSize: 12,
          fontWeight: FontWeight.w500,
        ),
        prefixIcon: compact
            ? null
            : const Icon(Icons.schedule_outlined, size: 17),
        prefixIconColor: _muted,
        prefixIconConstraints: const BoxConstraints(minWidth: 35),
        filled: true,
        fillColor: Colors.white,
        contentPadding: const EdgeInsets.symmetric(
          horizontal: 10,
          vertical: 11,
        ),
        border: OutlineInputBorder(borderRadius: BorderRadius.circular(8)),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(8),
          borderSide: BorderSide(color: color),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(8),
          borderSide: const BorderSide(color: _accent, width: 1.5),
        ),
      ),
    );
  }

  String _durationLabel(AdditionalTimeWindow? window) {
    if (window == null || window.end <= window.start) return '—';
    final minutes = window.end - window.start;
    final hours = minutes ~/ 60;
    final rest = minutes % 60;
    return [if (hours > 0) '${hours}h', if (rest > 0) '${rest}m'].join(' ');
  }

  Widget _hoursGrid(List<_EditableHours> values, {required bool closing}) {
    if (values.isEmpty) {
      return DecoratedBox(
        decoration: BoxDecoration(
          color: const Color(0xFFF5F8FC),
          borderRadius: BorderRadius.circular(10),
        ),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 11),
          child: Text(
            closing
                ? 'No closing periods set.'
                : 'Add the hours when branches can send directly to Store.',
            style: const TextStyle(color: _muted, fontSize: 12),
          ),
        ),
      );
    }
    return LayoutBuilder(
      builder: (context, box) {
        final compact = box.maxWidth < 410;
        const labelStyle = TextStyle(
          color: _muted,
          fontWeight: FontWeight.w700,
          fontSize: 11,
        );
        const gap = SizedBox(width: 10);
        return DecoratedBox(
          decoration: BoxDecoration(
            color: const Color(0xFFF4F7FC),
            border: Border.all(color: const Color(0xFFE1EAF5)),
            borderRadius: BorderRadius.circular(11),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (!compact)
                const Padding(
                  padding: EdgeInsets.fromLTRB(12, 9, 12, 2),
                  child: Row(
                    children: [
                      Expanded(child: Text('Start time', style: labelStyle)),
                      gap,
                      Expanded(child: Text('End time', style: labelStyle)),
                      gap,
                      SizedBox(
                        width: 84,
                        child: Text('Duration', style: labelStyle),
                      ),
                      SizedBox(width: 34),
                    ],
                  ),
                ),
              for (var i = 0; i < values.length; i++) ...[
                if (i > 0) const Divider(height: 1, color: _line),
                Padding(
                  key: ObjectKey(values[i]),
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 8,
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Expanded(
                            child: _clockInput(
                              period: values[i],
                              end: false,
                              compact: compact,
                              closing: closing,
                              index: i,
                            ),
                          ),
                          gap,
                          Expanded(
                            child: _clockInput(
                              period: values[i],
                              end: true,
                              compact: compact,
                              closing: closing,
                              index: i,
                            ),
                          ),
                          if (!compact) ...[
                            gap,
                            SizedBox(
                              width: 84,
                              child: Text(
                                _durationLabel(values[i].window),
                                style: const TextStyle(
                                  color: _ink,
                                  fontWeight: FontWeight.w700,
                                  fontSize: 13,
                                ),
                              ),
                            ),
                          ],
                          SizedBox(
                            width: 34,
                            child: IconButton(
                              color: Colors.black,
                              tooltip: 'Remove period',
                              visualDensity: VisualDensity.compact,
                              onPressed: () =>
                                  setState(() => values.removeAt(i)),
                              icon: const Icon(Icons.delete_outline, size: 17),
                            ),
                          ),
                        ],
                      ),
                      if (compact)
                        Padding(
                          padding: const EdgeInsets.only(top: 4),
                          child: Text(
                            'Duration  ${_durationLabel(values[i].window)}',
                            style: labelStyle,
                          ),
                        ),
                    ],
                  ),
                ),
              ],
            ],
          ),
        );
      },
    );
  }

  Widget _hoursSection({
    required String title,
    required String description,
    required AdditionalCycleOutcome tone,
    List<_EditableHours>? periods,
  }) {
    final closing = tone == AdditionalCycleOutcome.closed;
    final allowAdd = periods != null && periods.length < 8;
    return Container(
      padding: const EdgeInsets.all(13),
      decoration: BoxDecoration(
        color: Colors.white,
        border: Border.all(color: _line),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Wrap(
            alignment: WrapAlignment.spaceBetween,
            runSpacing: 7,
            spacing: 12,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Container(
                    width: 29,
                    height: 29,
                    decoration: BoxDecoration(
                      color: tone.background,
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: Icon(tone.icon, size: 16, color: tone.foreground),
                  ),
                  const SizedBox(width: 8),
                  Text(
                    title,
                    style: const TextStyle(
                      color: _ink,
                      fontSize: 14,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                ],
              ),
              if (periods != null)
                OutlinedButton.icon(
                  style: OutlinedButton.styleFrom(
                    foregroundColor: Colors.black,
                    backgroundColor: Colors.white,
                    side: const BorderSide(color: Color(0xFFD4E1EF)),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(9),
                    ),
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 7,
                    ),
                  ),
                  onPressed: !allowAdd
                      ? null
                      : () => setState(
                          () => periods.add(
                            _EditableHours(
                              closing
                                  ? const AdditionalTimeWindow(900, 960)
                                  : const AdditionalTimeWindow(720, 900),
                            ),
                          ),
                        ),
                  icon: const Icon(Icons.add_rounded, size: 16),
                  label: Text(
                    closing ? 'Add closing hours' : 'Add time window',
                  ),
                ),
            ],
          ),
          const SizedBox(height: 6),
          Text(
            description,
            style: const TextStyle(color: _muted, fontSize: 12),
          ),
          if (periods != null) ...[
            const SizedBox(height: 9),
            _hoursGrid(periods, closing: closing),
          ],
          if (closing && _hasClosures) ...[
            const SizedBox(height: 12),
            _messageField(),
          ],
        ],
      ),
    );
  }

  Widget _messageField() => TextField(
    key: const ValueKey('branch-closure-message'),
    controller: _message,
    onChanged: (_) => setState(() {}),
    minLines: 2,
    maxLines: 4,
    maxLength: 240,
    decoration: const InputDecoration(
      labelText: 'Message shown to branches',
      hintText: 'Store Closed Today',
      filled: true,
      fillColor: Colors.white,
      border: OutlineInputBorder(),
    ),
  );

  void _apply() {
    final rule = _rule;
    List<AdditionalTimeWindow> sorted(List<AdditionalTimeWindow> windows) =>
        [...windows]..sort((a, b) => a.start.compareTo(b.start));
    Navigator.pop(
      context,
      AdditionalDayRule(
        rule.day,
        rule.mode,
        sorted(rule.windows),
        sorted(rule.closedWindows),
        rule.closedMessage,
      ),
    );
  }

  @override
  Widget build(BuildContext context) => Dialog(
    clipBehavior: Clip.antiAlias,
    backgroundColor: Colors.white,
    insetPadding: const EdgeInsets.all(14),
    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(19)),
    child: ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 650),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          DashboardWaveHeader(
            palette: _palette,
            modal: true,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(19, 14, 12, 14),
              child: Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Edit ${widget.day.name}',
                          style: const TextStyle(
                            color: Colors.white,
                            fontWeight: FontWeight.w800,
                            fontSize: 22,
                          ),
                        ),
                        const SizedBox(height: 3),
                        Text(
                          '$_previousDay 21:00 → ${widget.day.name} 21:00 · UAE',
                          style: TextStyle(
                            color: Color(0xFFE1ECFB),
                            fontSize: 12,
                          ),
                        ),
                      ],
                    ),
                  ),
                  IconButton(
                    style: IconButton.styleFrom(
                      foregroundColor: Colors.white,
                      backgroundColor: const Color(0xFF204A80),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(10),
                      ),
                    ),
                    tooltip: 'Close editor',
                    onPressed: () => Navigator.pop(context),
                    icon: const Icon(Icons.close_rounded, size: 19),
                  ),
                ],
              ),
            ),
          ),
          Flexible(
            child: SingleChildScrollView(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Text(
                    'Routing rule',
                    style: TextStyle(
                      color: _ink,
                      fontSize: 16,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                  const SizedBox(height: 8),
                  _modeOptions(),
                  if (_mode == AdditionalRoutingMode.windows) ...[
                    const SizedBox(height: 12),
                    _hoursSection(
                      title: 'Direct-to-Store hours',
                      description:
                          'Inventory approval applies outside these periods.',
                      tone: AdditionalCycleOutcome.direct,
                      periods: _windows,
                    ),
                  ],
                  const SizedBox(height: 12),
                  _hoursSection(
                    title: _mode == AdditionalRoutingMode.closed
                        ? 'Branch closure'
                        : 'Closing hours',
                    description: _mode == AdditionalRoutingMode.closed
                        ? 'Branches cannot place Additional Orders from $_previousDay at 21:00 until ${widget.day.name} at 21:00.'
                        : 'Branches cannot add or send requests during these periods.',
                    tone: AdditionalCycleOutcome.closed,
                    periods: _mode == AdditionalRoutingMode.closed
                        ? null
                        : _closed,
                  ),
                  if ((_mode == AdditionalRoutingMode.windows ||
                          _closed.isNotEmpty) &&
                      _mode != AdditionalRoutingMode.closed)
                    const Padding(
                      padding: EdgeInsets.only(top: 8),
                      child: Text(
                        'UAE time · 21:00 as a start means the previous evening. 21:00 as an end means the listed day.',
                        style: TextStyle(color: _muted, fontSize: 11),
                      ),
                    ),
                  if (_editorError case final error?)
                    Padding(
                      padding: const EdgeInsets.only(top: 8),
                      child: Text(
                        error,
                        style: const TextStyle(
                          color: Color(0xFF9A2E2B),
                          fontSize: 12,
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 11),
            decoration: const BoxDecoration(
              color: Color(0xFFF7FAFE),
              border: Border(top: BorderSide(color: _line)),
            ),
            child: Wrap(
              alignment: WrapAlignment.end,
              spacing: 8,
              runSpacing: 6,
              children: [
                TextButton(
                  style: TextButton.styleFrom(foregroundColor: Colors.black),
                  onPressed: () => Navigator.pop(context),
                  child: const Text('Cancel'),
                ),
                FilledButton.icon(
                  key: const ValueKey('apply-day'),
                  style: _primaryStyle,
                  onPressed: _editorError == null ? _apply : null,
                  icon: const Icon(Icons.check_rounded, size: 17),
                  label: const Text('Apply to schedule'),
                ),
              ],
            ),
          ),
        ],
      ),
    ),
  );
}
