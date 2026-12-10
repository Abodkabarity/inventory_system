import 'dart:async';
import 'package:flutter/material.dart';
import 'package:mobile_scanner/mobile_scanner.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../presentation/widgets/scanner_camera_error.dart';
import '../presentation/widgets/picking_snack_bar.dart';
import 'verification_controller.dart';
import '../core/date_utils_uae.dart';

const verificationTeal = Color(0xff087e8b);

class VerificationPage extends StatefulWidget {
  final VerificationController controller;
  final VoidCallback onHome;
  final List<String> verifierNames;
  final Widget Function(ValueChanged<List<String>>)? cameraBuilder;
  const VerificationPage({
    super.key,
    required this.controller,
    required this.onHome,
    this.verifierNames = const [],
    this.cameraBuilder,
  });
  @override
  State<VerificationPage> createState() => _VerificationPageState();
}

class _VerificationPageState extends State<VerificationPage>
    with WidgetsBindingObserver {
  final name = TextEditingController();
  final nameFocus = FocusNode();
  VerificationController get c => widget.controller;
  bool ready = false;
  bool scanFlowOpen = false;
  bool identityConfirmed = false, choosingIdentity = false;
  List<String> recentNames = [];
  String get namesKey => 'verification-names-v1:${c.gateway.account}';
  bool get identityRequired =>
      !identityConfirmed &&
      !c.fenced &&
      !c.uncertain &&
      c.workspace?['claim_pending'] != true;
  bool get identityLocked => choosingIdentity || c.busy || scanFlowOpen;
  String error = '';
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    c.addListener(_ownershipChanged);
    unawaited(_start());
  }

  bool _wasFenced = false;
  void _ownershipChanged() {
    if (c.fenced && !_wasFenced && mounted) {
      Navigator.of(context).popUntil((route) => route.isFirst);
    }
    _wasFenced = c.fenced;
  }

  Future<void> _start() async {
    try {
      await c.start();
      final prefs = await SharedPreferences.getInstance();
      recentNames = prefs.getStringList(namesKey) ?? [];
      name.text =
          c.workspace?['verifier'] as String? ?? recentNames.firstOrNull ?? '';
      if (mounted) setState(() => ready = true);
    } catch (_) {
      if (mounted) {
        setState(
          () => error =
              'Could not open saved verification. Retry without clearing app data.',
        );
      }
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      c.foreground(true);
    } else if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.hidden ||
        state == AppLifecycleState.detached) {
      c.foreground(false);
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    c.removeListener(_ownershipChanged);
    name.dispose();
    nameFocus.dispose();
    c.dispose();
    super.dispose();
  }

  Future<void> run(Future<void> Function() action) async {
    try {
      await action();
    } catch (_) {
      if (mounted) {
        showPickingSnackBar(
          ScaffoldMessenger.of(context),
          c.message.isNotEmpty
              ? c.message
              : 'Could not save this count. Please retry.',
        );
      }
    }
  }

  Future<bool> chooseCountMode() async {
    if (c.counts.isEmpty) return true;
    final claim = c.claim;
    final choice = await showDialog<String>(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => AlertDialog(
        backgroundColor: Colors.white,
        surfaceTintColor: Colors.transparent,
        title: const Text('Continue or start again?'),
        content: Text(
          '${c.counts.length} products are saved for this section. Continue those counts, or start a new count. Starting again keeps an archive of the old counts.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, 'cancel'),
            child: const Text('Cancel'),
          ),
          OutlinedButton(
            onPressed: () => Navigator.pop(ctx, 'restart'),
            child: const Text('Start again'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: verificationTeal,
              foregroundColor: Colors.white,
            ),
            onPressed: () => Navigator.pop(ctx, 'continue'),
            child: const Text('Continue saved counts'),
          ),
        ],
      ),
    );
    if (!mounted ||
        claim != c.claim ||
        c.fenced ||
        c.uncertain ||
        choice == null ||
        choice == 'cancel') {
      return false;
    }
    if (choice == 'restart') await c.restartCounts();
    return true;
  }

  Future<void> confirmIdentity() async {
    final person = name.text.trim();
    if (identityLocked || person.length < 2 || person.length > 80) return;
    setState(() => choosingIdentity = true);
    try {
      final previous = c.workspace?['verifier'] as String?;
      if (previous != null &&
          previous.trim().toLowerCase() != person.toLowerCase()) {
        if (!c.connected) {
          throw StateError(
            'Connect to the internet before changing the verifier. Your saved counts stay safe.',
          );
        }
        final ok = await showDialog<bool>(
          context: context,
          builder: (ctx) => AlertDialog(
            backgroundColor: Colors.white,
            surfaceTintColor: Colors.transparent,
            title: const Text('Change verifier?'),
            content: Text(
              'Save $previous\'s counted products online and release the section. $person can then select the branch and continue its saved counts or start again.',
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(ctx, false),
                child: const Text('Cancel'),
              ),
              FilledButton(
                style: FilledButton.styleFrom(
                  backgroundColor: verificationTeal,
                  foregroundColor: Colors.white,
                ),
                onPressed: () => Navigator.pop(ctx, true),
                child: const Text('Save and change verifier'),
              ),
            ],
          ),
        );
        if (ok != true || !mounted) return;
        await c.synchronize(leave: true);
      }
      if (!mounted) return;
      final prefs = await SharedPreferences.getInstance();
      final names = [
        person,
        ...recentNames.where((p) => p.toLowerCase() != person.toLowerCase()),
      ].take(12).toList();
      if (!await prefs.setStringList(namesKey, names)) {
        throw StateError('Could not save your name. Please retry.');
      }
      recentNames = names;
      name.text = person;
      if (c.hasWork && !await chooseCountMode()) return;
      if (mounted) setState(() => identityConfirmed = true);
    } catch (e) {
      if (mounted) {
        showPickingSnackBar(
          ScaffoldMessenger.of(context),
          e is StateError
              ? e.message.toString()
              : c.message.isNotEmpty
              ? c.message
              : 'Could not change verifier. Keep this page open and retry.',
        );
      }
    } finally {
      if (mounted) setState(() => choosingIdentity = false);
    }
  }

  Widget _identityStep() {
    final choices = <String>[];
    for (final person in [...recentNames, ...widget.verifierNames]) {
      final value = person.trim();
      if (value.length >= 2 &&
          value.length <= 80 &&
          !choices.any((p) => p.toLowerCase() == value.toLowerCase())) {
        choices.add(value);
      }
    }
    return SingleChildScrollView(
      padding: const EdgeInsets.all(20),
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 520),
          child: Container(
            padding: const EdgeInsets.all(22),
            decoration: _surface(),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                const Icon(
                  Icons.badge_outlined,
                  color: verificationTeal,
                  size: 42,
                ),
                const SizedBox(height: 16),
                const Text(
                  'Who is scanning?',
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    fontSize: 25,
                    fontWeight: FontWeight.w800,
                    color: Color(0xff102a43),
                  ),
                ),
                const SizedBox(height: 8),
                Text(
                  c.hasWork
                      ? 'Confirm your name to resume saved work, or choose a new person.'
                      : 'Choose your own name or enter a new one before viewing branches.',
                  textAlign: TextAlign.center,
                  style: const TextStyle(
                    fontSize: 14,
                    color: Color(0xff526677),
                    height: 1.5,
                  ),
                ),
                if (choices.isNotEmpty) ...[
                  const SizedBox(height: 22),
                  const Text(
                    'Choose your name',
                    style: TextStyle(fontWeight: FontWeight.w700),
                  ),
                  const SizedBox(height: 10),
                  Wrap(
                    spacing: 8,
                    runSpacing: 6,
                    children: [
                      for (final person in choices)
                        ChoiceChip(
                          label: Text(
                            person,
                            style: const TextStyle(color: Colors.black),
                          ),
                          selected:
                              person.toLowerCase() ==
                              name.text.trim().toLowerCase(),
                          onSelected: identityLocked
                              ? null
                              : (_) => setState(() => name.text = person),
                        ),
                    ],
                  ),
                ],
                const SizedBox(height: 18),
                TextField(
                  controller: name,
                  focusNode: nameFocus,
                  enabled: !identityLocked,
                  maxLength: 80,
                  textCapitalization: TextCapitalization.words,
                  onChanged: (_) => setState(() {}),
                  onSubmitted: (_) => confirmIdentity(),
                  decoration: const InputDecoration(
                    labelText: 'Verifier name',
                    hintText: 'Enter your own name',
                    prefixIcon: Icon(Icons.person_outline),
                  ),
                ),
                TextButton.icon(
                  onPressed: identityLocked
                      ? null
                      : () {
                          setState(() => name.clear());
                          nameFocus.requestFocus();
                        },
                  icon: const Icon(Icons.person_add_alt_1),
                  label: const Text('New person'),
                ),
                const SizedBox(height: 12),
                FilledButton.icon(
                  onPressed:
                      identityLocked ||
                          name.text.trim().length < 2 ||
                          name.text.trim().length > 80
                      ? null
                      : confirmIdentity,
                  style: FilledButton.styleFrom(
                    backgroundColor: verificationTeal,
                    foregroundColor: Colors.white,
                    padding: const EdgeInsets.all(17),
                  ),
                  icon: choosingIdentity
                      ? const Icon(Icons.hourglass_top)
                      : const Icon(Icons.arrow_forward),
                  label: const Text('Continue'),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Future<void> finish({bool leave = false}) async {
    final confirmed =
        c.uncertain ||
        c.workspace?['claim_pending'] == true ||
        await showDialog<bool>(
              context: context,
              builder: (ctx) => AlertDialog(
                title: Text(
                  leave ? 'Save and release section?' : 'Scanning is done?',
                ),
                content: Text(
                  leave
                      ? 'Save counted items online and allow another verifier to continue.'
                      : 'Confirm you have scanned all physically prepared products. This closes scanning for this section.',
                ),
                actions: [
                  TextButton(
                    onPressed: () => Navigator.pop(ctx, false),
                    child: const Text('Cancel'),
                  ),
                  FilledButton(
                    onPressed: () => Navigator.pop(ctx, true),
                    child: Text(
                      leave ? 'Save and release' : 'Scanning is done',
                    ),
                  ),
                ],
              ),
            ) ==
            true;
    if (confirmed) await run(() => c.synchronize(leave: leave));
  }

  Future<void> edit(
    BlindProduct p,
    String barcode, {
    bool replace = false,
  }) async {
    final token = c.claim;
    final qty = await showDialog<num>(
      context: context,
      barrierDismissible: false,
      builder: (_) => _CountDialog(
        product: p,
        previous: c.quantity(p.code),
        replace: replace,
      ),
    );
    if (qty == null || !mounted || token != c.claim || c.fenced) return;
    await run(() async {
      await c.record(p, barcode, qty, replace: replace);
      if (mounted) success('Count saved on this device.');
    });
  }

  void success(String message) {
    final messenger = ScaffoldMessenger.of(context);
    messenger.clearSnackBars();
    messenger.removeCurrentSnackBar();
    messenger.showSnackBar(
      SnackBar(
        duration: pickingMessageDuration,
        backgroundColor: verificationTeal,
        content: Text(
          message,
          style: const TextStyle(
            color: Colors.white,
            fontWeight: FontWeight.w700,
          ),
        ),
      ),
    );
  }

  Future<void> scan() async {
    if (scanFlowOpen || c.busy || c.fenced || c.uncertain) return;
    final token = c.claim;
    bool current() => mounted && c.claim == token && !c.fenced && !c.uncertain;
    setState(() => scanFlowOpen = true);
    try {
      final result = await Navigator.push<BlindScanResult>(
        context,
        MaterialPageRoute(
          builder: (_) => BlindScannerPage(
            controller: c,
            cameraBuilder: widget.cameraBuilder,
          ),
        ),
      );
      if (result == null || !mounted || !current()) return;
      BlindProduct? product = result.products.first;
      if (result.products.length > 1) {
        product = await showDialog<BlindProduct>(
          context: context,
          builder: (ctx) => SimpleDialog(
            title: const Text('Choose the scanned product'),
            children: [
              for (final p in result.products)
                SimpleDialogOption(
                  onPressed: () => Navigator.pop(ctx, p),
                  child: Text('${p.name}\n${p.code}'),
                ),
            ],
          ),
        );
      }
      if (product == null || !current()) return;
      success('Barcode scanned successfully.');
      await edit(product, result.barcode);
    } finally {
      if (mounted) setState(() => scanFlowOpen = false);
    }
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: c,
    builder: (context, _) {
      final w = c.workspace;
      return PopScope(
        canPop: false,
        onPopInvokedWithResult: (didPop, result) {
          if (!didPop && !c.busy) widget.onHome();
        },
        child: Scaffold(
          appBar: AppBar(
            title: const Text('Verification Scanning'),
            leading: IconButton(
              tooltip: 'Work modes',
              onPressed: c.busy ? null : widget.onHome,
              icon: const Icon(Icons.arrow_back),
            ),
            actions: [
              IconButton(
                tooltip: 'Refresh',
                onPressed: c.busy ? null : () => run(c.refresh),
                icon: const Icon(Icons.refresh),
              ),
            ],
          ),
          body: !ready
              ? Center(
                  child: error.isEmpty
                      ? const CircularProgressIndicator()
                      : Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(error),
                            TextButton(
                              onPressed: _start,
                              child: const Text('Retry'),
                            ),
                          ],
                        ),
                )
              : identityRequired
              ? _identityStep()
              : Column(
                  children: [
                    Container(
                      width: double.infinity,
                      margin: const EdgeInsets.fromLTRB(16, 8, 16, 14),
                      padding: const EdgeInsets.all(20),
                      decoration: BoxDecoration(
                        gradient: const LinearGradient(
                          colors: [verificationTeal, Color(0xff145a72)],
                        ),
                        borderRadius: BorderRadius.circular(24),
                        boxShadow: [
                          BoxShadow(
                            color: verificationTeal.withValues(alpha: .22),
                            offset: const Offset(0, 7),
                            blurRadius: 14,
                          ),
                        ],
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              const Icon(
                                Icons.fact_check_outlined,
                                color: Colors.white,
                                size: 28,
                              ),
                              const SizedBox(width: 12),
                              Expanded(
                                child: Text(
                                  w == null
                                      ? 'Independent product check'
                                      : '${w['branch']} - ${w['category']}',
                                  style: const TextStyle(
                                    color: Colors.white,
                                    fontSize: 20,
                                    fontWeight: FontWeight.w800,
                                  ),
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 10),
                          Text(
                            w == null
                                ? 'Select a prepared section. Scan and enter what you count.'
                                : '${c.counts.length} ${c.counts.length == 1 ? 'product' : 'products'} counted - ${w['verifier']}',
                            style: const TextStyle(
                              color: Colors.white,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                          TextButton.icon(
                            onPressed:
                                c.busy ||
                                    scanFlowOpen ||
                                    c.uncertain ||
                                    c.fenced
                                ? null
                                : () => setState(() {
                                    name.text =
                                        w?['verifier'] as String? ?? name.text;
                                    identityConfirmed = false;
                                  }),
                            style: TextButton.styleFrom(
                              foregroundColor: Colors.white,
                            ),
                            icon: const Icon(
                              Icons.manage_accounts_outlined,
                              size: 18,
                            ),
                            label: Text(
                              w == null
                                  ? 'Scanning as ${name.text} - Change name'
                                  : 'Change verifier',
                            ),
                          ),
                          const SizedBox(height: 6),
                          Text(
                            c.connected
                                ? 'Counts save on this device. Internet is needed to finish.'
                                : 'Offline - Keep scanning. Saved counts stay on this device.',
                            style: const TextStyle(
                              color: Colors.white,
                              fontSize: 12,
                            ),
                          ),
                        ],
                      ),
                    ),
                    if (c.busy)
                      const LinearProgressIndicator(color: verificationTeal),
                    Expanded(child: w == null ? _directory() : _workspace()),
                  ],
                ),
        ),
      );
    },
  );
  Widget _directory() => ListView(
    padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
    children: [
      Padding(
        padding: const EdgeInsets.only(bottom: 14),
        child: Text(
          workCycleLabel(DateTime.parse(c.date)),
          style: const TextStyle(
            color: Color(0xff526677),
            fontWeight: FontWeight.w600,
          ),
        ),
      ),
      if (c.branches.isEmpty)
        const Padding(
          padding: EdgeInsets.all(28),
          child: Column(
            children: [
              Icon(
                Icons.inventory_2_outlined,
                size: 48,
                color: verificationTeal,
              ),
              SizedBox(height: 12),
              Text(
                'No sections ready for verification',
                style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700),
              ),
              SizedBox(height: 8),
              Text(
                'Completed uploads appear here automatically.',
                textAlign: TextAlign.center,
              ),
            ],
          ),
        ),
      for (final b in c.branches)
        Container(
          margin: const EdgeInsets.only(bottom: 14),
          padding: const EdgeInsets.all(17),
          decoration: _surface(),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                b['branch'] as String,
                style: const TextStyle(
                  fontSize: 18,
                  fontWeight: FontWeight.w800,
                  color: Colors.black,
                ),
              ),
              const SizedBox(height: 12),
              for (final s in List<Map<String, dynamic>>.from(
                b['sections'] as List,
              ))
                _section(b['branch'] as String, s),
            ],
          ),
        ),
    ],
  );
  Widget _section(String branch, Map<String, dynamic> s) {
    final phase = s['phase'];
    final enabled =
        s['ready'] == true && (phase == 'available' || phase == 'stale');
    final label = s['ready'] != true
        ? 'Preparation pending'
        : phase == 'completed'
        ? 'Scanning completed'
        : phase == 'working'
        ? 'Reserved - ${s['verifier']}'
        : 'Ready to scan';
    final color = s['ready'] != true
        ? const Color(0xffb3261e)
        : phase == 'completed'
        ? const Color(0xff166534)
        : phase == 'working'
        ? const Color(0xffb45309)
        : verificationTeal;
    return Padding(
      padding: const EdgeInsets.only(top: 7),
      child: OutlinedButton(
        onPressed:
            enabled &&
                !identityLocked &&
                identityConfirmed &&
                name.text.trim().length >= 2
            ? () => run(() async {
                if (name.text.trim().length < 2) {
                  c.message = 'Enter your verifier name first.';
                  throw StateError(c.message);
                }
                await c.acquire(
                  branch,
                  s['category'] as String,
                  name.text.trim(),
                );
                if (mounted &&
                    c.hasWork &&
                    !await chooseCountMode() &&
                    mounted) {
                  setState(() => identityConfirmed = false);
                }
              })
            : null,
        style: OutlinedButton.styleFrom(
          foregroundColor: color,
          disabledForegroundColor: color,
          backgroundColor: color.withValues(alpha: .08),
          disabledBackgroundColor: color.withValues(alpha: .08),
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
          side: BorderSide(color: color.withValues(alpha: .3)),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(15),
          ),
        ),
        child: Row(
          children: [
            Icon(
              phase == 'completed'
                  ? Icons.check_circle_outline
                  : Icons.qr_code_scanner,
              color: color,
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Text(
                s['category'] as String,
                style: const TextStyle(
                  color: Colors.black,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
            Flexible(
              child: Text(
                label,
                textAlign: TextAlign.right,
                style: TextStyle(
                  color: color,
                  fontSize: 12,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _workspace() {
    final w = c.workspace!;
    if (w['claim_pending'] == true) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Text(
                'Recover the section connection before scanning.',
                textAlign: TextAlign.center,
              ),
              FilledButton(
                onPressed: c.busy ? null : () => finish(),
                child: const Text('Recover section'),
              ),
              if (w['claim_rejected'] == true)
                TextButton(
                  onPressed: () => run(c.abandonUnclaimed),
                  child: const Text('Return to sections'),
                ),
            ],
          ),
        ),
      );
    }
    return Column(
      children: [
        if (c.fenced)
          const Padding(
            padding: EdgeInsets.all(16),
            child: Text(
              'Ownership or prepared results changed. Keep these counts and contact Store.',
              style: TextStyle(color: Colors.red, fontWeight: FontWeight.w700),
            ),
          ),
        if (c.fenced)
          TextButton.icon(
            onPressed: c.busy
                ? null
                : () async {
                    final ok = await showDialog<bool>(
                      context: context,
                      builder: (ctx) => AlertDialog(
                        title: const Text(
                          'Archive this device’s saved counts?',
                        ),
                        content: const Text(
                          'Keep a local archive for Store review and return to available sections. Archived counts will not be uploaded automatically.',
                        ),
                        actions: [
                          TextButton(
                            onPressed: () => Navigator.pop(ctx, false),
                            child: const Text('Cancel'),
                          ),
                          FilledButton(
                            onPressed: () => Navigator.pop(ctx, true),
                            child: const Text('Keep archive and return'),
                          ),
                        ],
                      ),
                    );
                    if (ok == true) await run(c.archiveFencedWork);
                  },
            icon: const Icon(Icons.archive_outlined),
            label: const Text('Keep archive and return to sections'),
          ),
        if (c.uncertain)
          const Padding(
            padding: EdgeInsets.all(12),
            child: Text(
              'Synchronization is pending. Retry the saved request before editing.',
              style: TextStyle(
                color: Colors.deepOrange,
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
        Expanded(
          child: c.counts.isEmpty
              ? const Center(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(
                        Icons.qr_code_scanner,
                        size: 64,
                        color: verificationTeal,
                      ),
                      SizedBox(height: 16),
                      Text(
                        'Ready for your first scan',
                        style: TextStyle(
                          fontSize: 20,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      SizedBox(height: 8),
                      Text(
                        'Scan a product, then enter the quantity you count.',
                      ),
                    ],
                  ),
                )
              : ListView.builder(
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  itemCount: c.counts.length,
                  itemBuilder: (context, i) {
                    final row = c.counts.reversed.toList()[i];
                    final p = c.products.firstWhere(
                      (p) => p.code == row['item_code'],
                    );
                    return Container(
                      margin: const EdgeInsets.only(bottom: 10),
                      decoration: _surface(),
                      child: Material(
                        type: MaterialType.transparency,
                        child: ListTile(
                          contentPadding: const EdgeInsets.symmetric(
                            horizontal: 16,
                            vertical: 6,
                          ),
                          leading: const CircleAvatar(
                            backgroundColor: Color(0xffe4f5f2),
                            child: Icon(Icons.check, color: verificationTeal),
                          ),
                          title: Text(
                            p.name,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(fontWeight: FontWeight.w700),
                          ),
                          subtitle: Text(p.code),
                          trailing: Text(
                            "${row['qty']} BOX",
                            style: const TextStyle(
                              fontSize: 24,
                              fontWeight: FontWeight.w800,
                              color: verificationTeal,
                            ),
                          ),
                          onTap: c.busy || c.fenced || c.uncertain
                              ? null
                              : () => edit(
                                  p,
                                  row['barcode'] as String,
                                  replace: true,
                                ),
                        ),
                      ),
                    );
                  },
                ),
        ),
        SafeArea(
          top: false,
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (!c.uncertain && !c.fenced)
                  FilledButton.icon(
                    onPressed: c.busy || scanFlowOpen ? null : scan,
                    style: FilledButton.styleFrom(
                      backgroundColor: verificationTeal,
                      padding: const EdgeInsets.all(17),
                    ),
                    icon: const Icon(Icons.qr_code_scanner),
                    label: const Text('Scan product'),
                  ),
                const SizedBox(height: 8),
                OutlinedButton.icon(
                  onPressed: c.busy || (c.fenced && !c.uncertain)
                      ? null
                      : () => finish(),
                  icon: Icon(c.uncertain ? Icons.sync : Icons.task_alt),
                  label: Text(
                    c.uncertain
                        ? 'Retry saved synchronization'
                        : 'Scanning is done',
                  ),
                ),
                if (!c.uncertain && !c.fenced)
                  TextButton(
                    onPressed: c.busy ? null : () => finish(leave: true),
                    child: const Text('Save online and release section'),
                  ),
              ],
            ),
          ),
        ),
      ],
    );
  }
}

BoxDecoration _surface() => BoxDecoration(
  color: Colors.white,
  borderRadius: BorderRadius.circular(20),
  border: Border.all(color: const Color(0xffdce8eb)),
  boxShadow: const [
    BoxShadow(color: Color(0x160a5361), offset: Offset(0, 5), blurRadius: 12),
  ],
);

class _CountDialog extends StatefulWidget {
  final BlindProduct product;
  final num previous;
  final bool replace;
  const _CountDialog({
    required this.product,
    required this.previous,
    this.replace = false,
  });
  @override
  State<_CountDialog> createState() => _CountDialogState();
}

class _CountDialogState extends State<_CountDialog> {
  late final input = TextEditingController(
    text: widget.replace ? '${widget.previous}' : '',
  );
  String error = '';
  @override
  void dispose() {
    input.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(24)),
    title: Text(
      widget.product.name,
      style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w800),
    ),
    content: Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(widget.product.code),
        const SizedBox(height: 18),
        TextField(
          controller: input,
          autofocus: true,
          keyboardType: const TextInputType.numberWithOptions(decimal: true),
          decoration: InputDecoration(
            suffixText: 'BOX',
            labelText: widget.replace
                ? 'Your total counted Qty'
                : 'Counted Qty to add',
            errorText: error.isEmpty ? null : error,
            border: const OutlineInputBorder(),
          ),
        ),
        if (widget.previous > 0 && !widget.replace)
          Padding(
            padding: const EdgeInsets.only(top: 12),
            child: Text('Your previous count: ${widget.previous} BOX'),
          ),
      ],
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Cancel'),
      ),
      FilledButton(
        onPressed: () {
          final qty = num.tryParse(input.text.trim());
          if (qty == null || !qty.isFinite || qty < 0 || qty > 10000000) {
            setState(() => error = 'Enter a valid quantity');
            return;
          }
          Navigator.pop(context, qty);
        },
        child: Text(widget.replace ? 'Update count' : 'Save count'),
      ),
    ],
  );
}

