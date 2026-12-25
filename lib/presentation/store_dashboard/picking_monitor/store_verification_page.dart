import 'dart:async';
import 'package:flutter/foundation.dart';
import 'package:intl/intl.dart';
import 'package:flutter/material.dart';
import 'package:picking_verification/picking_verification.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../../branch_near_expiry/branch_expiry_camera_stub.dart'
    if (dart.library.html) '../../branch_near_expiry/branch_expiry_camera_web.dart';
import '../../branch_near_expiry/branch_expiry_count_ui.dart';
import 'picking_work_cycle.dart';
import 'package:picking_verification/workspace_visuals.dart';
import '../../../core/utils/store_branch_identity_registry.dart';

class StoreVerificationPage extends StatefulWidget {
  final VerificationController? controller;
  final Future<String?> Function(BuildContext)? camera;
  const StoreVerificationPage({super.key, this.controller, this.camera});
  @override
  State<StoreVerificationPage> createState() => _StoreVerificationPageState();
}

class _StoreVerificationPageState extends State<StoreVerificationPage>
    with WidgetsBindingObserver {
  late final c =
      widget.controller ??
      VerificationController(
        SupabaseVerificationGateway(Supabase.instance.client),
        PickingWorkCycle.at(DateTime.now()).orderDate,
      );
  final name = TextEditingController();
  final barcode = TextEditingController();
  final quantity = TextEditingController();
  final branchSearch = TextEditingController();
  final scanFocus = FocusNode();
  final qtyFocus = FocusNode();
  final notices = GlobalKey<ScaffoldMessengerState>();
  BlindProduct? selected;
  String selectedBarcode = '', error = '';
  bool ready = false, entering = false, saving = false, replacing = false;
  String? selectedClaim;
  Timer? barcodeDebounce;
  bool nameConfirmed = false, confirmingName = false;
  String confirmedName = '';
  List<String> savedNames = [];
  String get namesKey => 'verification-names-v1:${c.gateway.account}';
  bool get locked => c.busy || c.fenced || c.uncertain || entering || saving;
  bool get validQuantity {
    final value = num.tryParse(quantity.text.trim());
    return value != null && value.isFinite && value >= 0 && value <= 10000000;
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    c.addListener(changed);
    StoreBranchIdentityRegistry.groups.addListener(changed);
    unawaited(start());
  }

  Future<void> start() async {
    try {
      await c.start();
      final prefs = await SharedPreferences.getInstance();
      savedNames = prefs.getStringList(namesKey) ?? [];
      if (c.hasWork) {
        confirmedName = c.workspace!['verifier'] as String;
        name.text = confirmedName;
        nameConfirmed = true;
      }
      if (mounted) setState(() => ready = true);
    } catch (_) {
      if (mounted) {
        setState(
          () => error =
              'Could not open saved verification. Retry without clearing browser data.',
        );
      }
    }
  }

  void changed() {
    if (mounted) {
      setState(() {
        if (!c.hasWork &&
            nameConfirmed &&
            !isScannerEmployeeId(confirmedName)) {
          nameConfirmed = false;
          name.clear();
        }
      });
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    c.foreground(state == AppLifecycleState.resumed);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    c.removeListener(changed);
    StoreBranchIdentityRegistry.groups.removeListener(changed);
    c.dispose();
    barcodeDebounce?.cancel();
    name.dispose();
    barcode.dispose();
    quantity.dispose();
    branchSearch.dispose();
    scanFocus.dispose();
    qtyFocus.dispose();
    super.dispose();
  }

  void notice(String text, {bool failed = false}) {
    final messenger = notices.currentState;
    if (messenger == null) return;
    messenger.clearSnackBars();
    messenger.removeCurrentSnackBar();
    messenger.showSnackBar(
      SnackBar(
        duration: const Duration(seconds: 5),
        behavior: SnackBarBehavior.floating,
        elevation: 0,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
        margin: const EdgeInsets.all(18),
        padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 18),
        backgroundColor: failed
            ? const Color(0xffb3261e)
            : const Color(0xff15803d),
        content: Row(
          children: [
            Icon(
              failed ? Icons.error_outline : Icons.check_circle,
              color: Colors.white,
              size: 28,
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Text(
                text,
                style: const TextStyle(
                  fontFamily: 'Roboto',
                  color: Colors.white,
                  fontSize: 16,
                  fontWeight: FontWeight.w800,
                ),
              ),
            ),
          ],
        ),
      ),
    );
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
        notice(
          c.message.isEmpty
              ? 'Could not save. Keep this page open and retry.'
              : c.message,
          failed: true,
        );
      }
    }
  }

  void clear() {
    barcodeDebounce?.cancel();
    setState(() {
      selected = null;
      selectedBarcode = '';
      selectedClaim = null;
      replacing = false;
      barcode.clear();
      quantity.clear();
    });
    focusAfterBuild(scanFocus);
  }

  void focusAfterBuild(FocusNode node) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted ||
          locked ||
          !c.hasWork ||
          c.workspace?['claim_pending'] == true) {
        return;
      }
      if (node == scanFocus && selected != null) return;
      if (node == qtyFocus && selected == null) return;
      node.requestFocus();
    });
  }

  Future<void> match(String value) async {
    if (locked || selected != null) return;
    barcodeDebounce?.cancel();
    final found = c.lookup(value);
    if (found.isEmpty) {
      setState(() => entering = true);
      notices.currentState?.removeCurrentSnackBar();
      try {
        await showVerificationWrongProduct(context);
      } finally {
        if (mounted) {
          setState(() => entering = false);
          focusAfterBuild(scanFocus);
        }
      }
      return;
    }
    final claim = c.claim;
    setState(() => entering = true);
    try {
      BlindProduct? product = found.first;
      if (found.length > 1) {
        product = await showDialog<BlindProduct>(
          context: context,
          builder: (ctx) => SimpleDialog(
            backgroundColor: Colors.white,
            surfaceTintColor: Colors.transparent,
            title: const Text('Choose the scanned product'),
            children: [
              for (final p in found)
                SimpleDialogOption(
                  onPressed: () => Navigator.pop(ctx, p),
                  child: Text('${p.name}\n${p.code}'),
                ),
            ],
          ),
        );
      }
      if (!mounted ||
          product == null ||
          c.fenced ||
          c.uncertain ||
          claim != c.claim) {
        return;
      }
      await c.requireProductUpload(product);
      if (!mounted || claim != c.claim || c.fenced || c.uncertain) return;
      if (c.counts.any((row) => row['item_code'] == product!.code)) {
        final duplicate = product;
        notices.currentState?.removeCurrentSnackBar();
        final saved = await showDialog<num>(
          context: context,
          barrierDismissible: false,
          builder: (_) => SavedVerificationCountDialog(
            productName: duplicate.name,
            itemCode: duplicate.code,
            previous: c.quantity(duplicate.code),
            onSave: (qty) async {
              if (!mounted || c.fenced || c.uncertain || claim != c.claim) {
                throw StateError(
                  'This scan is locked. Recover synchronization.',
                );
              }
              return c.record(
                duplicate,
                value,
                qty,
                replace: true,
                reviewShort: (review) async =>
                    mounted && claim == c.claim && !c.fenced
                    ? showVerificationShortCount(
                        context,
                        productName: duplicate.name,
                        expected: review.expected,
                        total: review.total,
                      )
                    : false,
              );
            },
          ),
        );
        if (!mounted || c.fenced || c.uncertain || claim != c.claim) return;
        barcode.clear();
        if (saved != null) notice('Count updated on this device.');
        focusAfterBuild(scanFocus);
        return;
      }
      setState(() {
        selected = product;
        selectedBarcode = value;
        selectedClaim = claim;
        quantity.clear();
        replacing = false;
      });
      focusAfterBuild(qtyFocus);
      notice('Barcode scanned successfully.');
    } on VerificationCountError catch (e) {
      if (mounted) await showVerificationCountError(context, e.message);
    } catch (_) {
      if (mounted) {
        notice('Could not check this product. Please try again.', failed: true);
      }
    } finally {
      if (mounted) setState(() => entering = false);
    }
  }

  void barcodeChanged(String value) {
    barcodeDebounce?.cancel();
    if (selected != null) {
      setState(() {
        selected = null;
        selectedBarcode = '';
        selectedClaim = null;
        replacing = false;
        quantity.clear();
      });
      notices.currentState?.clearSnackBars();
      notices.currentState?.removeCurrentSnackBar();
      focusAfterBuild(scanFocus);
    }
    barcodeDebounce = Timer(const Duration(milliseconds: 180), () {
      if (mounted &&
          !locked &&
          selected == null &&
          c.lookup(value).isNotEmpty) {
        unawaited(match(value));
      }
    });
  }

  Future<void> camera() async {
    if (locked || selected != null) return;
    final claim = c.claim;
    setState(() => entering = true);
    try {
      final result = await (widget.camera ?? showBranchExpiryCamera)(context);
      if (!mounted || c.claim != claim || c.fenced || c.uncertain) return;
      setState(() => entering = false);
      if (result != null) await match(result);
    } finally {
      if (mounted) setState(() => entering = false);
    }
  }

  Future<void> save() async {
    final p = selected;
    if (locked || p == null || selectedClaim != c.claim) return;
    final qty = num.tryParse(quantity.text.trim());
    if (qty == null || !qty.isFinite || qty < 0 || qty > 10000000) {
      await showVerificationCountError(
        context,
        VerificationCountError.invalidQuantity,
      );
      return;
    }
    setState(() => saving = true);
    var saved = false;
    try {
      final token = c.claim;
      saved = await c.record(
        p,
        selectedBarcode,
        qty,
        replace: replacing,
        reviewShort: (review) async => mounted && token == c.claim && !c.fenced
            ? showVerificationShortCount(
                context,
                productName: p.name,
                expected: review.expected,
                total: review.total,
              )
            : false,
      );
      if (mounted && saved) {
        clear();
        notice('Count saved on this device.');
      }
    } on VerificationMissingScans catch (e) {
      if (mounted) await showVerificationMissingScans(context, e);
    } on VerificationCountError catch (e) {
      if (mounted) {
        await showVerificationCountError(context, e.message);
        if (mounted) qtyFocus.requestFocus();
      }
    } catch (_) {
      if (mounted) {
        notice(
          'Could not save this count. Your entry is still here.',
          failed: true,
        );
      }
    } finally {
      if (mounted) {
        setState(() => saving = false);
        if (!saved && selectedClaim == c.claim && !c.fenced) {
          focusAfterBuild(qtyFocus);
        }
      }
    }
  }

  void editCount(BlindProduct product, Map<String, dynamic> row) {
    if (locked) return;
    barcodeDebounce?.cancel();
    setState(() {
      selected = product;
      selectedBarcode = row['barcode'] as String;
      selectedClaim = c.claim;
      barcode.text = selectedBarcode;
      quantity.text = '${row['qty']}';
      replacing = true;
    });
    focusAfterBuild(qtyFocus);
  }

  Future<void> finish({bool leave = false}) async {
    if (c.busy || c.fenced || entering || saving) return;
    if (!c.uncertain && c.workspace?['claim_pending'] != true) {
      final ok = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          backgroundColor: Colors.white,
          surfaceTintColor: Colors.transparent,
          title: Text(leave ? 'Return to branches?' : 'Scanning is done?'),
          content: Text(
            leave
                ? 'Save your counted products online and return to the branch list?'
                : 'Confirm all physically prepared products have been scanned. This closes the section.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Cancel'),
            ),
            FilledButton(
              style: FilledButton.styleFrom(
                backgroundColor: accent,
                foregroundColor: Colors.white,
              ),
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('Confirm'),
            ),
          ],
        ),
      );
      if (ok != true || !mounted) return;
    }
    await run(() async {
      await c.synchronize(leave: leave);
      if (mounted && !c.hasWork) {
        clear();
        notice('Scanning saved successfully.');
      }
    });
  }

  static const ink = Color(0xff071d3b);
  static const muted = Color(0xff53677e);
  static const accent = Color(0xff0878ed);
  static const line = Color(0xffe0e8ee);

  Duration get transition => MediaQuery.disableAnimationsOf(context)
      ? Duration.zero
      : const Duration(milliseconds: 160);

  @override
  Widget build(BuildContext context) => Theme(
    data: Theme.of(context).copyWith(
      colorScheme: Theme.of(context).colorScheme.copyWith(primary: accent),
      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(
          backgroundColor: accent,
          foregroundColor: Colors.white,
          side: BorderSide.none,
          padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 18),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(12),
          ),
          textStyle: const TextStyle(
            fontFamily: 'Roboto',
            fontSize: 14,
            fontWeight: FontWeight.w700,
          ),
        ),
      ),
    ),
    child: ScaffoldMessenger(
      key: notices,
      child: Scaffold(
        backgroundColor: const Color(0xfff3faff),
        body: WorkspaceBackdrop(
          child: Column(
            children: [
              header(),
              if (c.busy)
                const LinearProgressIndicator(minHeight: 2, color: accent),
              Expanded(
                child: !ready
                    ? loading()
                    : LayoutBuilder(
                        builder: (context, size) {
                          final active =
                              c.hasWork &&
                              c.workspace?['claim_pending'] != true;
                          if (active && size.maxWidth >= 940) {
                            return Padding(
                              padding: const EdgeInsets.all(24),
                              child: Row(
                                crossAxisAlignment: CrossAxisAlignment.stretch,
                                children: [
                                  SizedBox(
                                    width: (size.maxWidth * .33).clamp(
                                      300,
                                      430,
                                    ),
                                    child: countedProducts(),
                                  ),
                                  const SizedBox(width: 24),
                                  Expanded(
                                    child: SingleChildScrollView(
                                      child: workspace(),
                                    ),
                                  ),
                                ],
                              ),
                            );
                          }
                          return SingleChildScrollView(
                            padding: EdgeInsets.all(
                              size.maxWidth < 600 ? 16 : 24,
                            ),
                            child: Center(
                              child: ConstrainedBox(
                                constraints: BoxConstraints.tightFor(
                                  width:
                                      size.maxWidth -
                                      (size.maxWidth < 600 ? 32 : 48),
                                ),
                                child: !c.hasWork
                                    ? directory()
                                    : c.workspace?['claim_pending'] == true
                                    ? recovery()
                                    : Column(
                                        children: [
                                          workspace(),
                                          const SizedBox(height: 20),
                                          SizedBox(
                                            height: 440,
                                            child: countedProducts(),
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
          ),
        ),
      ),
    ),
  );

  Future<void> backToBranches() async {
    if (selected != null) {
      notice(
        'Save the current quantity or press Cancel before returning to branches.',
        failed: true,
      );
      return;
    }
    if (c.fenced || c.uncertain) {
      notice(
        'Recover the saved work before returning to branches.',
        failed: true,
      );
      return;
    }
    await finish(leave: true);
  }

  Widget header() => LayoutBuilder(
    builder: (context, size) {
      if (ready && nameConfirmed && !c.hasWork && size.maxWidth >= 1150) {
        return compactHeader();
      }
      return headerTitle();
    },
  );

  Widget compactHeader() {
    final sections = c.branches
        .expand(
          (branch) =>
              List<Map<String, dynamic>>.from(branch['sections'] as List),
        )
        .toList();
    final completed = sections
        .where(
          (section) =>
              section['ready'] == true && section['phase'] == 'completed',
        )
        .length;
    final pending = sections
        .where((section) => section['ready'] != true)
        .length;
    final cycle = PickingWorkCycle.forOrderDate(c.date);
    final day = DateFormat('dd MMM');
    return Container(
      key: const ValueKey('verification-compact-header'),
      padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 12),
      decoration: const BoxDecoration(
        gradient: LinearGradient(colors: [Colors.white, Color(0xfff4f8ff)]),
        border: Border(bottom: BorderSide(color: line)),
      ),
      child: Row(
        children: [
          SizedBox(
            width: 270,
            child: Row(
              children: [
                Container(
                  width: 44,
                  height: 44,
                  decoration: BoxDecoration(
                    gradient: const LinearGradient(
                      colors: [Color(0xff2586ff), Color(0xff0f60d6)],
                    ),
                    borderRadius: BorderRadius.circular(13),
                  ),
                  child: const Icon(
                    Icons.qr_code_scanner_rounded,
                    color: Colors.white,
                    size: 27,
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Text(
                        'Verification Scanning',
                        style: TextStyle(
                          fontFamily: 'Roboto',
                          color: ink,
                          fontSize: 21,
                          fontWeight: FontWeight.w700,
                          letterSpacing: -.5,
                        ),
                      ),
                      const SizedBox(height: 7),
                      Row(
                        children: [
                          Icon(
                            Icons.circle,
                            size: 7,
                            color: c.connected
                                ? const Color(0xff18a55e)
                                : Colors.deepOrange,
                          ),
                          const SizedBox(width: 6),
                          Text(
                            c.connected ? 'Connected' : 'Offline',
                            style: const TextStyle(
                              fontFamily: 'Roboto',
                              color: muted,
                              fontSize: 13,
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
          headerDivider(),
          Expanded(
            flex: 2,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                const Text(
                  'Verifier name',
                  style: TextStyle(
                    fontFamily: 'Roboto',
                    color: muted,
                    fontSize: 13,
                  ),
                ),
                const SizedBox(height: 5),
                Tooltip(
                  message: confirmedName,
                  child: Text(
                    confirmedName,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontFamily: 'Roboto',
                      color: Colors.black,
                      fontSize: 18,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
                TextButton(
                  onPressed: c.busy
                      ? null
                      : () => setState(() {
                          if (!isScannerEmployeeId(name.text)) name.clear();
                          nameConfirmed = false;
                        }),
                  style: TextButton.styleFrom(
                    foregroundColor: accent,
                    padding: EdgeInsets.zero,
                    minimumSize: const Size(0, 32),
                  ),
                  child: const Text(
                    'Change ID',
                    style: TextStyle(fontFamily: 'Roboto', fontSize: 13),
                  ),
                ),
              ],
            ),
          ),
          headerDivider(),
          Expanded(
            flex: 3,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                const Text(
                  'Current work cycle',
                  style: TextStyle(
                    fontFamily: 'Roboto',
                    color: muted,
                    fontSize: 13,
                  ),
                ),
                const SizedBox(height: 7),
                Text(
                  '${day.format(cycle.startUtc.add(const Duration(hours: 4)))} - ${day.format(cycle.endUtc.add(const Duration(hours: 4)))} ${cycle.endUtc.add(const Duration(hours: 4)).year}',
                  style: const TextStyle(
                    fontFamily: 'Roboto',
                    color: ink,
                    fontSize: 15,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const SizedBox(height: 5),
                const Text(
                  '9:00 PM - 9:00 PM UAE',
                  style: TextStyle(
                    fontFamily: 'Roboto',
                    color: muted,
                    fontSize: 12,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: 18),
          SizedBox(
            width: 300,
            child: Row(
              children: [
                Expanded(
                  child: headerMetric('Branches', c.branches.length, accent),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: headerMetric(
                    'Completed',
                    completed,
                    const Color(0xff166534),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: headerMetric(
                    'Pending',
                    pending,
                    const Color(0xffb45309),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: 16),
          IconButton.outlined(
            tooltip: 'Refresh',
            onPressed: locked ? null : () => run(c.refresh),
            icon: const Icon(Icons.refresh_rounded, color: ink, size: 22),
          ),
        ],
      ),
    );
  }

  Widget headerDivider() => Container(
    width: 1,
    height: 54,
    color: line,
    margin: const EdgeInsets.symmetric(horizontal: 18),
  );
  Widget headerMetric(String title, int count, Color color) => Container(
    constraints: const BoxConstraints(minHeight: 80),
    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 8),
    decoration: BoxDecoration(
      gradient: LinearGradient(
        begin: Alignment.topLeft,
        end: Alignment.bottomRight,
        colors: [Colors.white, Color.lerp(Colors.white, color, .09)!],
      ),
      border: Border.all(color: color.withValues(alpha: .16)),
      borderRadius: BorderRadius.circular(13),
    ),
    child: Column(
      mainAxisSize: MainAxisSize.min,
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        Text(
          '$count',
          style: TextStyle(
            fontFamily: 'Roboto',
            color: color,
            fontSize: 25,
            fontWeight: FontWeight.w700,
          ),
        ),
        const SizedBox(height: 5),
        Text(
          title,
          style: const TextStyle(
            fontFamily: 'Roboto',
            color: muted,
            fontSize: 12,
          ),
          maxLines: 1,
        ),
      ],
    ),
  );

  Widget finishButton() => SizedBox(
    height: 52,
    child: FilledButton.icon(
      key: const ValueKey('verification-finish'),
      onPressed: locked || selected != null || (!c.canFinish && !c.uncertain)
          ? null
          : () => finish(),
      style: FilledButton.styleFrom(
        backgroundColor: const Color(0xff15803d),
        foregroundColor: Colors.white,
        disabledBackgroundColor: const Color(0xffe0eee5),
        disabledForegroundColor: const Color(0xff748b7c),
        elevation: 0,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
        textStyle: const TextStyle(
          fontFamily: 'Roboto',
          fontSize: 16,
          fontWeight: FontWeight.w800,
        ),
      ),
      icon: const Icon(Icons.task_alt_rounded, size: 24),
      label: const Text('Scanning is done'),
    ),
  );

  Widget headerTitle() => Container(
    key: const ValueKey('verification-work-header'),
    padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 18),
    decoration: const BoxDecoration(
      gradient: LinearGradient(colors: [Colors.white, Color(0xfff4f8ff)]),
      border: Border(bottom: BorderSide(color: line)),
    ),
    child: LayoutBuilder(
      builder: (context, size) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Container(
                width: size.maxWidth < 500 ? 44 : 60,
                height: size.maxWidth < 500 ? 44 : 60,
                decoration: BoxDecoration(
                  gradient: const LinearGradient(
                    colors: [Color(0xff2586ff), Color(0xff0f60d6)],
                  ),
                  borderRadius: BorderRadius.circular(18),
                  boxShadow: const [
                    BoxShadow(
                      color: Color(0x25146be0),
                      blurRadius: 12,
                      offset: Offset(0, 5),
                    ),
                  ],
                ),
                child: const Icon(
                  Icons.qr_code_scanner_rounded,
                  color: Colors.white,
                  size: 30,
                ),
              ),
              const SizedBox(width: 18),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Verification Scanning',
                      style: TextStyle(
                        fontFamily: 'Roboto',
                        color: ink,
                        fontSize: size.maxWidth < 500 ? 22 : 28,
                        fontWeight: FontWeight.w700,
                        letterSpacing: -.6,
                      ),
                    ),
                    const SizedBox(height: 6),
                    Text(
                      c.hasWork
                          ? '${StoreBranchIdentityRegistry.displayName(c.workspace!['branch'] as String)} / ${c.workspace!['category']}'
                          : 'Inventory / Store Operations',
                      style: TextStyle(
                        fontFamily: 'Roboto',
                        color: c.hasWork ? Colors.black : muted,
                        fontSize: 13,
                      ),
                    ),
                  ],
                ),
              ),
              if (c.hasWork) ...[
                if (size.maxWidth > 700)
                  OutlinedButton.icon(
                    onPressed: c.busy ? null : backToBranches,
                    icon: const Icon(Icons.arrow_back_rounded, size: 18),
                    label: const Text('Back to branches'),
                  )
                else
                  IconButton(
                    tooltip: 'Back to branches',
                    onPressed: c.busy ? null : backToBranches,
                    icon: const Icon(Icons.arrow_back_rounded),
                  ),
                const SizedBox(width: 12),
              ],
              if (size.maxWidth > 700) ...[
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 14,
                    vertical: 10,
                  ),
                  decoration: BoxDecoration(
                    color: c.connected
                        ? const Color(0xffe8f8ef)
                        : const Color(0xfffff1e6),
                    borderRadius: BorderRadius.circular(18),
                  ),
                  child: Row(
                    children: [
                      Icon(
                        Icons.circle,
                        size: 8,
                        color: c.connected
                            ? const Color(0xff18a55e)
                            : Colors.deepOrange,
                      ),
                      const SizedBox(width: 8),
                      Text(
                        c.connected ? 'Connected' : 'Offline',
                        style: TextStyle(
                          fontFamily: 'Roboto',
                          color: c.connected
                              ? const Color(0xff166534)
                              : Colors.deepOrange,
                          fontSize: 12,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 16),
              ],
              IconButton.outlined(
                tooltip: 'Refresh',
                onPressed: locked ? null : () => run(c.refresh),
                style: IconButton.styleFrom(
                  side: const BorderSide(color: Color(0xffccdaf0)),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(13),
                  ),
                  padding: const EdgeInsets.all(13),
                ),
                icon: const Icon(Icons.refresh_rounded, color: ink, size: 23),
              ),
              if (c.hasWork &&
                  c.workspace?['claim_pending'] != true &&
                  size.maxWidth >= 1050) ...[
                const SizedBox(width: 14),
                SizedBox(width: 230, child: finishButton()),
              ],
            ],
          ),
          if (c.hasWork &&
              c.workspace?['claim_pending'] != true &&
              size.maxWidth < 1050) ...[
            const SizedBox(height: 16),
            finishButton(),
          ],
          if (c.hasWork &&
              c.workspace?['claim_pending'] != true &&
              !c.preparationComplete &&
              !c.uncertain) ...[
            const SizedBox(height: 12),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
              decoration: BoxDecoration(
                color: const Color(0xfffff5e6),
                borderRadius: BorderRadius.circular(12),
              ),
              child: const Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Icon(
                    Icons.hourglass_top_rounded,
                    color: Color(0xffa15b00),
                    size: 20,
                  ),
                  SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      VerificationController.waitingForPreparation,
                      style: TextStyle(
                        fontFamily: 'Roboto',
                        color: Color(0xff704200),
                        fontSize: 13,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ],
      ),
    ),
  );

  Widget loading() => Center(
    child: error.isEmpty
        ? const CircularProgressIndicator()
        : Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(error),
              TextButton(onPressed: start, child: const Text('Retry')),
            ],
          ),
  );

  Widget surface(
    Widget child, {
    EdgeInsets padding = const EdgeInsets.all(24),
  }) => Container(
    padding: padding,
    decoration: BoxDecoration(
      color: Colors.white,
      borderRadius: BorderRadius.circular(22),
      border: Border.all(color: line),
      boxShadow: const [
        BoxShadow(
          color: Color(0x141068ab),
          offset: Offset(0, 9),
          blurRadius: 24,
        ),
      ],
    ),
    child: Material(type: MaterialType.transparency, child: child),
  );

  Future<void> confirmName() async {
    final value = name.text;
    if (!isScannerEmployeeId(value) || confirmingName) return;
    setState(() => confirmingName = true);
    try {
      final names = [
        value,
        ...savedNames.where((n) => n.toLowerCase() != value.toLowerCase()),
      ].take(12).toList();
      final prefs = await SharedPreferences.getInstance();
      if (!await prefs.setStringList(namesKey, names)) {
        throw StateError('Could not save Employee ID.');
      }
      if (mounted) {
        setState(() {
          confirmedName = value;
          savedNames = names;
          nameConfirmed = true;
        });
      }
    } catch (_) {
      if (mounted) {
        notice('Could not save your Employee ID. Please retry.', failed: true);
      }
    } finally {
      if (mounted) setState(() => confirmingName = false);
    }
  }

  Widget directorySummary() {
    final sections = c.branches
        .expand(
          (branch) =>
              List<Map<String, dynamic>>.from(branch['sections'] as List),
        )
        .toList();
    final completed = sections
        .where(
          (section) =>
              section['ready'] == true && section['phase'] == 'completed',
        )
        .length;
    final pending = sections
        .where((section) => section['ready'] != true)
        .length;
    final cycle = PickingWorkCycle.forOrderDate(c.date);
    final dateFormat = DateFormat('dd MMM yyyy');
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Container(
          padding: const EdgeInsets.all(24),
          decoration: BoxDecoration(
            gradient: const LinearGradient(
              colors: [Colors.white, Color(0xffedf5ff)],
            ),
            borderRadius: BorderRadius.circular(20),
            border: Border.all(color: const Color(0xffbfd7f8)),
            boxShadow: const [
              BoxShadow(
                color: Color(0x091659aa),
                blurRadius: 22,
                offset: Offset(0, 7),
              ),
            ],
          ),
          child: LayoutBuilder(
            builder: (context, size) {
              final identity = Row(
                children: [
                  dashboardIcon(Icons.person_outline_rounded, accent),
                  const SizedBox(width: 16),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Text(
                          'Verifier name',
                          style: TextStyle(
                            fontFamily: 'Roboto',
                            color: muted,
                            fontSize: 13,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        const SizedBox(height: 6),
                        Text(
                          confirmedName,
                          style: const TextStyle(
                            fontFamily: 'Roboto',
                            color: Colors.black,
                            fontSize: 20,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ],
                    ),
                  ),
                  OutlinedButton.icon(
                    onPressed: c.busy
                        ? null
                        : () => setState(() {
                            if (!isScannerEmployeeId(name.text)) name.clear();
                            nameConfirmed = false;
                          }),
                    icon: const Icon(
                      Icons.edit_outlined,
                      color: accent,
                      size: 20,
                    ),
                    label: const Text('Change ID'),
                  ),
                ],
              );
              final period = Row(
                children: [
                  dashboardIcon(Icons.calendar_month_outlined, accent),
                  const SizedBox(width: 16),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Text(
                          'Current work cycle',
                          style: TextStyle(
                            fontFamily: 'Roboto',
                            color: muted,
                            fontSize: 13,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        const SizedBox(height: 6),
                        Text(
                          '${dateFormat.format(cycle.startUtc.add(const Duration(hours: 4)))} - ${dateFormat.format(cycle.endUtc.add(const Duration(hours: 4)))}',
                          style: const TextStyle(
                            fontFamily: 'Roboto',
                            color: ink,
                            fontSize: 17,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        const SizedBox(height: 5),
                        const Text(
                          '9:00 PM - 9:00 PM UAE',
                          style: TextStyle(
                            fontFamily: 'Roboto',
                            color: muted,
                            fontSize: 12,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              );
              if (size.maxWidth < 650) {
                return Column(
                  children: [
                    identity,
                    const Padding(
                      padding: EdgeInsets.symmetric(vertical: 20),
                      child: Divider(height: 1, color: line),
                    ),
                    period,
                  ],
                );
              }
              return Row(
                children: [
                  Expanded(child: identity),
                  Container(
                    width: 1,
                    height: 70,
                    color: line,
                    margin: const EdgeInsets.symmetric(horizontal: 28),
                  ),
                  Expanded(child: period),
                ],
              );
            },
          ),
        ),
        const SizedBox(height: 24),
        LayoutBuilder(
          builder: (context, size) {
            final width = size.maxWidth < 600
                ? size.maxWidth
                : (size.maxWidth - 36) / 3;
            return Wrap(
              spacing: 18,
              runSpacing: 14,
              children: [
                SizedBox(
                  width: width,
                  child: metric(
                    'Branches',
                    c.branches.length,
                    Icons.storefront_outlined,
                    accent,
                  ),
                ),
                SizedBox(
                  width: width,
                  child: metric(
                    'Completed sections',
                    completed,
                    Icons.check_circle_outline_rounded,
                    const Color(0xff166534),
                  ),
                ),
                SizedBox(
                  width: width,
                  child: metric(
                    'Pending',
                    pending,
                    Icons.schedule_rounded,
                    const Color(0xffb45309),
                  ),
                ),
              ],
            );
          },
        ),
      ],
    );
  }

  List<Map<String, dynamic>> orderedBranches() {
    bool completed(Map<String, dynamic> branch) {
      final sections = List<Map<String, dynamic>>.from(
        branch['sections'] as List,
      );
      return sections.isNotEmpty &&
          sections.every(
            (section) =>
                section['ready'] == true && section['phase'] == 'completed',
          );
    }

    final query = branchSearch.text.trim().toLowerCase().replaceAll(
      RegExp(r'\s+'),
      ' ',
    );
    return [
      ...c.branches.where((branch) => !completed(branch)),
      ...c.branches.where(completed),
    ].where((branch) {
      if (query.isEmpty) return true;
      final raw = branch['branch'] as String;
      return [raw, StoreBranchIdentityRegistry.displayName(raw)].any(
        (label) =>
            label.toLowerCase().replaceAll(RegExp(r'\s+'), ' ').contains(query),
      );
    }).toList();
  }

  Widget directory() {
    if (!nameConfirmed) return identityStep();
    final branches = orderedBranches();
    return LayoutBuilder(
      builder: (context, size) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (size.maxWidth < 1102) ...[
            directorySummary(),
            const SizedBox(height: 24),
          ],

          Row(
            children: [
              dashboardIcon(Icons.storefront_outlined, accent),
              const SizedBox(width: 12),
              const Expanded(
                child: Text(
                  'Choose your branch',
                  style: TextStyle(
                    fontFamily: 'Roboto',
                    color: ink,
                    fontSize: 29,
                    fontWeight: FontWeight.w700,
                    letterSpacing: -.6,
                  ),
                ),
              ),
              Text(
                branchSearch.text.trim().isEmpty
                    ? '${c.branches.length} ${c.branches.length == 1 ? 'branch' : 'branches'}'
                    : '${branches.length} of ${c.branches.length} branches',
                style: const TextStyle(
                  fontFamily: 'Roboto',
                  color: muted,
                  fontSize: 13,
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          const Text(
            'Press Start scanning on the section you want to check.',
            style: TextStyle(fontFamily: 'Roboto', color: muted, fontSize: 14),
          ),
          const SizedBox(height: 22),
          Align(
            alignment: Alignment.centerLeft,
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 540),
              child: TextField(
                key: const ValueKey('verification-branch-search'),
                controller: branchSearch,
                onChanged: (_) => setState(() {}),
                style: const TextStyle(
                  fontFamily: 'Roboto',
                  color: ink,
                  fontSize: 16,
                ),
                decoration: field(
                  'Search by branch name or 71',
                  label: 'Search branches',
                  prefix: const Icon(Icons.search_rounded, color: accent),
                  suffix: branchSearch.text.isEmpty
                      ? null
                      : IconButton(
                          tooltip: 'Clear branch search',
                          onPressed: () => setState(branchSearch.clear),
                          icon: const Icon(Icons.close_rounded, color: muted),
                        ),
                ).copyWith(filled: true, fillColor: Colors.white),
              ),
            ),
          ),
          const SizedBox(height: 22),
          if (c.branches.isNotEmpty && branches.isEmpty)
            surface(
              Column(
                children: [
                  const Icon(Icons.search_off_rounded, color: muted, size: 34),
                  const SizedBox(height: 12),
                  const Text(
                    'No branches match your search.',
                    style: TextStyle(
                      fontFamily: 'Roboto',
                      color: ink,
                      fontSize: 17,
                    ),
                  ),
                  const SizedBox(height: 8),
                  TextButton(
                    onPressed: () => setState(branchSearch.clear),
                    child: const Text('Clear search'),
                  ),
                ],
              ),
            ),
          if (c.branches.isEmpty)
            surface(
              const Padding(
                padding: EdgeInsets.all(36),
                child: Text(
                  'Scanning opens after the preparer uploads the first products.',
                  textAlign: TextAlign.center,
                  style: TextStyle(fontFamily: 'Roboto', color: muted),
                ),
              ),
            ),
          LayoutBuilder(
            builder: (context, constraints) {
              final width = constraints.maxWidth >= 1050
                  ? (constraints.maxWidth - 22) / 2
                  : constraints.maxWidth;
              return Wrap(
                spacing: 22,
                runSpacing: 22,
                children: [
                  for (final branch in branches)
                    SizedBox(width: width, child: branchCard(branch)),
                ],
              );
            },
          ),
        ],
      ),
    );
  }

  Widget dashboardIcon(IconData icon, Color color) => Container(
    width: 56,
    height: 56,
    decoration: BoxDecoration(
      gradient: LinearGradient(
        colors: [color.withValues(alpha: .08), color.withValues(alpha: .17)],
      ),
      borderRadius: BorderRadius.circular(16),
    ),
    child: Icon(icon, color: color, size: 29),
  );

  Widget metric(String label, int count, IconData icon, Color color) =>
      Container(
        padding: const EdgeInsets.symmetric(horizontal: 22, vertical: 22),
        decoration: BoxDecoration(
          gradient: LinearGradient(
            colors: [Colors.white, Color.lerp(color, Colors.white, .94)!],
          ),
          borderRadius: BorderRadius.circular(19),
          border: Border.all(color: color.withValues(alpha: .2)),
          boxShadow: [
            BoxShadow(
              color: color.withValues(alpha: .04),
              blurRadius: 18,
              offset: const Offset(0, 6),
            ),
          ],
        ),
        child: Row(
          children: [
            dashboardIcon(icon, color),
            const SizedBox(width: 18),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    '$count',
                    style: const TextStyle(
                      fontFamily: 'Roboto',
                      color: ink,
                      fontSize: 31,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    label,
                    style: const TextStyle(
                      fontFamily: 'Roboto',
                      color: muted,
                      fontSize: 13,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      );

  Widget identityStep() => Center(
    child: ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 920),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 24),
        child: Container(
          clipBehavior: Clip.antiAlias,
          decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.circular(24),
            border: Border.all(color: line),
            boxShadow: const [
              BoxShadow(
                color: Color(0x14193248),
                blurRadius: 36,
                offset: Offset(0, 12),
              ),
            ],
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              LayoutBuilder(
                builder: (context, size) => Container(
                  decoration: const BoxDecoration(
                    gradient: LinearGradient(
                      colors: [
                        Color(0xff1063a6),
                        Color(0xff0b9fae),
                        Color(0xffb3eeee),
                      ],
                    ),
                  ),
                  child: Stack(
                    children: [
                      if (size.maxWidth >= 650)
                        Positioned(
                          right: 0,
                          top: 0,
                          bottom: 0,
                          width: size.maxWidth * .44,
                          child: ShaderMask(
                            blendMode: BlendMode.dstIn,
                            shaderCallback: (rect) => const LinearGradient(
                              colors: [Colors.transparent, Colors.white],
                            ).createShader(rect),
                            child: const PharmacyBanner(height: 220),
                          ),
                        ),
                      Padding(
                        padding: const EdgeInsets.all(34),
                        child: SizedBox(
                          width: size.maxWidth >= 650
                              ? size.maxWidth * .65
                              : null,
                          child: const Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Icon(
                                Icons.badge_outlined,
                                color: Colors.white,
                                size: 42,
                              ),
                              SizedBox(height: 14),
                              Text(
                                'Who is scanning?',
                                style: TextStyle(
                                  fontFamily: 'Roboto',
                                  color: Colors.white,
                                  fontSize: 36,
                                  fontWeight: FontWeight.w800,
                                  letterSpacing: -.7,
                                ),
                              ),
                              SizedBox(height: 10),
                              SizedBox(
                                width: 44,
                                child: Divider(
                                  color: Color(0xff6ce6da),
                                  thickness: 5,
                                ),
                              ),
                              SizedBox(height: 8),
                              Text(
                                'Choose your Employee ID or enter it below to continue.',
                                style: TextStyle(
                                  fontFamily: 'Roboto',
                                  color: Colors.white,
                                  fontSize: 17,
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
              ),
              Padding(
                padding: const EdgeInsets.all(34),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    if (savedNames.any(isScannerEmployeeId)) ...[
                      const Text(
                        'Choose your Employee ID',
                        style: TextStyle(
                          fontFamily: 'Roboto',
                          color: ink,
                          fontSize: 21,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      const SizedBox(height: 14),
                      Wrap(
                        spacing: 10,
                        runSpacing: 10,
                        children: [
                          for (final person in savedNames.where(
                            isScannerEmployeeId,
                          ))
                            ChoiceChip(
                              selected:
                                  name.text.trim().toLowerCase() ==
                                  person.toLowerCase(),
                              showCheckmark: true,
                              selectedColor: const Color(0xffcceaff),
                              backgroundColor: const Color(0xfff5f8fb),
                              label: Text(
                                person,
                                style: const TextStyle(
                                  fontFamily: 'Roboto',
                                  color: Colors.black,
                                  fontSize: 15,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                              padding: const EdgeInsets.symmetric(
                                horizontal: 14,
                                vertical: 12,
                              ),
                              onSelected: confirmingName
                                  ? null
                                  : (_) => setState(() => name.text = person),
                            ),
                        ],
                      ),
                      const SizedBox(height: 24),
                    ],
                    TextField(
                      key: const ValueKey('scanner-employee-id'),
                      controller: name,
                      enabled: !confirmingName,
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
                      onChanged: (_) => setState(() {}),
                      onSubmitted: (_) => confirmName(),
                      style: const TextStyle(
                        fontFamily: 'Roboto',
                        color: Colors.black,
                        fontSize: 18,
                        fontWeight: FontWeight.w600,
                      ),
                      decoration: field(
                        'Employee ID',
                        label: 'Employee ID',
                        prefix: const Icon(
                          Icons.person_outline_rounded,
                          color: accent,
                        ),
                      ).copyWith(counterText: ''),
                    ),
                    const SizedBox(height: 22),
                    FilledButton.icon(
                      onPressed:
                          confirmingName || !isScannerEmployeeId(name.text)
                          ? null
                          : confirmName,
                      style: FilledButton.styleFrom(
                        minimumSize: const Size.fromHeight(58),
                        foregroundColor: Colors.white,
                        disabledBackgroundColor: const Color(0xffdce4ed),
                        disabledForegroundColor: const Color(0xff7b8795),
                        textStyle: const TextStyle(
                          fontFamily: 'Roboto',
                          fontSize: 18,
                          fontWeight: FontWeight.w700,
                        ),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(26),
                        ),
                        elevation: 0,
                      ),
                      icon: const Icon(Icons.arrow_forward_rounded),
                      label: Text(confirmingName ? 'Saving ID...' : 'Continue'),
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

  Widget branchCard(Map<String, dynamic> branch) {
    final sections = List<Map<String, dynamic>>.from(
      branch['sections'] as List,
    );
    final done = sections
        .where(
          (section) =>
              section['ready'] == true && section['phase'] == 'completed',
        )
        .length;
    final progress = sections.isEmpty ? 0.0 : done / sections.length;
    return Container(
      key: ValueKey('verification-branch:${branch["branch"]}'),
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
        gradient: const LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [Colors.white, Color(0xfff8fcff)],
        ),
        borderRadius: BorderRadius.circular(22),
        border: Border.all(color: const Color(0xffd2e1f6)),
        boxShadow: const [
          BoxShadow(
            color: Color(0x15146eb0),
            blurRadius: 22,
            offset: Offset(0, 8),
          ),
        ],
      ),
      child: Padding(
        padding: const EdgeInsets.all(20),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            LayoutBuilder(
              builder: (context, size) {
                final identity = Row(
                  children: [
                    dashboardIcon(Icons.storefront_outlined, accent),
                    const SizedBox(width: 16),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            StoreBranchIdentityRegistry.displayName(
                              branch['branch'] as String,
                            ),
                            style: const TextStyle(
                              fontFamily: 'Roboto',
                              color: Colors.black,
                              fontSize: 21,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                          const SizedBox(height: 6),
                          Text(
                            '${sections.length} verification sections',
                            style: const TextStyle(
                              fontFamily: 'Roboto',
                              color: muted,
                              fontSize: 13,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                );
                final bar = Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      '$done of ${sections.length} sections scanned',
                      style: const TextStyle(
                        fontFamily: 'Roboto',
                        color: ink,
                        fontSize: 13,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const SizedBox(height: 10),
                    ClipRRect(
                      borderRadius: BorderRadius.circular(8),
                      child: LinearProgressIndicator(
                        value: progress,
                        minHeight: 8,
                        backgroundColor: const Color(0xffe5ecf5),
                        valueColor: const AlwaysStoppedAnimation(
                          Color(0xff1b9b67),
                        ),
                      ),
                    ),
                  ],
                );
                if (size.maxWidth < 450) {
                  return Column(
                    children: [identity, const SizedBox(height: 20), bar],
                  );
                }
                return Row(
                  children: [
                    Expanded(flex: 3, child: identity),
                    const SizedBox(width: 30),
                    Expanded(flex: 2, child: bar),
                  ],
                );
              },
            ),
            const SizedBox(height: 20),
            LayoutBuilder(
              builder: (context, size) {
                final width = size.maxWidth < 440
                    ? size.maxWidth
                    : (size.maxWidth - 20) / 2;
                return Wrap(
                  spacing: 20,
                  runSpacing: 18,
                  children: [
                    for (final section in sections)
                      SizedBox(
                        width: width,
                        child: sectionButton(
                          branch['branch'] as String,
                          section,
                        ),
                      ),
                  ],
                );
              },
            ),
          ],
        ),
      ),
    );
  }

  Widget sectionButton(String branch, Map<String, dynamic> section) {
    final ready = section['ready'] == true;
    final phase = section['phase'];
    final available = ready && ['available', 'stale'].contains(phase);
    final color = !ready
        ? const Color(0xffb3261e)
        : phase == 'completed'
        ? const Color(0xff166534)
        : phase == 'working'
        ? const Color(0xffb45309)
        : accent;
    final status = !ready
        ? 'Awaiting upload'
        : phase == 'completed'
        ? 'Scanning completed'
        : phase == 'working'
        ? 'Reserved - ${section['verifier']}'
        : 'Ready to scan';
    final badge = !ready
        ? 'Not ready'
        : phase == 'completed'
        ? 'Completed'
        : phase == 'working'
        ? 'In progress'
        : 'Ready';
    return OutlinedButton(
      onPressed:
          nameConfirmed &&
              isScannerEmployeeId(confirmedName) &&
              available &&
              !locked
          ? () => run(
              () => c.acquire(
                branch,
                section['category'] as String,
                confirmedName,
              ),
            )
          : null,
      style: OutlinedButton.styleFrom(
        foregroundColor: color,
        disabledForegroundColor: color,
        backgroundColor: Color.lerp(color, Colors.white, .96),
        disabledBackgroundColor: Color.lerp(color, Colors.white, .96),
        elevation: available ? 3 : 0,
        shadowColor: color.withValues(alpha: .15),
        side: BorderSide(color: color.withValues(alpha: .3)),
        padding: const EdgeInsets.all(14),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(17)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              dashboardIcon(
                section['category'] == 'Medicine'
                    ? Icons.medication_outlined
                    : Icons.inventory_2_outlined,
                color,
              ),
              const SizedBox(width: 13),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      section['category'] as String,
                      style: const TextStyle(
                        fontFamily: 'Roboto',
                        color: ink,
                        fontSize: 19,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    const SizedBox(height: 7),
                    Text(
                      status,
                      style: TextStyle(
                        fontFamily: 'Roboto',
                        color: color,
                        fontSize: 13,
                        fontWeight: FontWeight.w600,
                        height: 1.5,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 16),
          Row(
            children: [
              Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 10,
                  vertical: 5,
                ),
                decoration: BoxDecoration(
                  color: color.withValues(alpha: .09),
                  borderRadius: BorderRadius.circular(16),
                ),
                child: Text(
                  badge,
                  style: TextStyle(
                    fontFamily: 'Roboto',
                    color: color,
                    fontSize: 11,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
              const Spacer(),
              Icon(
                available
                    ? Icons.touch_app_outlined
                    : !ready
                    ? Icons.lock_outline_rounded
                    : phase == 'completed'
                    ? Icons.check_circle_outline_rounded
                    : Icons.timelapse_rounded,
                color: color,
                size: 20,
              ),
            ],
          ),
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 12),
            child: Divider(height: 1, color: color.withValues(alpha: .15)),
          ),
          if (available)
            Container(
              height: 46,
              padding: const EdgeInsets.symmetric(horizontal: 16),
              decoration: BoxDecoration(
                color: color,
                borderRadius: BorderRadius.circular(11),
                boxShadow: [
                  BoxShadow(
                    color: color.withValues(alpha: .2),
                    offset: const Offset(0, 3),
                    blurRadius: 6,
                  ),
                ],
              ),
              child: const Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Text(
                    'Start scanning',
                    style: TextStyle(
                      fontFamily: 'Roboto',
                      color: Colors.white,
                      fontSize: 15,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  SizedBox(width: 12),
                  Icon(
                    Icons.arrow_forward_rounded,
                    color: Colors.white,
                    size: 19,
                  ),
                ],
              ),
            )
          else
            SizedBox(
              height: 46,
              child: Row(
                children: [
                  Icon(Icons.qr_code_scanner_rounded, size: 16, color: color),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      phase == 'completed' && ready
                          ? 'Verification finished'
                          : !ready
                          ? 'Ask preparer to upload'
                          : 'Another verifier is working',
                      style: const TextStyle(
                        fontFamily: 'Roboto',
                        color: muted,
                        fontSize: 12,
                      ),
                    ),
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }

  InputDecoration field(
    String hint, {
    required String label,
    Widget? prefix,
    Widget? suffix,
  }) => CountUi.input(hint, label: label, prefix: prefix, suffix: suffix)
      .copyWith(
        labelStyle: const TextStyle(
          fontFamily: 'Roboto',
          color: muted,
          fontSize: 13,
          fontWeight: FontWeight.w500,
        ),
        floatingLabelStyle: const TextStyle(
          fontFamily: 'Roboto',
          color: muted,
          fontSize: 13,
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(11),
          borderSide: const BorderSide(color: line),
        ),
        disabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(11),
          borderSide: const BorderSide(color: line),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(11),
          borderSide: const BorderSide(color: accent, width: 1.5),
        ),
      );

  Widget recovery() => surface(
    Column(
      children: [
        const Text(
          'Recover the section connection before scanning.',
          style: TextStyle(fontFamily: 'Roboto', color: ink),
        ),
        const SizedBox(height: 16),
        FilledButton(
          onPressed: c.busy ? null : () => run(c.synchronize),
          child: const Text('Recover section'),
        ),
        if (c.workspace?['claim_rejected'] == true)
          TextButton(
            onPressed: () => run(c.abandonUnclaimed),
            child: const Text('Return to sections'),
          ),
      ],
    ),
  );

  Widget workspace() => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      if (!c.connected)
        message(
          'Offline. Counts save on this device. Connect to finish scanning.',
          Icons.wifi_off_rounded,
        ),
      if (c.fenced)
        surface(
          Column(
            children: [
              const Text(
                'Ownership or prepared results changed. Keep saved counts for Store review.',
              ),
              TextButton(
                onPressed: c.busy ? null : () => run(c.archiveFencedWork),
                child: const Text('Keep local archive and return to sections'),
              ),
            ],
          ),
        ),
      if (c.uncertain)
        surface(
          Column(
            children: [
              const Text(
                'Synchronization is pending. Retry the saved request before editing.',
              ),
              FilledButton(
                onPressed: c.busy ? null : () => run(c.synchronize),
                child: const Text('Retry saved synchronization'),
              ),
            ],
          ),
        ),
      if (!c.fenced && !c.uncertain) ...[
        surface(
          Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  const Expanded(
                    child: Text(
                      'Scan products',
                      style: TextStyle(
                        fontFamily: 'Roboto',
                        color: ink,
                        fontSize: 22,
                        fontWeight: FontWeight.w700,
                        letterSpacing: -.5,
                      ),
                    ),
                  ),
                  const Icon(
                    Icons.qr_code_scanner_rounded,
                    color: accent,
                    size: 23,
                  ),
                ],
              ),
              const SizedBox(height: 9),
              Row(
                children: [
                  const Icon(
                    Icons.person_outline_rounded,
                    color: muted,
                    size: 15,
                  ),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Text(
                      '${c.workspace!['verifier']}',
                      style: const TextStyle(
                        fontFamily: 'Roboto',
                        color: Colors.black,
                        fontSize: 13,
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 24),
              Container(
                padding: const EdgeInsets.all(18),
                decoration: BoxDecoration(
                  gradient: const LinearGradient(
                    begin: Alignment.topLeft,
                    end: Alignment.bottomRight,
                    colors: [Color(0xfff2fbff), Color(0xffe0f2ff)],
                  ),
                  border: Border.all(color: const Color(0xffd9eaf1)),
                  borderRadius: BorderRadius.circular(14),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    const Text(
                      'Product barcode',
                      style: TextStyle(
                        fontFamily: 'Roboto',
                        color: ink,
                        fontSize: 17,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    const SizedBox(height: 14),
                    TextField(
                      controller: barcode,
                      focusNode: scanFocus,
                      autofocus: true,
                      enabled: !locked,
                      onSubmitted: match,
                      onChanged: barcodeChanged,
                      style: const TextStyle(
                        fontFamily: 'Roboto',
                        color: ink,
                        fontSize: 19,
                        fontWeight: FontWeight.w500,
                        letterSpacing: .4,
                      ),
                      decoration:
                          field(
                            'Scan or enter the full barcode',
                            label: 'Barcode',
                            prefix: const Icon(
                              Icons.qr_code_scanner_rounded,
                              color: accent,
                              size: 23,
                            ),
                            suffix: ValueListenableBuilder<TextEditingValue>(
                              valueListenable: barcode,
                              builder: (context, value, child) => Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  if (value.text.isNotEmpty || selected != null)
                                    IconButton(
                                      tooltip: 'Clear scanned product',
                                      onPressed: locked
                                          ? null
                                          : () {
                                              clear();
                                              notices.currentState
                                                  ?.clearSnackBars();
                                              notices.currentState
                                                  ?.removeCurrentSnackBar();
                                            },
                                      icon: const Icon(
                                        Icons.close_rounded,
                                        color: Color(0xffb3261e),
                                        size: 24,
                                      ),
                                    ),
                                  IconButton(
                                    tooltip: 'Find scanned barcode',
                                    onPressed: locked || selected != null
                                        ? null
                                        : () => match(barcode.text),
                                    icon: const Icon(
                                      Icons.search_rounded,
                                      size: 20,
                                    ),
                                  ),
                                  if (kIsWeb || widget.camera != null)
                                    IconButton(
                                      tooltip: 'Scan with camera',
                                      onPressed: locked || selected != null
                                          ? null
                                          : camera,
                                      icon: const Icon(
                                        Icons.document_scanner_outlined,
                                        size: 20,
                                      ),
                                    ),
                                  const SizedBox(width: 4),
                                ],
                              ),
                            ),
                          ).copyWith(
                            contentPadding: const EdgeInsets.symmetric(
                              horizontal: 16,
                              vertical: 21,
                            ),
                          ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 22),
              AnimatedContainer(
                duration: transition,
                padding: const EdgeInsets.all(16),
                decoration: BoxDecoration(
                  color: selected == null
                      ? const Color(0xfffafbfd)
                      : const Color(0xfff5faf8),
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(
                    color: selected == null ? line : const Color(0xffcfe5da),
                  ),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            selected == null
                                ? 'Item Name'
                                : replacing
                                ? 'Editing saved count'
                                : 'Barcode matched - enter quantity',
                            style: TextStyle(
                              fontFamily: 'Roboto',
                              color: selected == null
                                  ? muted
                                  : const Color(0xff15803d),
                              fontSize: selected == null ? 13 : 14,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ),
                        if (selected != null)
                          const Icon(
                            Icons.check_circle_outline_rounded,
                            color: Color(0xff27815e),
                            size: 17,
                          ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    Text(
                      selected?.name ?? 'Scan a product first',
                      style: TextStyle(
                        fontFamily: 'Roboto',
                        color: selected == null ? muted : Colors.black,
                        fontSize: 16,
                        fontWeight: FontWeight.w600,
                        height: 1.5,
                      ),
                    ),
                    if (selected != null) ...[
                      const SizedBox(height: 5),
                      Text(
                        selected!.code,
                        style: const TextStyle(
                          fontFamily: 'Roboto',
                          color: muted,
                          fontSize: 12,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
              const SizedBox(height: 24),
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(
                    child: TextField(
                      controller: quantity,
                      focusNode: qtyFocus,
                      enabled: !locked && selected != null,
                      onChanged: (_) => setState(() {}),
                      onSubmitted: (_) => save(),
                      style: const TextStyle(
                        fontFamily: 'Roboto',
                        color: ink,
                        fontSize: 23,
                        fontWeight: FontWeight.w700,
                      ),
                      keyboardType: const TextInputType.numberWithOptions(
                        decimal: true,
                      ),
                      decoration:
                          field(
                            'Enter quantity',
                            label: replacing
                                ? 'Your total counted Qty'
                                : 'Counted Qty to add',
                          ).copyWith(
                            contentPadding: const EdgeInsets.symmetric(
                              horizontal: 18,
                              vertical: 17,
                            ),
                          ),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Container(
                    height: 65,
                    width: 80,
                    alignment: Alignment.center,
                    decoration: BoxDecoration(
                      color: const Color(0xffecf5ff),
                      border: Border.all(color: line),
                      borderRadius: BorderRadius.circular(11),
                    ),
                    child: const Text(
                      'BOX',
                      style: TextStyle(
                        fontFamily: 'Roboto',
                        color: ink,
                        fontSize: 14,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                ],
              ),
              if (selected != null &&
                  !replacing &&
                  c.quantity(selected!.code) > 0)
                Padding(
                  padding: const EdgeInsets.only(top: 10),
                  child: Text(
                    'Your previous count: ${c.quantity(selected!.code)} BOX',
                    style: const TextStyle(
                      fontFamily: 'Roboto',
                      color: muted,
                      fontSize: 12,
                    ),
                  ),
                ),
              const Padding(
                padding: EdgeInsets.symmetric(vertical: 24),
                child: Divider(height: 1, color: line),
              ),
              Row(
                children: [
                  Expanded(
                    child: FilledButton.icon(
                      onPressed: locked || selected == null || !validQuantity
                          ? null
                          : save,
                      icon: const Icon(Icons.check_rounded, size: 19),
                      label: const Text('Save'),
                    ),
                  ),
                  const SizedBox(width: 12),
                  TextButton(
                    onPressed: locked || selected == null ? null : clear,
                    style: TextButton.styleFrom(foregroundColor: muted),
                    child: const Text('Cancel'),
                  ),
                ],
              ),
            ],
          ),
        ),
      ],
    ],
  );

  Widget message(String text, IconData icon) => Container(
    margin: const EdgeInsets.only(bottom: 14),
    padding: const EdgeInsets.all(14),
    decoration: BoxDecoration(
      color: const Color(0xfffff5e9),
      borderRadius: BorderRadius.circular(12),
    ),
    child: Row(
      children: [
        Icon(icon, size: 18, color: const Color(0xff995b1e)),
        const SizedBox(width: 10),
        Expanded(
          child: Text(
            text,
            style: const TextStyle(
              fontFamily: 'Roboto',
              color: Color(0xff995b1e),
              fontSize: 13,
              height: 1.5,
            ),
          ),
        ),
      ],
    ),
  );

  Widget countedProducts() {
    final rows = c.counts.reversed.toList();
    final products = {for (final product in c.products) product.code: product};
    return Container(
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(22),
        border: Border.all(color: line),
        boxShadow: const [
          BoxShadow(
            color: Color(0x141068ab),
            blurRadius: 24,
            offset: Offset(0, 9),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.all(20),
            child: Row(
              children: [
                const Expanded(
                  child: Text(
                    'Scanned products',
                    style: TextStyle(
                      fontFamily: 'Roboto',
                      color: ink,
                      fontSize: 21,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
                Text(
                  '${rows.length}',
                  style: const TextStyle(
                    fontFamily: 'Roboto',
                    color: accent,
                    fontSize: 20,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ],
            ),
          ),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 11),
            color: const Color(0xfff7f9fb),
            child: const Row(
              children: [
                Expanded(
                  child: Text(
                    'PRODUCT',
                    style: TextStyle(
                      fontFamily: 'Roboto',
                      color: muted,
                      fontSize: 10,
                      fontWeight: FontWeight.w600,
                      letterSpacing: .7,
                    ),
                  ),
                ),
                Text(
                  'COUNTED',
                  style: TextStyle(
                    fontFamily: 'Roboto',
                    color: muted,
                    fontSize: 10,
                    fontWeight: FontWeight.w600,
                    letterSpacing: .7,
                  ),
                ),
              ],
            ),
          ),
          Expanded(
            child: rows.isEmpty
                ? const Center(
                    child: Padding(
                      padding: EdgeInsets.all(24),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(
                            Icons.qr_code_scanner_rounded,
                            size: 35,
                            color: Color(0xff90aebf),
                          ),
                          SizedBox(height: 16),
                          Text(
                            'No products scanned yet',
                            style: TextStyle(
                              fontFamily: 'Roboto',
                              color: ink,
                              fontSize: 17,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                          SizedBox(height: 7),
                          Text(
                            'Saved counts will appear here.',
                            style: TextStyle(
                              fontFamily: 'Roboto',
                              color: muted,
                              fontSize: 12,
                            ),
                          ),
                        ],
                      ),
                    ),
                  )
                : ListView.separated(
                    itemCount: rows.length,
                    separatorBuilder: (_, _) =>
                        const Divider(height: 1, color: line),
                    itemBuilder: (context, index) {
                      final row = rows[index];
                      final product = products[row['item_code']]!;
                      final active = selected?.code == product.code;
                      return Material(
                        color: active ? const Color(0xfff0f7fa) : Colors.white,
                        child: InkWell(
                          onTap: locked ? null : () => editCount(product, row),
                          child: Padding(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 20,
                              vertical: 17,
                            ),
                            child: Row(
                              children: [
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      Text(
                                        product.name,
                                        style: const TextStyle(
                                          fontFamily: 'Roboto',
                                          color: Colors.black,
                                          fontSize: 13,
                                          fontWeight: FontWeight.w600,
                                          height: 1.5,
                                        ),
                                      ),
                                      const SizedBox(height: 4),
                                      Text(
                                        product.code,
                                        style: const TextStyle(
                                          fontFamily: 'Roboto',
                                          color: muted,
                                          fontSize: 11,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                                const SizedBox(width: 12),
                                Column(
                                  crossAxisAlignment: CrossAxisAlignment.end,
                                  children: [
                                    Text(
                                      '${row['qty']} BOX',
                                      style: const TextStyle(
                                        fontFamily: 'Roboto',
                                        color: accent,
                                        fontSize: 15,
                                        fontWeight: FontWeight.w700,
                                      ),
                                    ),
                                    const SizedBox(height: 4),
                                    TextButton.icon(
                                      key: ValueKey(
                                        'edit-scan:${product.code}',
                                      ),
                                      onPressed: locked
                                          ? null
                                          : () => editCount(product, row),
                                      style: TextButton.styleFrom(
                                        foregroundColor: accent,
                                        textStyle: const TextStyle(
                                          fontFamily: 'Roboto',
                                          fontSize: 13,
                                          fontWeight: FontWeight.w700,
                                        ),
                                      ),
                                      icon: const Icon(
                                        Icons.edit_outlined,
                                        size: 19,
                                      ),
                                      label: const Text('Edit'),
                                    ),
                                  ],
                                ),
                              ],
                            ),
                          ),
                        ),
                      );
                    },
                  ),
          ),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 14),
            decoration: const BoxDecoration(
              border: Border(top: BorderSide(color: line)),
            ),
            child: Row(
              children: [
                const Icon(Icons.edit_outlined, size: 14, color: muted),
                const SizedBox(width: 7),
                const Expanded(
                  child: Text(
                    'Press Edit to change the saved quantity.',
                    style: TextStyle(
                      fontFamily: 'Roboto',
                      color: muted,
                      fontSize: 11,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
