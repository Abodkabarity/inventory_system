import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../../data/repositories/additional_date_closure_repository.dart';
import '../../../domain/entities/additional_date_closure.dart';

const _ink = Color(0xFF102344);
const _muted = Color(0xFF536781);
const _line = Color(0xFFE3EBF5);
const _closureColor = Color(0xFF922E32);
const _light = Color(0xFFF5F8FD);

String _day(DateTime date) => DateFormat('EEE, d MMM yyyy').format(date);

String _span(DateTime first, DateTime last) =>
    '${_day(first.subtract(const Duration(days: 1)))} at 21:00 '
    'to ${_day(last)} at 21:00';

ButtonStyle _primaryButton() => FilledButton.styleFrom(
  backgroundColor: const Color(0xff2468BE),
  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
  padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 15),
  foregroundColor: Colors.white,
);

String _errorMessage(Object error) {
  if (error is PostgrestException && ['PT400', 'PT409'].contains(error.code)) {
    return error.message;
  }
  return 'Could not confirm the change. Check your connection and refresh.';
}

class AdditionalDateClosuresPanel extends StatefulWidget {
  const AdditionalDateClosuresPanel({super.key, required this.repository});

  final AdditionalDateClosureRepository repository;

  @override
  State<AdditionalDateClosuresPanel> createState() =>
      _AdditionalDateClosuresPanelState();
}

class _AdditionalDateClosuresPanelState
    extends State<AdditionalDateClosuresPanel> {
  AdditionalDateClosures? _data;
  bool _busy = true;
  String? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final result = await widget.repository.load();
      if (mounted) setState(() => _data = result);
    } catch (_) {
      if (mounted) {
        setState(() => _error = 'Could not load temporary closures.');
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _create() async {
    final result = await showDialog<AdditionalDateClosures>(
      context: context,
      barrierDismissible: false,
      builder: (_) => _DateClosureDialog(
        repository: widget.repository,
        currentOrderDay: _data!.currentOrderDay,
      ),
    );
    if (!mounted || result == null) return;
    setState(() {
      _data = result;
      _error = null;
    });
  }

  Future<void> _cancel(AdditionalDateClosure closure) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Remove temporary closure?'),
        content: Text(
          '${_span(closure.firstDay, closure.lastDay)} UAE. '
          'The weekly routing rules will apply for these dates.',
        ),
        actions: [
          TextButton(
            style: TextButton.styleFrom(foregroundColor: Colors.black),
            onPressed: () => Navigator.pop(dialogContext),
            child: const Text('Keep closure'),
          ),
          FilledButton(
            style: _primaryButton(),
            onPressed: () => Navigator.pop(dialogContext, true),
            child: const Text('Remove closure'),
          ),
        ],
      ),
    );
    if (!mounted || confirmed != true) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final result = await widget.repository.cancel(closure.id);
      if (mounted) setState(() => _data = result);
    } catch (error) {
      if (mounted) setState(() => _error = _errorMessage(error));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final data = _data;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: Colors.white,
        border: Border.all(color: _line),
        borderRadius: BorderRadius.circular(15),
      ),
      child: Padding(
        padding: const EdgeInsets.all(19),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Wrap(
              spacing: 12,
              runSpacing: 8,
              alignment: WrapAlignment.spaceBetween,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                const Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Temporary closures',
                      style: TextStyle(
                        fontSize: 18,
                        color: _ink,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                    SizedBox(height: 3),
                    Text(
                      'Close one date or a range without changing the weekly schedule.',
                      style: TextStyle(
                        color: _muted,
                        fontSize: 13,
                        height: 1.45,
                      ),
                    ),
                  ],
                ),
                FilledButton.icon(
                  style: _primaryButton(),
                  onPressed: data == null || _busy ? null : _create,
                  icon: const Icon(Icons.event_busy_outlined, size: 18),
                  label: const Text('Close dates'),
                ),
              ],
            ),
            if (_busy)
              const Padding(
                padding: EdgeInsets.only(top: 10),
                child: LinearProgressIndicator(minHeight: 2),
              ),
            if (_error case final error?)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Wrap(
                  crossAxisAlignment: WrapCrossAlignment.center,
                  spacing: 8,
                  children: [
                    Text(error, style: const TextStyle(color: _closureColor)),
                    TextButton(
                      onPressed: _busy ? null : _load,
                      style: TextButton.styleFrom(
                        foregroundColor: Colors.black,
                      ),
                      child: const Text('Refresh closures'),
                    ),
                  ],
                ),
              )
            else if (data != null && data.closures.isEmpty)
              const Padding(
                padding: EdgeInsets.only(top: 10),
                child: Text(
                  'No temporary closures scheduled.',
                  style: TextStyle(color: _muted, fontSize: 12),
                ),
              ),
            if (data != null)
              for (final closure in data.closures)
                Padding(
                  padding: const EdgeInsets.only(top: 8),
                  child: _closureRow(closure, data.currentOrderDay),
                ),
          ],
        ),
      ),
    );
  }

  Widget _closureRow(AdditionalDateClosure closure, DateTime today) {
    final active = !closure.firstDay.isAfter(today);
    return DecoratedBox(
      decoration: BoxDecoration(
        color: active ? const Color(0xFFFFEFEF) : _light,
        borderRadius: BorderRadius.circular(9),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 7),
        child: Wrap(
          alignment: WrapAlignment.spaceBetween,
          spacing: 10,
          runSpacing: 3,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  active ? 'Closed now' : 'Scheduled',
                  style: TextStyle(
                    color: active ? _closureColor : _ink,
                    fontWeight: FontWeight.w800,
                    fontSize: 12,
                  ),
                ),
                const SizedBox(height: 3),
                Text(
                  '${_span(closure.firstDay, closure.lastDay)} UAE',
                  style: const TextStyle(
                    fontWeight: FontWeight.w700,
                    color: _ink,
                  ),
                ),
                const SizedBox(height: 3),
                Text(
                  closure.message,
                  style: const TextStyle(color: _muted, fontSize: 12),
                ),
              ],
            ),
            TextButton(
              onPressed: _busy ? null : () => _cancel(closure),
              style: TextButton.styleFrom(foregroundColor: Colors.black),
              child: const Text('Remove'),
            ),
          ],
        ),
      ),
    );
  }
}