class BlindScanResult {
  final String barcode;
  final List<BlindProduct> products;
  const BlindScanResult(this.barcode, this.products);
}

class BlindScannerPage extends StatefulWidget {
  final VerificationController controller;
  final Widget Function(ValueChanged<List<String>>)? cameraBuilder;
  const BlindScannerPage({
    super.key,
    required this.controller,
    this.cameraBuilder,
  });
  @override
  State<BlindScannerPage> createState() => _BlindScannerPageState();
}

class _BlindScannerPageState extends State<BlindScannerPage> {
  final camera = MobileScannerController(
    detectionSpeed: DetectionSpeed.noDuplicates,
  );
  final messages = GlobalKey<ScaffoldMessengerState>();
  bool entering = false, retrying = false;
  String last = '';
  DateTime lastAt = DateTime(2000);
  late final token = widget.controller.claim;
  bool get locked =>
      widget.controller.fenced ||
      widget.controller.uncertain ||
      widget.controller.claim != token;
  @override
  void initState() {
    super.initState();
    widget.controller.addListener(_changed);
  }

  void _changed() {
    if (mounted &&
        locked &&
        !entering &&
        ModalRoute.of(context)?.isCurrent == true) {
      Navigator.pop(context);
    }
  }

  @override
  void dispose() {
    widget.controller.removeListener(_changed);
    unawaited(camera.dispose());
    super.dispose();
  }

