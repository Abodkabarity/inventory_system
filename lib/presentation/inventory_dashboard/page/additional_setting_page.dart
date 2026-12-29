import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import '../../../data/repositories/additional_routing_repository.dart';
import '../../../data/repositories/additional_date_closure_repository.dart';
import '../widgets/additional_date_closures_panel.dart';
import '../../../domain/entities/additional_routing_settings.dart';

const _ink = Color(0xFF102344);
const _accent = Color(0xFF2468BE);
const _muted = Color(0xFF64748B);
const _line = Color(0xFFE6EAF2);
const _soft = Color(0xFFEEF5FE);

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
  int? _expanded;
  final _exceptionsKey = GlobalKey();
  // Keep the last open rule only as an editable suggestion for this session.
  final _paused = <int, AdditionalDayRule>{};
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
          _paused.clear();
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
      '${changes.map((d) => _describe(_draft!, d)).join('\n\n')}\n\nNew branch requests will use this schedule immediately. Existing orders keep their status.',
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

  Future<void> _edit(AdditionalDayRule day, {bool reopening = false}) async {
    final result = await showDialog<AdditionalDayRule>(
      context: context,
      builder: (_) => _DayEditor(day: day, reopening: reopening),
    );
    if (result != null && mounted) {
      setState(() {
        if (!_allClosed(day) && _allClosed(result)) _paused[day.day] = day;
        _draft = _draft!.withDay(result);
      });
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
                  Text(
                    _describe(_draft!, source),
                    style: const TextStyle(color: _muted),
                  ),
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
          final target = _draft!.days[day - 1];
          if (_allClosed(source) && !_allClosed(target)) _paused[day] = target;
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
                : LayoutBuilder(builder: (_, box) => _workspace(box)),
          ),
          if (_draft != null && !_loading) _footer(),
        ],
      ),
    ),
  );
  Future<void> _chooseEditDay({bool showPreset = false}) async {
    final selected = await showDialog<AdditionalDayRule>(
      context: context,
      builder: (context) => SimpleDialog(
        backgroundColor: Colors.white,
        title: const Text(
          'Edit schedule',
          style: TextStyle(color: _ink, fontWeight: FontWeight.w800),
        ),
        children: [
          if (showPreset)
            SimpleDialogOption(
              onPressed: () {
                Navigator.of(context).pop();
                _preset();
              },
              child: const _Label(
                Icons.calendar_view_week_rounded,
                'Set weekday Store hours',
                color: _accent,
              ),
            ),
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

  Future<void> _toggleDay(AdditionalDayRule day) async {
    if (_saving) return;
    if (_allClosed(day)) {
      final prior = _paused[day.day];
      final original = _saved!.days[day.day - 1];
      final option =
          prior ??
          (!_allClosed(original)
              ? original
              : AdditionalDayRule(day.day, AdditionalRoutingMode.approval));
      await _edit(option, reopening: true);
      return;
    }
    final stopped = await showDialog<AdditionalDayRule>(
      context: context,
      builder: (_) => _StopDay(day: day),
    );
    if (mounted && stopped != null) {
      setState(() {
        _paused[day.day] = day;
        _draft = _draft!.withDay(stopped);
        _expanded = null;
      });
    }
  }

  bool _allClosed(AdditionalDayRule d) =>
      d.mode == AdditionalRoutingMode.closed ||
      (d.closedWindows.isNotEmpty &&
          _draft!
              .withDay(d)
              .cyclePeriods(d.day)
              .every((p) => p.outcome == AdditionalCycleOutcome.closed));

  Future<void> _preset() async {
    if (!await _confirm(
          'Set weekday Store hours?',
          'Monday to Friday, 17:00 – 21:00 goes directly to Store. Other open hours require Inventory approval. Closed days and closing hours stay unchanged.',
          'Apply to weekdays',
        ) ||
        !mounted) {
      return;
    }
    setState(() => _draft = _draft!.withWeekdayCycle());
  }

  Widget _workspace(BoxConstraints box) {
    final scale = MediaQuery.textScalerOf(context).scale(14) / 14;
    final narrow = box.maxWidth < 680 * scale;
    final split = box.maxWidth >= 1110 * scale;
    final side = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (_dateClosuresRepository case final repository?) ...[
          AdditionalDateClosuresPanel(
            key: _exceptionsKey,
            repository: repository,
          ),
          const SizedBox(height: 16),
        ],
        _weekendSummary(),
        const SizedBox(height: 16),
        _panel(
          child: ExpansionTile(
            shape: const Border(),
            collapsedShape: const Border(),
            title: const Text('Test a day and time', style: _subhead),
            leading: const Icon(
              Icons.query_stats_rounded,
              color: _accent,
              size: 21,
            ),
            childrenPadding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
            children: [_inspector()],
          ),
        ),
      ],
    );
    return SingleChildScrollView(
      padding: EdgeInsets.fromLTRB(
        narrow ? 12 : 24,
        narrow ? 16 : 24,
        narrow ? 12 : 24,
        24,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Wrap(
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            runSpacing: 12,
            spacing: 12,
            children: [
              Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Additional Order Settings',
                    style: TextStyle(
                      color: _ink,
                      fontSize: narrow ? 22 : 28,
                      fontWeight: FontWeight.w800,
                      letterSpacing: -.6,
                    ),
                  ),
                  const SizedBox(height: 6),
                  const Wrap(
                    spacing: 18,
                    runSpacing: 6,
                    children: [
                      _Label(Icons.storefront_outlined, 'All branches'),
                      _Label(Icons.schedule_rounded, 'UAE time (UTC+4)'),
                    ],
                  ),
                ],
              ),
              Wrap(
                spacing: 10,
                runSpacing: 8,
                children: [
                  if (!narrow)
                    OutlinedButton.icon(
                      onPressed: _saving ? null : _preset,
                      style: _outline(_ink),
                      icon: const Icon(
                        Icons.calendar_view_week_rounded,
                        size: 17,
                      ),
                      label: const Text('Set weekday Store hours'),
                    ),
                  if (!split && _dateClosuresRepository != null)
                    OutlinedButton.icon(
                      onPressed: () {
                        final target = _exceptionsKey.currentContext;
                        if (target != null) {
                          Scrollable.ensureVisible(
                            target,
                            duration: const Duration(milliseconds: 260),
                          );
                        }
                      },
                      style: _outline(_ink),
                      icon: const Icon(Icons.event_busy_outlined, size: 17),
                      label: const Text('One-time closure'),
                    ),
                  FilledButton.icon(
                    onPressed: _saving
                        ? null
                        : () => _chooseEditDay(showPreset: narrow),
                    style: _primaryStyle,
                    icon: const Icon(Icons.edit_calendar_outlined, size: 18),
                    label: const Text('Edit schedule'),
                  ),
                ],
              ),
            ],
          ),
          const SizedBox(height: 22),
          if (_error != null)
            Padding(
              padding: const EdgeInsets.only(bottom: 14),
              child: _notice(_error!, Icons.error_outline),
            ),
          if (split)
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(child: _week()),
                const SizedBox(width: 18),
                SizedBox(
                  width: (box.maxWidth * .268).clamp(312.0, 400.0),
                  child: side,
                ),
              ],
            )
          else ...[
            _week(),
            const SizedBox(height: 16),
            side,
          ],
          if (_saved!.updatedAt != null)
            Padding(
              padding: const EdgeInsets.only(top: 16),
              child: Text(
                'Last saved ${DateFormat('dd MMM yyyy, HH:mm').format(_saved!.updatedAt!.toUtc().add(const Duration(hours: 4)))} UAE${_saved!.updatedBy == null ? '' : ' · ${_saved!.updatedBy}'}',
                style: _small,
              ),
            ),
        ],
      ),
    );
  }

  Widget _week() => _panel(
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const Padding(
          padding: EdgeInsets.fromLTRB(20, 18, 20, 16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Weekly routing schedule',
                style: TextStyle(
                  fontSize: 19,
                  fontWeight: FontWeight.w800,
                  color: _ink,
                  letterSpacing: -.3,
                ),
              ),
              SizedBox(height: 5),
              Text(
                'Each order day lasts 24 hours, from 21:00 the evening before to 21:00 on the selected day.',
                style: _small,
              ),
            ],
          ),
        ),
        for (final day in _draft!.days) _dayRow(day),
        const Divider(height: 1, color: _line),
        Padding(
          padding: const EdgeInsets.all(16),
          child: _notice(
            'NON FORMULARY orders need Inventory approval during open hours. Closed hours block all branch orders.',
            Icons.info_outline_rounded,
          ),
        ),
      ],
    ),
  );

  Widget _dayRow(AdditionalDayRule d) {
    final periods = _draft!.cyclePeriods(d.day);
    final closed = periods.every(
      (p) => p.outcome == AdditionalCycleOutcome.closed,
    );
    final expanded = _expanded == d.day;
    final changed =
        d.toJson().toString() != _saved!.days[d.day - 1].toJson().toString();
    final direct = periods
        .where((p) => p.outcome == AdditionalCycleOutcome.direct)
        .toList();
    final approval = periods.any(
      (p) => p.outcome == AdditionalCycleOutcome.approval,
    );
    final partial =
        !closed &&
        periods.any((p) => p.outcome == AdditionalCycleOutcome.closed);
    final tone = closed
        ? AdditionalCycleOutcome.closed
        : direct.isNotEmpty
        ? AdditionalCycleOutcome.direct
        : AdditionalCycleOutcome.approval;
    final label = closed
        ? 'Closed for 24 hours'
        : direct.isEmpty
        ? 'Inventory approval'
        : 'Direct to Store';
    final detail = closed
        ? d.closedMessage
        : direct.isNotEmpty && approval
        ? direct.map((p) => _shortRange(d.day, p)).join('  ·  ')
        : partial
        ? 'During open hours'
        : 'Full day · 24 hours';
    void toggle() => setState(() => _expanded = expanded ? null : d.day);
    final name = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Flexible(
              child: Text(
                d.name,
                style: const TextStyle(
                  fontSize: 16,
                  fontWeight: FontWeight.w800,
                  color: _ink,
                ),
              ),
            ),
            if (changed)
              const Padding(
                padding: EdgeInsets.only(left: 7),
                child: Tooltip(
                  message: 'Unsaved changes',
                  child: Icon(Icons.circle, color: _accent, size: 7),
                ),
              ),
          ],
        ),
        const SizedBox(height: 4),
        Text(_spanDay(d.day, short: true), style: _small),
      ],
    );
    final rule = Row(
      crossAxisAlignment: CrossAxisAlignment.center,
      children: [
        _symbol(tone),
        const SizedBox(width: 11),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (approval && direct.isNotEmpty) ...[
                LayoutBuilder(
                  builder: (context, box) {
                    final stacked =
                        box.maxWidth <
                            18 * MediaQuery.textScalerOf(context).scale(14) ||
                        direct.length > 1;
                    return Text(
                      stacked
                          ? 'Direct to Store\n$detail'
                          : 'Direct to Store  ·  $detail',
                      style: TextStyle(
                        fontSize: 14,
                        fontWeight: FontWeight.w700,
                        color: tone.foreground,
                      ),
                    );
                  },
                ),
                const SizedBox(height: 3),
                const Text(
                  'Inventory approval at other open times',
                  style: _small,
                ),
              ] else ...[
                Text(
                  label,
                  style: TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.w700,
                    color: tone.foreground,
                  ),
                ),
                const SizedBox(height: 3),
                Text(
                  detail,
                  style: _small,
                  maxLines: expanded ? null : 2,
                  overflow: expanded ? null : TextOverflow.ellipsis,
                ),
              ],
              if (partial)
                Text(
                  'Closed  ${periods.where((p) => p.outcome == AdditionalCycleOutcome.closed).map((p) => _shortRange(d.day, p)).join('  ·  ')}',
                  style: const TextStyle(
                    color: _red,
                    fontWeight: FontWeight.w600,
                    fontSize: 13,
                  ),
                ),
            ],
          ),
        ),
      ],
    );
    final actions = Wrap(
      spacing: 4,
      runSpacing: 5,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        TextButton.icon(
          key: ValueKey('edit-${d.day}'),
          style: TextButton.styleFrom(
            foregroundColor: _accent,
            padding: const EdgeInsets.symmetric(horizontal: 10),
          ),
          onPressed: _saving ? null : () => _edit(d),
          icon: const Icon(Icons.edit_outlined, size: 17),
          label: const Text('Edit'),
        ),
        IconButton(
          key: ValueKey('copy-${d.day}'),
          tooltip: 'Copy ${d.name} to other days',
          color: _muted,
          icon: const Icon(Icons.copy_rounded, size: 17),
          onPressed: _saving ? null : () => _copy(d),
        ),
        SizedBox(
          width: 38 + MediaQuery.textScalerOf(context).scale(86),
          child: OutlinedButton.icon(
            key: ValueKey('stop-${d.day}'),
            onPressed: _saving ? null : () => _toggleDay(d),
            style: _outline(closed ? _green : _red, compact: true),
            icon: Icon(
              closed ? Icons.lock_open_rounded : Icons.block_rounded,
              size: 16,
            ),
            label: Text(
              closed ? 'Reopen' : 'Stop orders',
              textAlign: TextAlign.center,
              style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w700),
            ),
          ),
        ),
      ],
    );
    return Material(
      key: ValueKey('cycle-${d.day}'),
      color: closed
          ? const Color(0xFFFFF7F7)
          : expanded
          ? const Color(0xFFF5F9FF)
          : Colors.white,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const Divider(height: 1, color: _line),
          LayoutBuilder(
            builder: (context, box) {
              final compact =
                  box.maxWidth <
                  690 * MediaQuery.textScalerOf(context).scale(14) / 14;
              final day = Row(
                children: [
                  AnimatedRotation(
                    turns: expanded ? .25 : 0,
                    duration: const Duration(milliseconds: 160),
                    child: const Icon(
                      Icons.chevron_right_rounded,
                      color: _muted,
                      size: 19,
                    ),
                  ),
                  const SizedBox(width: 7),
                  Expanded(child: name),
                ],
              );
              return Padding(
                padding: EdgeInsets.fromLTRB(
                  8,
                  compact ? 13 : 7,
                  14,
                  compact ? 10 : 7,
                ),
                child: compact
                    ? Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          InkWell(
                            key: ValueKey('expand-${d.day}'),
                            onTap: toggle,
                            child: day,
                          ),
                          Padding(
                            padding: const EdgeInsets.fromLTRB(26, 12, 0, 6),
                            child: rule,
                          ),
                          Padding(
                            padding: const EdgeInsets.only(left: 12),
                            child: actions,
                          ),
                        ],
                      )
                    : Row(
                        children: [
                          Expanded(
                            child: InkWell(
                              key: ValueKey('expand-${d.day}'),
                              onTap: toggle,
                              borderRadius: BorderRadius.circular(9),
                              child: Padding(
                                padding: const EdgeInsets.symmetric(
                                  vertical: 8,
                                ),
                                child: Row(
                                  children: [
                                    SizedBox(
                                      width: box.maxWidth < 850 ? 192 : 226,
                                      child: day,
                                    ),
                                    Expanded(child: rule),
                                  ],
                                ),
                              ),
                            ),
                          ),
                          const SizedBox(width: 8),
                          actions,
                        ],
                      ),
              );
            },
          ),
          AnimatedSize(
            duration: const Duration(milliseconds: 180),
            alignment: Alignment.topCenter,
            child: expanded
                ? Padding(
                    padding: const EdgeInsets.fromLTRB(24, 0, 20, 14),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        for (final p in periods)
                          _period(p, _fullRange(d.day, p)),
                        if (d.hasClosures)
                          Text(
                            'Branch message: ${d.closedMessage}',
                            style: _small,
                          ),
                      ],
                    ),
                  )
                : const SizedBox(width: double.infinity),
          ),
        ],
      ),
    );
  }

  Widget _weekendSummary() => _panel(
    key: const ValueKey('weekend-summary'),
    child: Padding(
      padding: const EdgeInsets.all(19),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text('Weekend schedule', style: _subhead),
          const SizedBox(height: 5),
          Text(
            _dirty
                ? 'Weekly draft · Friday to Sunday'
                : 'Weekly rules from Friday at 17:00',
            style: _small,
          ),
          const SizedBox(height: 5),
          for (final p in _draft!.weekendPeriods())
            Padding(
              padding: const EdgeInsets.only(top: 14),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  _symbol(p.outcome),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          p.outcome.title,
                          style: TextStyle(
                            color: p.outcome.foreground,
                            fontWeight: FontWeight.w800,
                            fontSize: 14,
                          ),
                        ),
                        const SizedBox(height: 4),
                        Text(
                          '${_weekendTime(p.start)} to ${_weekendTime(p.end)}',
                          style: const TextStyle(
                            color: _ink,
                            fontSize: 13,
                            height: 1.5,
                            fontWeight: FontWeight.w500,
                          ),
                        ),
                        if (p.message != null)
                          Padding(
                            padding: const EdgeInsets.only(top: 5),
                            child: Text(p.message!, style: _small),
                          ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
        ],
      ),
    ),
  );

  String _weekendTime(int minute) =>
      '${AdditionalDayRule.names[minute ~/ 1440]} ${minuteLabel(minute % 1440)}';
  Widget _inspector() {
    // This picker uses the submission weekday. At 21:00 the next order day begins.
    final afterCutoff = _previewMinute >= AdditionalRoutingSettings.cycleStart;
    final day = _draft!.days[(_previewDay - 1 + (afterCutoff ? 1 : 0)) % 7];
    final offset = AdditionalRoutingSettings.fromClock(_previewMinute);
    final closure = day.closureAt(offset);
    final direct = !_nonFormulary && day.directAt(offset);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Container(
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            color: _soft,
            borderRadius: BorderRadius.circular(20),
            border: Border.all(color: const Color(0xFFDCE3FF)),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                _dirty
                    ? 'Weekly draft only. Temporary closures override this result.'
                    : 'Weekly rules only. Temporary closures override this result.',
                style: const TextStyle(fontSize: 12, color: _muted),
              ),
              const SizedBox(height: 20),
              DropdownButtonFormField<int>(
                initialValue: _previewDay,
                isExpanded: true,
                decoration: _input('Submission day'),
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
                    builder: _use24Hours,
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
                label: Text('${minuteLabel(_previewMinute)} UAE'),
              ),
              const SizedBox(height: 8),
              Text(
                'Order day · ${day.name}',
                textAlign: TextAlign.center,
                style: _small,
              ),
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
                  _paused.clear();
                  _draft = _saved;
                  _error = null;
                });
          final status = Semantics(
            liveRegion: true,
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(
                  _dirty ? Icons.edit_note_rounded : Icons.check_circle_outline,
                  color: _dirty ? _accent : _green,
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
            ),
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
  backgroundColor: _accent,
  foregroundColor: Colors.white,
  disabledBackgroundColor: const Color(0xFFE2E8F0),
  disabledForegroundColor: const Color(0xFF64748B),
  padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 16),
  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
);
InputDecoration _input(String label) => InputDecoration(
  labelText: label,
  floatingLabelStyle: const TextStyle(color: _accent),
  focusedBorder: OutlineInputBorder(
    borderRadius: BorderRadius.circular(10),
    borderSide: const BorderSide(color: _accent, width: 1.5),
  ),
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

Widget _use24Hours(BuildContext context, Widget? child) => MediaQuery(
  data: MediaQuery.of(context).copyWith(alwaysUse24HourFormat: true),
  child: child!,
);

const _red = Color(0xffbd3945);
const _green = Color(0xff087969);
const _small = TextStyle(color: _muted, fontSize: 12.5, height: 1.45);
const _subhead = TextStyle(
  color: _ink,
  fontSize: 17,
  fontWeight: FontWeight.w800,
);
String _weekday(int day, {bool short = false}) {
  final name = AdditionalDayRule.names[(day - 1) % 7];
  return short ? name.substring(0, 3) : name;
}

String _spanDay(int day, {bool short = false}) =>
    '${_weekday(day - 1, short: short)} 21:00 to ${_weekday(day, short: short)} 21:00';
String _endpoint(int day, int minute, {bool short = false}) =>
    '${_weekday(day + (minute < 0 ? -1 : 0), short: short)} ${minuteLabel(minute % 1440)}';
String _shortRange(int day, AdditionalCyclePeriod p) => p.start < 0
    ? '${_endpoint(day, p.start, short: true)} – ${_endpoint(day, p.end, short: true)}'
    : '${minuteLabel(p.start)} – ${minuteLabel(p.end)}';
String _fullRange(int day, AdditionalCyclePeriod p) =>
    '${_endpoint(day, p.start)} to ${_endpoint(day, p.end)}';
String _describe(AdditionalRoutingSettings settings, AdditionalDayRule day) => [
  day.name,
  for (final p in settings.cyclePeriods(day.day))
    '${p.outcome.title} · ${_fullRange(day.day, p)}',
  if (day.hasClosures) 'Branch message: ${day.closedMessage}',
].join('\n');

ButtonStyle _outline(Color tone, {bool compact = false}) =>
    OutlinedButton.styleFrom(
      foregroundColor: tone,
      backgroundColor: Colors.white,
      padding: EdgeInsets.symmetric(
        horizontal: compact ? 8 : 16,
        vertical: compact ? 12 : 17,
      ),
      side: BorderSide(
        color: compact ? tone.withValues(alpha: .33) : const Color(0xffd4dfea),
      ),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
    );
Widget _panel({Key? key, required Widget child}) => Material(
  key: key,
  color: Colors.white,
  clipBehavior: Clip.antiAlias,
  shape: RoundedRectangleBorder(
    borderRadius: BorderRadius.circular(16),
    side: const BorderSide(color: _line),
  ),
  child: child,
);
Widget _symbol(AdditionalCycleOutcome tone) => Container(
  width: 35,
  height: 35,
  decoration: BoxDecoration(
    color: tone.background,
    borderRadius: BorderRadius.circular(11),
  ),
  child: Icon(tone.icon, size: 19, color: tone.foreground),
);
Widget _period(AdditionalCyclePeriod period, String span) => Padding(
  padding: const EdgeInsets.symmetric(vertical: 6),
  child: Wrap(
    spacing: 12,
    runSpacing: 4,
    alignment: WrapAlignment.spaceBetween,
    crossAxisAlignment: WrapCrossAlignment.center,
    children: [
      Text(
        span,
        style: const TextStyle(
          color: _ink,
          fontSize: 13,
          fontWeight: FontWeight.w600,
        ),
      ),
      _Label(
        period.outcome.icon,
        period.outcome.title,
        color: period.outcome.foreground,
      ),
    ],
  ),
);

class _Label extends StatelessWidget {
  const _Label(this.icon, this.text, {this.color = _muted});
  final IconData icon;
  final String text;
  final Color color;
  @override
  Widget build(BuildContext context) => Row(
    mainAxisSize: MainAxisSize.min,
    children: [
      Icon(icon, size: 16, color: color),
      const SizedBox(width: 6),
      Flexible(
        child: Text(
          text,
          style: TextStyle(
            color: color,
            fontWeight: FontWeight.w600,
            fontSize: 13,
          ),
        ),
      ),
    ],
  );
}

class _StopDay extends StatefulWidget {
  const _StopDay({required this.day});
  final AdditionalDayRule day;
  @override
  State<_StopDay> createState() => _StopDayState();
}

class _StopDayState extends State<_StopDay> {
  late final _message = TextEditingController(
    text: widget.day.hasClosures
        ? widget.day.closedMessage
        : 'Store Closed Today',
  );
  @override
  void dispose() {
    _message.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final day = widget.day;
    return AlertDialog(
      backgroundColor: Colors.white,
      scrollable: true,
      insetPadding: const EdgeInsets.all(15),
      constraints: const BoxConstraints(maxWidth: 490),
      title: Text(
        'Stop orders every ${day.name}?',
        style: const TextStyle(
          fontSize: 21,
          color: _ink,
          fontWeight: FontWeight.w800,
        ),
      ),
      content: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Container(
            padding: const EdgeInsets.all(15),
            decoration: BoxDecoration(
              color: const Color(0xfffff2f2),
              borderRadius: BorderRadius.circular(12),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const _Label(
                  Icons.lock_outline,
                  'Closed for 24 hours',
                  color: _red,
                ),
                const SizedBox(height: 8),
                Text(
                  _spanDay(day.day),
                  style: const TextStyle(
                    color: _ink,
                    fontSize: 15,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 14),
          const Text(
            'All branches will be unable to add or send Additional Orders during these hours. For one date only, use Temporary closures.',
            style: _small,
          ),
          const SizedBox(height: 20),
          TextField(
            key: const ValueKey('stop-message'),
            controller: _message,
            maxLength: 240,
            minLines: 2,
            maxLines: 4,
            decoration: _input('Message shown to branches'),
            onChanged: (_) => setState(() {}),
          ),
          const Text(
            'Save changes on the weekly schedule to activate this closure.',
            style: _small,
          ),
        ],
      ),
      actions: [
        TextButton(
          style: TextButton.styleFrom(foregroundColor: _ink),
          onPressed: () => Navigator.pop(context),
          child: const Text('Cancel'),
        ),
        FilledButton.icon(
          key: const ValueKey('confirm-stop'),
          style: _primaryStyle.copyWith(
            backgroundColor: WidgetStateProperty.resolveWith(
              (states) => states.contains(WidgetState.disabled) ? _line : _red,
            ),
          ),
          onPressed: _message.text.trim().isEmpty
              ? null
              : () => Navigator.pop(
                  context,
                  AdditionalDayRule(
                    day.day,
                    AdditionalRoutingMode.closed,
                    const [],
                    const [],
                    _message.text.trim(),
                  ),
                ),
          icon: const Icon(Icons.block, size: 17),
          label: const Text('Apply to schedule'),
        ),
      ],
    );
  }
}

class _EditableHours {
  _EditableHours(AdditionalTimeWindow window)
    : start = AdditionalRoutingSettings.clockLabel(window.start),
      end = AdditionalRoutingSettings.clockLabel(window.end);

  String start;
  String end;
  Key startKey = UniqueKey();
  Key endKey = UniqueKey();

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
  const _DayEditor({required this.day, required this.reopening});
  final bool reopening;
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
      final wide = box.maxWidth >= 480;
      return Wrap(
        spacing: 10,
        runSpacing: 8,
        children: [
          for (final (mode, label, icon) in [
            (
              AdditionalRoutingMode.approval,
              'Inventory approval',
              Icons.fact_check_outlined,
            ),
            (
              AdditionalRoutingMode.direct,
              'Direct to Store',
              Icons.local_shipping_outlined,
            ),
            (
              AdditionalRoutingMode.windows,
              'Set Store hours',
              Icons.schedule_rounded,
            ),
            (
              AdditionalRoutingMode.closed,
              'Stop orders for 24 hours',
              Icons.block_rounded,
            ),
          ])
            SizedBox(
              width: wide ? (box.maxWidth - 10) / 2 : box.maxWidth,
              child: Semantics(
                selected: mode == _mode,
                button: true,
                child: InkWell(
                  borderRadius: BorderRadius.circular(11),
                  key: ValueKey('mode-${mode.name}'),
                  onTap: () => _selectMode(mode),
                  child: AnimatedContainer(
                    duration: const Duration(milliseconds: 150),
                    padding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 13,
                    ),
                    decoration: BoxDecoration(
                      color: _mode == mode ? _soft : Colors.white,
                      borderRadius: BorderRadius.circular(11),
                      border: Border.all(
                        color: mode == _mode ? _accent : _line,
                      ),
                    ),
                    child: Row(
                      children: [
                        Icon(
                          icon,
                          size: 19,
                          color: mode == AdditionalRoutingMode.closed
                              ? _red
                              : mode == _mode
                              ? _accent
                              : _muted,
                        ),
                        const SizedBox(width: 9),
                        Expanded(
                          child: Text(
                            label,
                            style: TextStyle(
                              fontSize: 13,
                              color: mode == _mode ? _accent : _ink,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ),
                        if (mode == _mode)
                          const Icon(
                            Icons.check_circle_rounded,
                            color: _accent,
                            size: 17,
                          ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
        ],
      );
    },
  );

  Widget _editorHeader() => Padding(
    padding: const EdgeInsets.fromLTRB(20, 16, 12, 4),
    child: Row(
      children: [
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                '${widget.reopening ? 'Reopen' : 'Edit'} ${widget.day.name}',
                style: const TextStyle(
                  fontSize: 22,
                  fontWeight: FontWeight.w800,
                  color: _ink,
                ),
              ),
              const SizedBox(height: 4),
              Text('${_spanDay(widget.day.day)} · UAE', style: _small),
            ],
          ),
        ),
        IconButton(
          tooltip: 'Close editor',
          onPressed: () => Navigator.pop(context),
          icon: const Icon(Icons.close, color: _muted),
        ),
      ],
    ),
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
    final fieldKey = end ? period.endKey : period.startKey;
    return KeyedSubtree(
      key: fieldKey,
      child: TextFormField(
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
              : IconButton(
                  tooltip: 'Choose ${name.toLowerCase()} time',
                  icon: const Icon(Icons.schedule_outlined, size: 18),
                  onPressed: () async {
                    final initial =
                        ((offset ?? 0) + AdditionalRoutingSettings.cycleStart) %
                        1440;
                    final picked = await showTimePicker(
                      context: context,
                      builder: _use24Hours,
                      initialTime: TimeOfDay(
                        hour: initial ~/ 60,
                        minute: initial % 60,
                      ),
                    );
                    if (picked == null || !mounted) return;
                    final value = minuteLabel(picked.hour * 60 + picked.minute);
                    setState(() {
                      if (end) {
                        period.end = value;
                        period.endKey = UniqueKey();
                      } else {
                        period.start = value;
                        period.startKey = UniqueKey();
                      }
                    });
                  },
                ),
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
        final compact =
            box.maxWidth <
            410 * MediaQuery.textScalerOf(context).scale(14) / 14;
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
          _editorHeader(),
          Flexible(
            child: SingleChildScrollView(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Text(
                    'How should branches place orders?',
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
                        'Enter 24-hour times. The day below each time shows when it applies.',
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