class _DateClosureDialog extends StatefulWidget {
  const _DateClosureDialog({
    required this.repository,
    required this.currentOrderDay,
  });

  final AdditionalDateClosureRepository repository;
  final DateTime currentOrderDay;

  @override
  State<_DateClosureDialog> createState() => _DateClosureDialogState();
}

class _DateClosureDialogState extends State<_DateClosureDialog> {
  final _message = TextEditingController();
  DateTime? _first, _last;
  bool _multiple = false, _saving = false;
  String? _error;

  DateTime? get _lastDay => _multiple ? _last : _first;
  bool get _ready =>
      _first != null && _lastDay != null && _message.text.trim().isNotEmpty;

  @override
  void dispose() {
    _message.dispose();
    super.dispose();
  }

  Future<void> _pick({required bool last}) async {
    final firstAllowed = last ? _first! : widget.currentOrderDay;
    final selection = await showDatePicker(
      context: context,
      currentDate: widget.currentOrderDay,
      firstDate: firstAllowed,
      initialDate: (last ? _last : _first) ?? firstAllowed,
      lastDate: DateTime(firstAllowed.year + 5, 12, 31),
      helpText: last
          ? 'Choose the last order date'
          : 'Choose the first order date',
    );
    if (!mounted || selection == null) return;
    final date = orderDayDate(selection);
    setState(() {
      if (last) {
        _last = date;
      } else {
        _first = date;
        if (_last?.isBefore(date) ?? false) _last = null;
      }
      _error = null;
    });
  }

  Future<void> _save() async {
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      final result = await widget.repository.create(
        firstDay: _first!,
        lastDay: _lastDay!,
        message: _message.text.trim(),
      );
      if (mounted) Navigator.pop(context, result);
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _saving = false;
        _error = _errorMessage(error);
      });
    }
  }

  Widget _dateButton({required bool last}) {
    final date = last ? _last : _first;
    final emptyLabel = last
        ? 'Choose last order date'
        : _multiple
        ? 'Choose first order date'
        : 'Choose order date';
    return OutlinedButton.icon(
      onPressed: _saving || (last && _first == null)
          ? null
          : () => _pick(last: last),
      style: OutlinedButton.styleFrom(
        foregroundColor: _ink,
        minimumSize: const Size(0, 48),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
        side: const BorderSide(color: Color(0xffc8d7eb)),
      ),
      icon: const Icon(Icons.calendar_today_outlined, size: 17),
      label: Text(date == null ? emptyLabel : _day(date)),
    );
  }

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: !_saving,
    child: AlertDialog(
      scrollable: true,
      backgroundColor: Colors.white,
      constraints: const BoxConstraints(maxWidth: 480),
      icon: const Icon(Icons.event_busy_outlined, color: _closureColor),
      title: const Text(
        'Temporary closure',
        style: TextStyle(
          color: _ink,
          fontSize: 21,
          fontWeight: FontWeight.w800,
        ),
      ),
      content: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const Text(
            'Each date closes orders for 24 hours, from 21:00 the evening before to 21:00 on the selected date (UAE).',
          ),
          const SizedBox(height: 8),
          CheckboxListTile(
            value: _multiple,
            contentPadding: EdgeInsets.zero,
            controlAffinity: ListTileControlAffinity.leading,
            title: const Text('Close several consecutive dates'),
            onChanged: _saving
                ? null
                : (value) => setState(() => _multiple = value ?? false),
          ),
          _dateButton(last: false),
          if (_multiple) _dateButton(last: true),
          const SizedBox(height: 10),
          TextField(
            key: const ValueKey('date-closure-message'),
            controller: _message,
            enabled: !_saving,
            maxLength: 240,
            minLines: 2,
            maxLines: 3,
            onChanged: (_) => setState(() {}),
            decoration: const InputDecoration(
              labelText: 'Message shown to branches',
              hintText: 'Store Closed Today',
              border: OutlineInputBorder(),
            ),
          ),
          if (_first != null && _lastDay != null)
            Container(
              padding: const EdgeInsets.all(11),
              decoration: BoxDecoration(
                color: _light,
                borderRadius: BorderRadius.circular(8),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    '${_span(_first!, _lastDay!)} UAE',
                    style: const TextStyle(
                      color: _ink,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  if (_first == widget.currentOrderDay)
                    const Text(
                      'The current order day closes immediately on save.',
                      style: TextStyle(color: _closureColor, fontSize: 12),
                    ),
                ],
              ),
            ),
          if (_error case final error?)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Text(error, style: const TextStyle(color: _closureColor)),
            ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: _saving ? null : () => Navigator.pop(context),
          style: TextButton.styleFrom(foregroundColor: Colors.black),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: _saving || !_ready ? null : _save,
          style: _primaryButton(),
          child: Text(_saving ? 'Saving…' : 'Save temporary closure'),
        ),
      ],
    ),
  );
}