  void warn(String text) => showPickingSnackBar(messages.currentState!, text);
  Future<void> detect(List<String> values) async {
    if (entering || locked) return;
    final codes = values.where((v) => v.trim().isNotEmpty).toList();
    if (codes.isEmpty) return;
    final code = codes.first;
    if (code == last &&
        DateTime.now().difference(lastAt) < const Duration(seconds: 5)) {
      return;
    }
    last = code;
    lastAt = DateTime.now();
    final found = widget.controller.lookup(code);
    if (found.isEmpty) {
      warn('This barcode does not belong to this section.');
      return;
    }
    setState(() => entering = true);
    // Remove the preview before returning the match to the quantity screen.
    if (widget.cameraBuilder == null) {
      try {
        await camera.stop();
      } catch (_) {
        // Route disposal also releases the native camera.
      }
    }
    if (mounted && !locked) {
      Navigator.pop(context, BlindScanResult(code, found));
    } else if (mounted && ModalRoute.of(context)?.isCurrent == true) {
      Navigator.pop(context);
    }
  }

  Future<void> retry() async {
    if (retrying) return;
    setState(() => retrying = true);
    try {
      await camera.stop();
      await camera.start();
    } catch (_) {
      if (mounted) {
        warn('Camera could not start. Close and reopen the scanner.');
      }
    } finally {
      if (mounted) setState(() => retrying = false);
    }
  }

