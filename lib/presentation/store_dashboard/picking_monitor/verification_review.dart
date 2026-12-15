import 'dart:convert';
import '../../../core/utils/store_branch_identity_registry.dart';
import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:uuid/uuid.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

abstract class VerificationReviewRepository {
  String get verificationAccount;
  Future<Map<String, dynamic>> verificationReview(Map<String, dynamic> payload);
}

class VerificationReviewDialog extends StatefulWidget {
  final VerificationReviewRepository repository;
  final String branch, date, category;
  final Future<void> Function(String code) onCorrect;
  const VerificationReviewDialog({
    super.key,
    required this.repository,
    required this.branch,
    required this.date,
    required this.category,
    required this.onCorrect,
  });
  @override
  State<VerificationReviewDialog> createState() =>
      _VerificationReviewDialogState();
}

class _VerificationReviewDialogState extends State<VerificationReviewDialog> {
  Map<String, dynamic>? data, pending;
  SharedPreferences? prefs;
  final note = TextEditingController();
  bool busy = false, confirmed = false, differencesOnly = true;
  bool rejected = false;
  String error = '';
  String get key =>
      'verification-review:${widget.repository.verificationAccount}:${widget.date}:${widget.branch}:${widget.category}';
  Map<String, dynamic> get scope => {
    'p_branch': widget.branch,
    'p_date': widget.date,
    'p_category': widget.category,
  };
  @override
  void initState() {
    super.initState();
    load();
  }

  @override
  void dispose() {
    note.dispose();
    super.dispose();
  }

