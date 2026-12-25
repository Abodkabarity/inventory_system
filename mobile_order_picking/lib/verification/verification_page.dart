import 'dart:async';
import 'package:flutter/material.dart';
import 'package:mobile_scanner/mobile_scanner.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../presentation/widgets/scanner_camera_error.dart';
import '../presentation/widgets/picking_snack_bar.dart';
import 'verification_controller.dart';
import 'workspace_visuals.dart';
import '../core/date_utils_uae.dart';

const verificationTeal = Color(0xff087e8b);

class VerificationPage extends StatefulWidget {
  final VerificationController controller;
  final VoidCallback onHome;
  final List<String> verifierNames;
  final Widget Function(ValueChanged<List<String>>)? cameraBuilder;
  final Widget Function(Widget)? updateCheckpoint;
  final VoidCallback? onCheckForUpdates;
  const VerificationPage({
    super.key,
    required this.controller,
    required this.onHome,
    this.verifierNames = const [],
    this.cameraBuilder,
    this.updateCheckpoint,
    this.onCheckForUpdates,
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
  String? _lastClaim;
  void _ownershipChanged() {
    if (mounted &&
        !c.hasWork &&
        identityConfirmed &&
        !isScannerEmployeeId(name.text)) {
      setState(() {
        identityConfirmed = false;
        name.clear();
      });
    }
    if (mounted &&
        ((c.fenced && !_wasFenced) ||
            (_lastClaim != null && c.claim != _lastClaim))) {
      Navigator.of(context).popUntil((route) => route.isFirst);
    }
    _wasFenced = c.fenced;
    _lastClaim = c.claim;
  }

  Future<void> _start() async {
    try {
      await c.start();
      final prefs = await SharedPreferences.getInstance();
      recentNames = prefs.getStringList(namesKey) ?? [];
      final previous = c.workspace?['verifier'] as String?;
      // Existing claims keep their exact owner/receipts, including legacy names.
      if (c.hasWork && previous != null && !isScannerEmployeeId(previous)) {
        name.text = previous;
        identityConfirmed = true;
      } else {
        name.text = previous != null && isScannerEmployeeId(previous)
            ? previous
            : recentNames.where(isScannerEmployeeId).firstOrNull ?? '';
      }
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
    } on VerificationMissingScans catch (e) {
      if (mounted) await showVerificationMissingScans(context, e);
    } on VerificationCountError catch (e) {
      if (mounted) await showVerificationCountError(context, e.message);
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
    final person = name.text;
    if (identityLocked || !isScannerEmployeeId(person)) return;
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
        throw StateError('Could not save your Employee ID. Please retry.');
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
      if (isScannerEmployeeId(value) &&
          !choices.any((p) => p.toLowerCase() == value.toLowerCase())) {
        choices.add(value);
      }
    }
    final compact =
        MediaQuery.sizeOf(context).height < 740 ||
        MediaQuery.viewInsetsOf(context).bottom > 0;
    Widget continueButton() => WorkspacePrimaryButton(
      label: 'Continue',
      icon: choosingIdentity ? Icons.hourglass_top : Icons.arrow_forward,
      onPressed: identityLocked || !isScannerEmployeeId(name.text)
          ? null
          : confirmIdentity,
    );
    final form = WorkspaceEntrance(
      child: SingleChildScrollView(
        child: Column(
          children: [
            const PharmacyBanner(height: 80),
            Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 560),
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(18, 0, 18, 28),
                  child: WorkspaceWavePanel(
                    color: const Color(0xff98d6f2),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        const Center(
                          child: WorkspaceIcon(Icons.badge_outlined, size: 78),
                        ),
                        const SizedBox(height: 24),
                        const Text(
                          'Who is scanning?',
                          style: TextStyle(
                            fontFamily: 'Roboto',
                            fontSize: 29,
                            fontWeight: FontWeight.w800,
                            color: workspaceNavy,
                            letterSpacing: -.7,
                          ),
                        ),
                        const SizedBox(height: 12),
                        Align(
                          alignment: Alignment.centerLeft,
                          child: Container(
                            width: 36,
                            height: 5,
                            decoration: BoxDecoration(
                              color: workspaceTeal,
                              borderRadius: BorderRadius.circular(4),
                            ),
                          ),
                        ),
                        const SizedBox(height: 12),
                        Text(
                          c.hasWork
                              ? 'Confirm your Employee ID to resume saved work, or enter a different ID.'
                              : 'Choose your Employee ID or enter it before viewing branches.',
                          style: const TextStyle(
                            fontFamily: 'Roboto',
                            fontSize: 16,
                            color: workspaceMuted,
                            height: 1.5,
                          ),
                        ),
                        if (choices.isNotEmpty) ...[
                          const SizedBox(height: 24),
                          const Text(
                            'Choose your Employee ID',
                            style: TextStyle(
                              fontFamily: 'Roboto',
                              color: workspaceNavy,
                              fontSize: 16,
                              fontWeight: FontWeight.w800,
                            ),
                          ),
                          const SizedBox(height: 12),
                          Wrap(
                            spacing: 10,
                            runSpacing: 10,
                            children: [
                              for (final person in choices)
                                ChoiceChip(
                                  label: Text(person),
                                  labelStyle: const TextStyle(
                                    fontFamily: 'Roboto',
                                    color: workspaceNavy,
                                    fontSize: 16,
                                    fontWeight: FontWeight.w700,
                                  ),
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 14,
                                    vertical: 12,
                                  ),
                                  selectedColor: const Color(0xffc3eaff),
                                  backgroundColor: Colors.white,
                                  checkmarkColor: const Color(0xff008dc5),
                                  side: BorderSide(
                                    color:
                                        person.toLowerCase() ==
                                            name.text.trim().toLowerCase()
                                        ? const Color(0xff8cd5f4)
                                        : const Color(0xffc4d3e0),
                                  ),
                                  shape: RoundedRectangleBorder(
                                    borderRadius: BorderRadius.circular(14),
                                  ),
                                  selected:
                                      person.toLowerCase() ==
                                      name.text.trim().toLowerCase(),
                                  onSelected: identityLocked
                                      ? null
                                      : (_) =>
                                            setState(() => name.text = person),
                                ),
                            ],
                          ),
                        ],
                        const SizedBox(height: 24),
                        TextField(
                          key: const ValueKey('scanner-employee-id'),
                          controller: name,
                          focusNode: nameFocus,
                          enabled: !identityLocked,
                          keyboardType: const TextInputType.numberWithOptions(
                            signed: false,
                            decimal: false,
                          ),
                          textInputAction: TextInputAction.done,
                          autocorrect: false,
                          enableSuggestions: false,
                          inputFormatters: const [
                            EmployeeIdInputFormatter(maxLength: 80),
                          ],
                          style: const TextStyle(
                            fontFamily: 'Roboto',
                            fontSize: 20,
                            color: workspaceNavy,
                            fontWeight: FontWeight.w600,
                          ),
                          onChanged: (_) => setState(() {}),
                          onSubmitted: (_) => confirmIdentity(),
                          decoration: InputDecoration(
                            labelText: 'Employee ID',
                            hintText: 'Employee ID',
                            floatingLabelBehavior: FloatingLabelBehavior.always,
                            filled: true,
                            fillColor: const Color(0xffeef8ff),
                            prefixIcon: const Icon(
                              Icons.person_outline,
                              color: workspaceNavy,
                              size: 26,
                            ),
                            contentPadding: const EdgeInsets.symmetric(
                              horizontal: 18,
                              vertical: 20,
                            ),
                            border: OutlineInputBorder(
                              borderRadius: BorderRadius.circular(18),
                              borderSide: const BorderSide(
                                color: Color(0xffb2dcf5),
                              ),
                            ),
                            enabledBorder: OutlineInputBorder(
                              borderRadius: BorderRadius.circular(18),
                              borderSide: const BorderSide(
                                color: Color(0xffb2dcf5),
                              ),
                            ),
                            focusedBorder: OutlineInputBorder(
                              borderRadius: BorderRadius.circular(18),
                              borderSide: const BorderSide(
                                color: workspaceTeal,
                                width: 2,
                              ),
                            ),
                          ),
                        ),
                        const SizedBox(height: 12),
                        OutlinedButton.icon(
                          onPressed: identityLocked
                              ? null
                              : () {
                                  setState(() => name.clear());
                                  nameFocus.requestFocus();
                                },
                          style: OutlinedButton.styleFrom(
                            foregroundColor: workspaceNavy,
                            backgroundColor: const Color(0xffe5f8f8),
                            minimumSize: const Size(double.infinity, 52),
                            side: const BorderSide(color: Colors.white),
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(18),
                            ),
                            textStyle: const TextStyle(
                              fontFamily: 'Roboto',
                              fontSize: 17,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                          icon: const Icon(Icons.person_add_alt_1),
                          label: const Text('New ID'),
                        ),
                        const SizedBox(height: 24),
                        if (!compact) continueButton(),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
    return Column(
      children: [
        Expanded(child: form),
        if (compact)
          SafeArea(
            top: false,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(18, 10, 18, 14),
              child: continueButton(),
            ),
          ),
      ],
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
    bool previouslyScanned = false,
  }) async {
    final token = c.claim;
    try {
      await c.requireProductUpload(p);
    } on VerificationCountError catch (e) {
      if (mounted) await showVerificationCountError(context, e.message);
      return;
    } catch (_) {
      if (mounted) {
        await showVerificationCountError(
          context,
          'Could not check this product. Please try again.',
        );
      }
      return;
    }
    if (!mounted || token != c.claim || c.fenced || c.uncertain) return;
    Future<bool> saveCount(num qty) async {
      if (token != c.claim || c.fenced) {
        throw StateError('This scan is locked. Recover synchronization.');
      }
      return c.record(
        p,
        barcode,
        qty,
        replace: replace,
        reviewShort: (review) async => mounted && token == c.claim && !c.fenced
            ? showVerificationShortCount(
                context,
                productName: p.name,
                expected: review.expected,
                total: review.total,
              )
            : false,
      );
    }

    final qty = await showDialog<num>(
      context: context,
      barrierDismissible: false,
      builder: (_) => previouslyScanned
          ? SavedVerificationCountDialog(
              productName: p.name,
              itemCode: p.code,
              previous: c.quantity(p.code),
              onSave: saveCount,
            )
          : _CountDialog(
              product: p,
              previous: c.quantity(p.code),
              replace: replace,
              onSave: saveCount,
            ),
    );
    if (qty == null || !mounted || token != c.claim || c.fenced) return;
    success('Count saved on this device.');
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
            fontFamily: 'Roboto',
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
      final duplicate = c.counts.any(
        (row) => row['item_code'] == product!.code,
      );
      if (!duplicate) success('Barcode scanned successfully.');
      await edit(
        product,
        result.barcode,
        replace: duplicate,
        previouslyScanned: duplicate,
      );
    } finally {
      if (mounted) setState(() => scanFlowOpen = false);
    }
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: c,
    builder: (context, _) {
      final w = c.workspace;
      final safeToUpdate =
          ready &&
          !c.hasWork &&
          !c.busy &&
          !c.uncertain &&
          !scanFlowOpen &&
          !choosingIdentity;
      final page = PopScope(
        canPop: false,
        onPopInvokedWithResult: (didPop, result) {
          if (!didPop && !c.busy) widget.onHome();
        },
        child: Scaffold(
          appBar: AppBar(
            title: const Text(
              'Verification Scanning',
              style: TextStyle(
                fontFamily: 'Roboto',
                color: workspaceNavy,
                fontSize: 21,
                fontWeight: FontWeight.w800,
              ),
            ),
            backgroundColor: const Color(0xfffbfdff),
            surfaceTintColor: Colors.transparent,
            centerTitle: true,
            leading: IconButton(
              tooltip: 'Work modes',
              onPressed: c.busy ? null : widget.onHome,
              icon: const Icon(Icons.arrow_back),
            ),
            actions: [
              if (safeToUpdate && widget.onCheckForUpdates != null)
                IconButton(
                  tooltip: 'Check for updates',
                  onPressed: widget.onCheckForUpdates,
                  icon: const Icon(Icons.system_update_outlined),
                ),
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
              : WorkspaceBackdrop(
                  child: identityRequired
                      ? _identityStep()
                      : w != null
                      ? _workspace()
                      : Column(
                          children: [
                            _summary(),
                            if (c.busy)
                              const LinearProgressIndicator(
                                color: verificationTeal,
                              ),
                            Expanded(child: _directory()),
                          ],
                        ),
                ),
        ),
      );
      return safeToUpdate ? widget.updateCheckpoint?.call(page) ?? page : page;
    },
  );
  Widget _summary() {
    final w = c.workspace;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 18),
      child: WorkspaceWavePanel(
        dark: true,
        padding: const EdgeInsets.all(20),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                const WorkspaceIcon(Icons.fact_check_outlined, size: 56),
                const SizedBox(width: 16),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        w == null
                            ? 'Independent product check'
                            : "${w['branch']} - ${w['category']}",
                        style: const TextStyle(
                          fontFamily: 'Roboto',
                          color: Colors.white,
                          fontSize: 21,
                          height: 1.25,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                      const SizedBox(height: 8),
                      Text(
                        w == null
                            ? 'Select a section to start scanning.'
                            : "${c.counts.length} ${c.counts.length == 1 ? 'product' : 'products'} counted - ${w['verifier']}",
                        style: const TextStyle(
                          fontFamily: 'Roboto',
                          color: Colors.white,
                          fontSize: 15,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
            const SizedBox(height: 12),
            TextButton.icon(
              onPressed: c.busy || scanFlowOpen || c.uncertain || c.fenced
                  ? null
                  : () => setState(() {
                      final previous = w?['verifier'] as String? ?? name.text;
                      name.text = isScannerEmployeeId(previous) ? previous : '';
                      identityConfirmed = false;
                    }),
              style: TextButton.styleFrom(
                foregroundColor: Colors.white,
                disabledForegroundColor: Colors.white54,
                padding: const EdgeInsets.symmetric(
                  horizontal: 4,
                  vertical: 10,
                ),
                textStyle: const TextStyle(
                  fontFamily: 'Roboto',
                  fontSize: 15,
                  fontWeight: FontWeight.w700,
                ),
              ),
              icon: const Icon(Icons.manage_accounts_outlined, size: 22),
              label: Text(
                w == null
                    ? 'Scanning as ${name.text} - Change ID'
                    : 'Change verifier',
              ),
            ),
            const SizedBox(height: 6),
            Text(
              c.connected
                  ? 'Counts save on this device. Internet is needed to finish.'
                  : 'Offline - Keep scanning. Saved counts stay on this device.',
              style: const TextStyle(
                fontFamily: 'Roboto',
                color: Colors.white,
                fontSize: 13,
                height: 1.5,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _directory() => ListView(
    padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
    children: [
      Padding(
        padding: const EdgeInsets.only(bottom: 14),
        child: Text(
          workCycleLabel(DateTime.parse(c.date)),
          style: const TextStyle(
            fontFamily: 'Roboto',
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
                style: TextStyle(
                  fontFamily: 'Roboto',
                  fontSize: 18,
                  fontWeight: FontWeight.w700,
                ),
              ),
              SizedBox(height: 8),
              Text(
                'Scanning opens after the preparer uploads the first products.',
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
                  fontFamily: 'Roboto',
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
        ? 'Waiting for preparation upload'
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
                isScannerEmployeeId(name.text)
            ? () => run(() async {
                if (!isScannerEmployeeId(name.text)) {
                  c.message = 'Enter your Employee ID first.';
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
                  fontFamily: 'Roboto',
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
                  fontFamily: 'Roboto',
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
    final counted = c.counts.reversed.toList(growable: false);
    return Column(
      children: [
        if (c.busy) const LinearProgressIndicator(color: verificationTeal),
        Expanded(
          child: CustomScrollView(
            slivers: [
              SliverToBoxAdapter(
                child: Column(
                  children: [
                    _summary(),
                    if (!c.preparationComplete && !c.uncertain && !c.fenced)
                      Padding(
                        padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
                        child: Container(
                          padding: const EdgeInsets.all(18),
                          decoration: BoxDecoration(
                            color: const Color(0xfffff5e6),
                            borderRadius: BorderRadius.circular(14),
                          ),
                          child: const Row(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Icon(
                                Icons.hourglass_top_rounded,
                                color: Color(0xffa15b00),
                                size: 21,
                              ),
                              SizedBox(width: 10),
                              Expanded(
                                child: Text(
                                  VerificationController.waitingForPreparation,
                                  style: TextStyle(
                                    fontFamily: 'Roboto',
                                    color: Color(0xff704200),
                                    fontSize: 14,
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    if (c.fenced)
                      const Padding(
                        padding: EdgeInsets.all(16),
                        child: Text(
                          'Ownership or prepared results changed. Keep these counts and contact Store.',
                          style: TextStyle(
                            fontFamily: 'Roboto',
                            color: Colors.red,
                            fontWeight: FontWeight.w700,
                          ),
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
                                        onPressed: () =>
                                            Navigator.pop(ctx, false),
                                        child: const Text('Cancel'),
                                      ),
                                      FilledButton(
                                        onPressed: () =>
                                            Navigator.pop(ctx, true),
                                        child: const Text(
                                          'Keep archive and return',
                                        ),
                                      ),
                                    ],
                                  ),
                                );
                                if (ok == true) await run(c.archiveFencedWork);
                              },
                        icon: const Icon(Icons.archive_outlined),
                        label: const Text(
                          'Keep archive and return to sections',
                        ),
                      ),
                    if (c.uncertain)
                      const Padding(
                        padding: EdgeInsets.all(12),
                        child: Text(
                          'Synchronization is pending. Retry the saved request before editing.',
                          style: TextStyle(
                            fontFamily: 'Roboto',
                            color: Colors.deepOrange,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),

                    if (c.counts.isEmpty)
                      const Padding(
                        padding: EdgeInsets.symmetric(
                          horizontal: 24,
                          vertical: 34,
                        ),
                        child: Column(
                          children: [
                            WorkspaceIcon(Icons.qr_code_scanner, size: 88),
                            SizedBox(height: 24),
                            Text(
                              'Ready for your first scan',
                              textAlign: TextAlign.center,
                              style: TextStyle(
                                fontFamily: 'Roboto',
                                color: workspaceNavy,
                                fontSize: 24,
                                fontWeight: FontWeight.w800,
                                letterSpacing: -.5,
                              ),
                            ),
                            SizedBox(height: 12),
                            Text(
                              'Scan a product, then enter the quantity you count.',
                              textAlign: TextAlign.center,
                              style: TextStyle(
                                fontFamily: 'Roboto',
                                fontSize: 16,
                                height: 1.5,
                                color: workspaceMuted,
                              ),
                            ),
                          ],
                        ),
                      )
                    else ...[
                      const Padding(
                        padding: EdgeInsets.fromLTRB(20, 18, 20, 12),
                        child: Text(
                          'Counted products',
                          style: TextStyle(
                            fontFamily: 'Roboto',
                            color: workspaceNavy,
                            fontSize: 17,
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                      ),
                    ],
                  ],
                ),
              ),
              SliverList.builder(
                itemCount: counted.length,
                itemBuilder: (context, index) =>
                    _countedProduct(counted[index]),
              ),
              const SliverToBoxAdapter(child: SizedBox(height: 16)),
            ],
          ),
        ),
        SafeArea(
          top: false,
          child: Container(
            decoration: BoxDecoration(
              color: const Color(0xfff5fbff).withValues(alpha: .98),
              border: const Border(top: BorderSide(color: Color(0xffe2eef4))),
            ),
            padding: const EdgeInsets.fromLTRB(18, 14, 18, 8),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (!c.uncertain && !c.fenced)
                  WorkspacePrimaryButton(
                    label: 'Scan product',
                    icon: Icons.qr_code_scanner,
                    onPressed: c.busy || scanFlowOpen ? null : scan,
                  ),
                const SizedBox(height: 10),
                OutlinedButton.icon(
                  key: const ValueKey('verification-finish'),
                  onPressed:
                      c.busy ||
                          (c.fenced && !c.uncertain) ||
                          (!c.canFinish && !c.uncertain)
                      ? null
                      : () => finish(),
                  style: OutlinedButton.styleFrom(
                    foregroundColor: workspaceTeal,
                    disabledForegroundColor: const Color(0xff9299a3),
                    side: BorderSide(
                      color: c.canFinish || c.uncertain
                          ? workspaceTeal
                          : const Color(0xffc8d3dc),
                    ),
                    minimumSize: const Size(double.infinity, 50),
                    padding: const EdgeInsets.symmetric(
                      horizontal: 18,
                      vertical: 12,
                    ),
                    textStyle: const TextStyle(
                      fontFamily: 'Roboto',
                      fontSize: 17,
                      fontWeight: FontWeight.w700,
                    ),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(26),
                    ),
                  ),
                  icon: Icon(c.uncertain ? Icons.sync : Icons.task_alt),
                  label: Text(
                    c.uncertain
                        ? 'Retry saved synchronization'
                        : 'Scanning is done',
                    textAlign: TextAlign.center,
                  ),
                ),
                if (!c.uncertain && !c.fenced)
                  TextButton(
                    onPressed: c.busy ? null : () => finish(leave: true),
                    style: TextButton.styleFrom(
                      foregroundColor: workspaceNavy,
                      minimumSize: const Size(double.infinity, 48),
                      textStyle: const TextStyle(
                        fontFamily: 'Roboto',
                        fontSize: 14,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    child: const Text(
                      'Save online and release section',
                      textAlign: TextAlign.center,
                    ),
                  ),
              ],
            ),
          ),
        ),
      ],
    );
  }

  Widget _countedProduct(Map<String, dynamic> row) {
    final p = c.products.firstWhere((p) => p.code == row['item_code']);
    return Container(
      margin: const EdgeInsets.fromLTRB(16, 0, 16, 10),
      decoration: _surface(),
      child: Material(
        type: MaterialType.transparency,
        child: ListTile(
          contentPadding: const EdgeInsets.symmetric(
            horizontal: 16,
            vertical: 10,
          ),
          leading: const CircleAvatar(
            backgroundColor: Color(0xffe4f5f2),
            child: Icon(Icons.check, color: verificationTeal),
          ),
          title: Text(
            p.name,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(
              fontFamily: 'Roboto',
              color: workspaceNavy,
              fontSize: 16,
              fontWeight: FontWeight.w700,
            ),
          ),
          subtitle: Padding(
            padding: const EdgeInsets.only(top: 6),
            child: Text(
              p.code,
              style: const TextStyle(
                fontFamily: 'Roboto',
                color: workspaceMuted,
              ),
            ),
          ),
          trailing: Text(
            "${row['qty']} BOX",
            style: const TextStyle(
              fontFamily: 'Roboto',
              fontSize: 23,
              fontWeight: FontWeight.w800,
              color: verificationTeal,
            ),
          ),
          onTap: c.busy || c.fenced || c.uncertain
              ? null
              : () => edit(p, row['barcode'] as String, replace: true),
        ),
      ),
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
  final Future<bool> Function(num) onSave;
  const _CountDialog({
    required this.product,
    required this.previous,
    this.replace = false,
    required this.onSave,
  });
  @override
  State<_CountDialog> createState() => _CountDialogState();
}

class _CountDialogState extends State<_CountDialog> {
  late final input = TextEditingController(
    text: widget.replace ? '${widget.previous}' : '',
  );
  String error = '';
  final inputFocus = FocusNode();
  bool saving = false;
  Future<void> save() async {
    if (saving) return;
    final qty = num.tryParse(input.text.trim());
    if (qty == null || !qty.isFinite || qty < 0 || qty > 10000000) {
      await showVerificationCountError(
        context,
        VerificationCountError.invalidQuantity,
      );
      return;
    }
    setState(() {
      saving = true;
      error = '';
    });
    var saved = false;
    try {
      saved = await widget.onSave(qty);
      if (mounted && saved) Navigator.pop(context, qty);
    } on VerificationMissingScans catch (e) {
      if (mounted) await showVerificationMissingScans(context, e);
    } on VerificationCountError catch (e) {
      if (mounted) await showVerificationCountError(context, e.message);
    } catch (_) {
      if (mounted) {
        setState(() => error = 'Could not save this count. Please retry.');
      }
    } finally {
      if (mounted && !saved) {
        setState(() => saving = false);
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) inputFocus.requestFocus();
        });
      }
    }
  }

  @override
  void dispose() {
    input.dispose();
    inputFocus.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(24)),
    title: Text(
      widget.product.name,
      style: const TextStyle(
        fontFamily: 'Roboto',
        fontSize: 20,
        fontWeight: FontWeight.w800,
      ),
    ),
    content: Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(widget.product.code),
        const SizedBox(height: 18),
        TextField(
          controller: input,
          focusNode: inputFocus,
          autofocus: true,
          enabled: !saving,
          onSubmitted: (_) => save(),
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
        onPressed: saving ? null : () => Navigator.pop(context),
        child: const Text('Cancel'),
      ),
      FilledButton(
        onPressed: saving ? null : save,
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
  bool entering = false, retrying = false, showingMismatch = false;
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
    if (entering || showingMismatch || locked) return;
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
      showingMismatch = true;
      messages.currentState?.removeCurrentSnackBar();
      try {
        await showVerificationWrongProduct(context);
      } finally {
        showingMismatch = false;
        lastAt = DateTime.now();
        if (mounted) _changed();
      }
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
                            fontFamily: 'Roboto',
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
                              fontFamily: 'Roboto',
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