  @override
  Widget build(BuildContext context) => ScaffoldMessenger(
    key: messages,
    child: Scaffold(
      backgroundColor: Colors.black,
      appBar: AppBar(
        backgroundColor: Colors.black,
        foregroundColor: Colors.white,
        title: const Text('Scan prepared products'),
        actions: [
          IconButton(
            tooltip: 'Flashlight',
            onPressed: () async {
              try {
                await camera.toggleTorch();
              } catch (_) {
                if (mounted) warn('Flashlight is unavailable.');
              }
            },
            icon: const Icon(Icons.flashlight_on),
          ),
        ],
      ),
      body: entering
          ? const Center(child: CircularProgressIndicator(color: Colors.white))
          : Column(
              children: [
                Expanded(
                  child:
                      widget.cameraBuilder?.call((v) => unawaited(detect(v))) ??
                      MobileScanner(
                        controller: camera,
                        onDetect: (capture) => unawaited(
                          detect(
                            capture.barcodes
                                .map((b) => b.rawValue ?? '')
                                .toList(),
                          ),
                        ),
                        errorBuilder: (context, e) => ScannerCameraError(
                          code: e.errorCode,
                          onRetry: retry,
                          retrying: retrying,
                        ),
                      ),
                ),
                SafeArea(
                  top: false,
                  child: Container(
                    width: double.infinity,
                    padding: const EdgeInsets.all(23),
                    decoration: const BoxDecoration(
                      color: Colors.white,
                      borderRadius: BorderRadius.vertical(
                        top: Radius.circular(26),
                      ),
                    ),
                    child: Column(
                      children: [
                        const Icon(
                          Icons.fact_check_outlined,
                          color: verificationTeal,
                        ),
                        const SizedBox(height: 8),
                        const Text(
                          'Scan, count, continue',
                          style: TextStyle(
                            fontSize: 21,
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                        const SizedBox(height: 8),
                        const Text(
                          'Enter only the quantity you physically count.',
                          textAlign: TextAlign.center,
                        ),
                        const SizedBox(height: 12),
                        ListenableBuilder(
                          listenable: widget.controller,
                          builder: (_, _) => Text(
                            '${widget.controller.counts.length} products counted',
                            style: const TextStyle(
                              color: verificationTeal,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
    ),
  );
}