  Future<void> load() async {
    if (busy) return;
    setState(() => busy = true);
    try {
      prefs ??= await SharedPreferences.getInstance();
      final saved = prefs!.getString(key);
      if (saved != null) {
        pending = Map<String, dynamic>.from(jsonDecode(saved) as Map);
        rejected = prefs!.getBool('$key:rejected') ?? false;
      }
      if (pending == null) {
        data = await widget.repository.verificationReview({
          ...scope,
          'p_action': 'read',
        });
        confirmed = false;
      }
      error = '';
    } catch (_) {
      error = 'Could not load verification. Retry when connected.';
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> save(String action) async {
    if (busy) return;
    setState(() => busy = true);
    try {
      if (pending == null) {
        final frozen = {
          ...scope,
          'p_action': action,
          'p_revision': data!['revision'],
          'p_hash': data!['hash'],
          'p_note': note.text.trim(),
          'p_request': const Uuid().v4(),
          'p_handoff': action == 'disconnect',
        };
        if (!await prefs!.setString(key, jsonEncode(frozen))) {
          throw StateError('Could not save recovery request.');
        }
        pending = frozen;
      }
      await widget.repository.verificationReview(pending!);
      if (!await prefs!.remove(key)) {
        throw StateError('Could not clear recovery request.');
      }
      await prefs!.remove('$key:rejected');
      pending = null;
      if (mounted) Navigator.pop(context, true);
    } on PostgrestException catch (e) {
      if (['PT409', '22023'].contains(e.code)) {
        rejected = true;
        await prefs!.setBool('$key:rejected', true);
        if (mounted) {
          setState(
            () => error =
                'This review was rejected because the results changed. Refresh before reviewing again.',
          );
        }
      } else if (mounted) {
        setState(
          () => error =
              'Save is unconfirmed. Retry the saved request with the original account.',
        );
      }
    } catch (_) {
      if (mounted) {
        setState(
          () => error =
              'Save is unconfirmed. Retry the saved request; do not repeat corrections.',
        );
      }
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  bool missing(Map<String, dynamic> item) => item['not_found'] == true;
  bool unreadable(Map<String, dynamic> item) =>
      item['barcode_unreadable'] == true;

  @override
  Widget build(BuildContext context) {
    final counts = {
      for (final x in (data?['counts'] as List? ?? []))
        x['item_code'] as String: x['qty'] as num,
    };
    final items = List<Map<String, dynamic>>.from(
      data?['items'] as List? ?? [],
    );
    final different = items
        .where((x) => (counts[x['item_code']] ?? 0) != x['qty'])
        .toList();
    final missingCount = items.where(missing).length;
    final unreadableCount = items.where(unreadable).length;
    bool needsReview(Map<String, dynamic> item) =>
        missing(item) ||
        unreadable(item) ||
        (counts[item['item_code']] ?? 0) != item['qty'];
    int priority(Map<String, dynamic> item) => missing(item)
        ? 0
        : unreadable(item)
        ? 1
        : needsReview(item)
        ? 2
        : 3;
    final preparers = items
        .map((item) => '${item['prepared_by'] ?? ''}'.trim())
        .where((name) => name.isNotEmpty)
        .toSet()
        .toList();
    final visible =
        (differencesOnly ? items.where(needsReview) : items).toList()
          ..sort((a, b) {
            final order = priority(a).compareTo(priority(b));
            return order != 0
                ? order
                : '${a['description']}'.compareTo('${b['description']}');
          });
    final completed = data?['completed_at'] != null;
    final approved =
        completed &&
        data?['source_changed'] != true &&
        ['matched', 'approved'].contains(data?['review']) &&
        (data?['review'] == 'approved' ||
            (missingCount == 0 && unreadableCount == 0)) &&
        data?['phase'] == 'completed';
    final last = DateTime.tryParse('${data?['last_seen']}');
    final lost =
        data?['phase'] == 'working' &&
        last != null &&
        DateTime.now().toUtc().difference(last) > const Duration(seconds: 120);
    return SelectionArea(
      child: Dialog(
        backgroundColor: Colors.white,
        surfaceTintColor: Colors.transparent,
        clipBehavior: Clip.antiAlias,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(25)),
        child: ConstrainedBox(
          constraints: BoxConstraints(
            maxWidth: 940,
            maxHeight: MediaQuery.sizeOf(context).height * .88,
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Container(
                padding: const EdgeInsets.fromLTRB(24, 22, 14, 22),
                decoration: const BoxDecoration(
                  gradient: LinearGradient(
                    colors: [Color(0xff087e8b), Color(0xff183952)],
                  ),
                ),
                child: Row(
                  children: [
                    const Icon(
                      Icons.fact_check_outlined,
                      color: Colors.white,
                      size: 30,
                    ),
                    const SizedBox(width: 14),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            '${widget.category} scan review',
                            style: const TextStyle(
                              color: Colors.white,
                              fontSize: 23,
                              fontWeight: FontWeight.w800,
                            ),
                          ),
                          const SizedBox(height: 6),
                          ValueListenableBuilder<Map<String, String>>(
                            valueListenable: StoreBranchIdentityRegistry.groups,
                            builder: (_, groups, _) => Text(
                              StoreBranchIdentityRegistry.displayName(
                                widget.branch,
                                groups,
                              ),
                              style: const TextStyle(
                                color: Colors.white,
                                fontSize: 15,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                    SelectionContainer.disabled(
                      child: IconButton(
                        tooltip: 'Close',
                        onPressed: () => Navigator.pop(context),
                        icon: const Icon(Icons.close, color: Colors.white),
                      ),
                    ),
                  ],
                ),
              ),
              if (busy) const LinearProgressIndicator(),
              Expanded(
                child: SingleChildScrollView(
                  padding: const EdgeInsets.all(22),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      if (error.isNotEmpty)
                        Padding(
                          padding: const EdgeInsets.only(bottom: 14),
                          child: Text(
                            error,
                            style: const TextStyle(
                              color: Colors.red,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ),
                      if (pending != null) ...[
                        const Icon(
                          Icons.sync,
                          color: Colors.deepOrange,
                          size: 42,
                        ),
                        const SizedBox(height: 12),
                        const Text(
                          'A saved review is awaiting confirmation. Recover this exact request before making changes.',
                          textAlign: TextAlign.center,
                        ),
                        const SizedBox(height: 16),
                        SelectionContainer.disabled(
                          child: FilledButton.icon(
                            onPressed: busy ? null : () => save('approve'),
                            icon: const Icon(Icons.sync),
                            label: const Text('Retry saved request'),
                          ),
                        ),
                        if (rejected)
                          SelectionContainer.disabled(
                            child: TextButton(
                              onPressed: busy
                                  ? null
                                  : () async {
                                      if (!await prefs!.remove(key)) return;
                                      await prefs!.remove('$key:rejected');
                                      pending = null;
                                      rejected = false;
                                      confirmed = false;
                                      await load();
                                    },
                              child: const Text('Refresh rejected review'),
                            ),
                          ),
                      ] else if (data != null) ...[
                        Container(
                          padding: const EdgeInsets.all(18),
                          margin: const EdgeInsets.only(bottom: 18),
                          decoration: BoxDecoration(
                            color: approved
                                ? const Color(0xffedf8f1)
                                : const Color(0xfffff1ef),
                            borderRadius: BorderRadius.circular(16),
                            border: Border.all(
                              color: approved
                                  ? const Color(0xffb9dfc8)
                                  : const Color(0xfff1b7ae),
                            ),
                          ),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Row(
                                children: [
                                  Icon(
                                    approved
                                        ? Icons.verified_outlined
                                        : Icons.lock_outline,
                                    color: approved
                                        ? const Color(0xff166534)
                                        : const Color(0xffb3261e),
                                  ),
                                  const SizedBox(width: 10),
                                  Expanded(
                                    child: Text(
                                      approved
                                          ? '${widget.category} Excel is ready'
                                          : completed
                                          ? 'Excel locked: Store review required'
                                          : 'Excel locked: scanning is not finished',
                                      style: TextStyle(
                                        fontSize: 18,
                                        fontWeight: FontWeight.w800,
                                        color: approved
                                            ? const Color(0xff166534)
                                            : const Color(0xffb3261e),
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                              const SizedBox(height: 10),
                              Text(
                                approved
                                    ? 'Close this review, then choose Excel for ${widget.category}.'
                                    : completed
                                    ? '1. Check missing products and unreadable barcodes first, then compare quantities.\n2. Check the physical products. Use Review Qty if the prepared quantity or status must change.\n3. Add a note, confirm the review and approve to unlock this section.'
                                    : 'Wait for the verifier to finish and synchronize the scan.',
                                style: const TextStyle(
                                  fontSize: 14,
                                  height: 1.6,
                                  color: Color(0xff183952),
                                ),
                              ),
                            ],
                          ),
                        ),
                        Wrap(
                          spacing: 12,
                          runSpacing: 10,
                          children: [
                            _metric(
                              'Prepared by',
                              preparers.isEmpty
                                  ? 'Not recorded'
                                  : preparers.join(', '),
                            ),
                            _metric(
                              'Scanned by',
                              '${data!['verifier'] ?? 'Not assigned'}',
                            ),
                            _metric('Differences', '${different.length}'),
                            if (missingCount > 0)
                              _metric('Not found', '$missingCount'),
                            if (unreadableCount > 0)
                              _metric('Barcode unreadable', '$unreadableCount'),
                            _metric(
                              'Review',
                              !approved && data!['review'] == 'matched'
                                  ? 'pending'
                                  : '${data!['review'] ?? 'Pending'}',
                            ),
                          ],
                        ),
                        const SizedBox(height: 16),
                        if (data!['source_changed'] == true)
                          const Padding(
                            padding: EdgeInsets.only(bottom: 14),
                            child: Text(
                              'Prepared results changed after scanning. Review current quantities and physical stock before approval.',
                              style: TextStyle(
                                color: Colors.deepOrange,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                          ),
                        if (!completed)
                          Padding(
                            padding: const EdgeInsets.symmetric(vertical: 12),
                            child: Text(
                              lost
                                  ? 'Verifier connection lost. Confirm physical handoff before releasing the section.'
                                  : 'Scanning has not been completed. Export remains locked.',
                              style: const TextStyle(
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                          ),
                        if (completed) ...[
                          if (missingCount > 0 || unreadableCount > 0)
                            Container(
                              padding: const EdgeInsets.all(16),
                              margin: const EdgeInsets.only(bottom: 12),
                              decoration: BoxDecoration(
                                color: const Color(0xfffff1ef),
                                borderRadius: BorderRadius.circular(14),
                                border: Border.all(
                                  color: const Color(0xfff1b7ae),
                                ),
                              ),
                              child: Text(
                                '${missingCount > 0 ? '$missingCount product(s) marked Not found by the preparer. Check these first. ' : ''}'
                                '${unreadableCount > 0 ? '$unreadableCount product(s) have unreadable barcodes. Review these too. ' : ''}'
                                '${approved ? 'Store review approved.' : 'Store confirmation is required even when both quantities are 0.'}',
                                style: const TextStyle(
                                  color: Color(0xffb3261e),
                                  fontSize: 15,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                            ),
                          SelectionContainer.disabled(
                            child: SwitchListTile(
                              activeThumbColor: Colors.white,
                              activeTrackColor: const Color(0xff146be0),
                              inactiveThumbColor: Colors.white,
                              inactiveTrackColor: const Color(0xffbecad8),
                              contentPadding: EdgeInsets.zero,
                              title: const Text(
                                'Show differences and issues only',
                              ),
                              value: differencesOnly,
                              onChanged: busy
                                  ? null
                                  : (v) => setState(() => differencesOnly = v),
                            ),
                          ),
                          if (visible.isEmpty)
                            const Padding(
                              padding: EdgeInsets.all(18),
                              child: Text(
                                'No differences or preparation issues.',
                                textAlign: TextAlign.center,
                              ),
                            ),
                          for (final x in visible)
                            Container(
                              margin: const EdgeInsets.only(bottom: 10),
                              padding: const EdgeInsets.all(14),
                              decoration: BoxDecoration(
                                color: missing(x)
                                    ? const Color(0xfffff1ef)
                                    : needsReview(x)
                                    ? const Color(0xfffff5e5)
                                    : const Color(0xffeff8f4),
                                borderRadius: BorderRadius.circular(16),
                                border: Border.all(
                                  color: const Color(0xffe4e7ed),
                                ),
                              ),
                              child: Wrap(
                                alignment: WrapAlignment.spaceBetween,
                                crossAxisAlignment: WrapCrossAlignment.center,
                                spacing: 20,
                                runSpacing: 10,
                                children: [
                                  ConstrainedBox(
                                    constraints: const BoxConstraints(
                                      maxWidth: 300,
                                    ),
                                    child: Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      children: [
                                        Text(
                                          x['description'] as String,
                                          style: const TextStyle(
                                            color: Colors.black,
                                            fontWeight: FontWeight.w800,
                                          ),
                                        ),
                                        Text(x['item_code'] as String),
                                        if (missing(x) || unreadable(x)) ...[
                                          const SizedBox(height: 10),
                                          Text(
                                            missing(x)
                                                ? 'Not found by preparer'
                                                : 'Barcode unreadable by preparer',
                                            style: TextStyle(
                                              color: missing(x)
                                                  ? const Color(0xffb3261e)
                                                  : const Color(0xff9a5b00),
                                              fontWeight: FontWeight.w800,
                                              fontSize: 16,
                                            ),
                                          ),
                                          const SizedBox(height: 5),
                                          Text(
                                            missing(x)
                                                ? 'Check availability. If found, use Review Qty to add it.'
                                                : 'Check the product and barcode. Use Review Qty to correct it.',
                                          ),
                                        ],
                                      ],
                                    ),
                                  ),
                                  Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      Wrap(
                                        spacing: 16,
                                        runSpacing: 12,
                                        children: [
                                          _quantity(
                                            'Order Qty',
                                            x['expected_qty'] as num?,
                                            'review-order-${x['item_code']}',
                                          ),
                                          _quantity(
                                            'Prepared Qty',
                                            x['qty'] as num?,
                                            'review-prepared-${x['item_code']}',
                                          ),
                                          _quantity(
                                            'Scanned Qty',
                                            counts[x['item_code']] ?? 0,
                                            'review-scanned-${x['item_code']}',
                                          ),
                                        ],
                                      ),
                                      const SizedBox(height: 5),
                                      Text(
                                        (missing(x) || unreadable(x)) &&
                                                (counts[x['item_code']] ?? 0) ==
                                                    x['qty']
                                            ? approved
                                                  ? 'Preparation issue reviewed by Store'
                                                  : 'Preparation issue: Store check required'
                                            : 'Difference: ${(counts[x['item_code']] ?? 0) - (x['qty'] as num)} BOX',
                                        style: TextStyle(
                                          fontWeight: FontWeight.w700,
                                          color:
                                              (counts[x['item_code']] ?? 0) !=
                                                      x['qty'] ||
                                                  (!approved &&
                                                      (missing(x) ||
                                                          unreadable(x)))
                                              ? const Color(0xffb3261e)
                                              : const Color(0xff166534),
                                        ),
                                      ),
                                    ],
                                  ),
                                  SelectionContainer.disabled(
                                    child: OutlinedButton.icon(
                                      onPressed: busy
                                          ? null
                                          : () async {
                                              await widget.onCorrect(
                                                x['item_code'] as String,
                                              );
                                              if (mounted) await load();
                                            },
                                      icon: const Icon(
                                        Icons.edit_outlined,
                                        size: 16,
                                      ),
                                      style: OutlinedButton.styleFrom(
                                        foregroundColor: const Color(
                                          0xff087e8b,
                                        ),
                                        padding: const EdgeInsets.symmetric(
                                          horizontal: 16,
                                          vertical: 16,
                                        ),
                                        textStyle: const TextStyle(
                                          fontFamily: 'Roboto',
                                          fontSize: 14,
                                          fontWeight: FontWeight.w700,
                                        ),
                                      ),
                                      label: const Text('Review Qty'),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                        ],
                        if ((completed && !approved) || lost) ...[
                          const SizedBox(height: 18),
                          SelectionContainer.disabled(
                            child: TextField(
                              controller: note,
                              maxLength: 500,
                              maxLines: 2,
                              onChanged: (_) => setState(() {}),
                              decoration: InputDecoration(
                                labelText: lost
                                    ? 'Physical handoff note'
                                    : 'Review and approval note',
                                hintText: 'Explain your review or correction',
                                helperText: 'Required: at least 5 characters.',
                                border: const OutlineInputBorder(),
                              ),
                            ),
                          ),
                          SelectionContainer.disabled(
                            child: CheckboxListTile(
                              controlAffinity: ListTileControlAffinity.leading,
                              contentPadding: EdgeInsets.zero,
                              value: confirmed,
                              onChanged: (v) =>
                                  setState(() => confirmed = v == true),
                              title: Text(
                                lost
                                    ? 'Physical handoff confirmed; this device will be disconnected.'
                                    : 'I checked missing products, unreadable barcodes and every quantity difference, and approve the current prepared quantities for export.',
                              ),
                            ),
                          ),
                          SelectionContainer.disabled(
                            child: FilledButton.icon(
                              style: FilledButton.styleFrom(
                                backgroundColor: const Color(0xff087e8b),
                                foregroundColor: Colors.white,
                                padding: const EdgeInsets.all(17),
                              ),
                              onPressed:
                                  busy ||
                                      !confirmed ||
                                      note.text.trim().length < 5
                                  ? null
                                  : () => save(lost ? 'disconnect' : 'approve'),
                              icon: Icon(
                                lost
                                    ? Icons.phonelink_erase
                                    : Icons.verified_outlined,
                              ),
                              label: Text(
                                lost
                                    ? 'Disconnect verifier device'
                                    : 'Approve & unlock ${widget.category} Excel',
                              ),
                            ),
                          ),
                        ],
                        const SizedBox(height: 12),
                        const Text(
                          'Excel uses the prepared quantities after any Store correction. Approval accepts these quantities; it does not copy scanned counts. The other section is reviewed separately.',
                          style: TextStyle(
                            color: Color(0xff667585),
                            fontSize: 12,
                          ),
                        ),
                      ] else if (!busy)
                        SelectionContainer.disabled(
                          child: TextButton(
                            onPressed: load,
                            child: const Text('Retry'),
                          ),
                        ),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _quantity(String label, num? value, String key) {
    final text = value == null
        ? 'Not available'
        : value == value.roundToDouble()
        ? value.toStringAsFixed(0)
        : value.toString();
    return SizedBox(
      key: ValueKey(key),
      width: 98,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            label,
            style: const TextStyle(
              color: Color(0xff65758b),
              fontSize: 13,
              fontWeight: FontWeight.w600,
            ),
          ),
          const SizedBox(height: 5),
          Text(
            text,
            style: TextStyle(
              color: const Color(0xff183952),
              fontSize: value == null ? 14 : 22,
              fontWeight: FontWeight.w800,
            ),
          ),
        ],
      ),
    );
  }

  Widget _metric(String title, String value) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 13),
    decoration: BoxDecoration(
      color: const Color(0xfff0f5f8),
      borderRadius: BorderRadius.circular(15),
    ),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          title,
          style: const TextStyle(color: Color(0xff65758b), fontSize: 12),
        ),
        const SizedBox(height: 5),
        Text(
          value,
          style: const TextStyle(
            color: Colors.black,
            fontWeight: FontWeight.w800,
            fontSize: 17,
          ),
        ),
      ],
    ),
  );
}
