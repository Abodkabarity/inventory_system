import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart';
import '../../data/repositories/branch_near_expiry_repository.dart';
import '../../domain/entities/branch_near_expiry.dart';
import 'branch_expiry_camera_stub.dart'
    if (dart.library.html) 'branch_expiry_camera_web.dart';
import 'branch_expiry_style.dart';
import 'branch_expiry_count_ui.dart';
import 'branch_expiry_catalog_loading.dart';
import 'other_expiry_month_picker.dart';

class BranchExpiryCountForm extends StatefulWidget {
  final BranchNearExpiryRepository repository;
  final String? projectId;
  final List<BranchExpiryEntry> savedEntries;
  final DateTime countMonth;
  final List<DateTime> allowedExpiryMonths;
  final bool readOnly;
  final Future<bool> Function(Map<String, dynamic>) onSave;
  final VoidCallback onSaved;
  final ValueChanged<bool> onSaving;
  final ValueChanged<List<BranchExpiryProduct>>? onProductsLoaded;
  final String? Function() errorMessage;
  const BranchExpiryCountForm({
    super.key,
    required this.repository,
    required this.projectId,
    required this.savedEntries,
    required this.countMonth,
    required this.allowedExpiryMonths,
    required this.onSave,
    required this.onSaved,
    required this.onSaving,
    this.onProductsLoaded,
    required this.errorMessage,
    this.readOnly = false,
  });
  @override
  State<BranchExpiryCountForm> createState() => _BranchExpiryCountFormState();
}

class _BranchExpiryCountFormState extends State<BranchExpiryCountForm> {
  final _scan = TextEditingController(),
      _name = TextEditingController(),
      _quantity = TextEditingController();
  final _scanFocus = FocusNode(),
      _nameFocus = FocusNode(),
      _qtyFocus = FocusNode();
  List<BranchExpiryProduct> _products = [];
  BranchExpiryCatalogProgress? _catalogProgress;
  BranchExpiryProduct? _selected;
  String? _unit, _error, _success;
  String _query = '';
  bool _nameSuggestions = false,
      _loading = true,
      _saving = false,
      _confirming = false;
  DateTime? _expiry;
  int _expiryFieldVersion = 0;
  int _highlight = 0;
  bool get _enabled =>
      !_saving && !_confirming && !_loading && !widget.readOnly;
  num? get _count => num.tryParse(_quantity.text.trim());
  bool get _ready =>
      _enabled &&
      _selected != null &&
      _name.text == _selected!.name &&
      widget.projectId != null &&
      _unit != null &&
      _expiry != null &&
      (widget.allowedExpiryMonths.contains(_expiry) ||
          isSupportedOtherExpiryMonth(_expiry!)) &&
      _count != null &&
      _count!.isFinite &&
      _count! > 0;
  String? _matchedQuery;
  Future<void> _chooseExpiry(DateTime? value) async {
    if (!_enabled || value == null) return;
    if (value != otherExpiryMonthOption) {
      setState(() => _expiry = value);
      return;
    }
    final project = widget.projectId;
    setState(() => _confirming = true);
    widget.onSaving(true);
    DateTime? picked;
    try {
      picked = await pickOtherExpiryMonth(
        context,
        initial:
            _expiry ?? widget.allowedExpiryMonths.firstOrNull ?? DateTime.now(),
        primary: CountUi.accent,
      );
    } finally {
      if (mounted) {
        widget.onSaving(false);
        setState(() {
          _confirming = false;
          // Reset FormField's internal menu-action value, including on Cancel.
          _expiryFieldVersion++;
        });
      }
    }
    if (mounted &&
        picked != null &&
        widget.projectId == project &&
        !widget.readOnly) {
      setState(() => _expiry = picked);
    }
  }

  List<BranchExpiryProduct> _matchedProducts = [];
  List<BranchExpiryProduct> get _matches {
    if (_matchedQuery != _query) {
      _matchedQuery = _query;
      _matchedProducts = _query.isEmpty
          ? []
          : _products.where((p) => p.matches(_query)).take(8).toList();
    }
    return _matchedProducts;
  }

  @override
  void initState() {
    super.initState();
    _scanFocus.onKeyEvent = _suggestionKey;
    _nameFocus.onKeyEvent = _suggestionKey;
    _load();
  }

  @override
  void didUpdateWidget(covariant BranchExpiryCountForm oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.projectId != widget.projectId) {
      _clear();
      _scanFocus.requestFocus();
    }
  }

  @override
  void dispose() {
    _scan.dispose();
    _name.dispose();
    _quantity.dispose();
    _scanFocus.dispose();
    _nameFocus.dispose();
    _qtyFocus.dispose();
    super.dispose();
  }

  void _clear() {
    _selected = null;
    _unit = null;
    _expiry = null;
    _query = '';
    _scan.clear();
    _name.clear();
    _quantity.clear();
    _error = null;
    _success = null;
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final products = await widget.repository.catalog(
        onProgress: (progress) {
          if (mounted) setState(() => _catalogProgress = progress);
        },
      );
      if (mounted) {
        setState(() {
          _products = products;
          _matchedQuery = null;
          _loading = false;
        });
        widget.onProductsLoaded?.call(products);
      }
    } catch (_) {
      if (mounted) {
        setState(() {
          _loading = false;
          _error = 'Could not load products. Check your connection and retry.';
        });
      }
    }
  }

  void _select(BranchExpiryProduct product) {
    setState(() {
      _selected = product;
      _quantity.text = '1';
      _expiry = null;
      _name.text = product.name;
      _unit = product.units.first;
      _query = '';
      _error = null;
      _success = null;
    });
    _qtyFocus.requestFocus();
    _quantity.selection = TextSelection(
      baseOffset: 0,
      extentOffset: _quantity.text.length,
    );
  }

  List<BranchExpiryEntry> _savedForProduct(BranchExpiryProduct product) =>
      widget.savedEntries
          .where((entry) => entry.itemCode == product.code)
          .toList();

  List<BranchExpiryEntry> _matchingSavedEntries(
    BranchExpiryProduct product,
    String unit,
    DateTime expiry,
  ) => _savedForProduct(product)
      .where(
        (entry) =>
            entry.unit.trim().toLowerCase() == unit.trim().toLowerCase() &&
            entry.expiry.year == expiry.year &&
            entry.expiry.month == expiry.month,
      )
      .toList();

  String _quantityWithUnit(num quantity, String unit) =>
      '${ExpiryStyle.qty(quantity)} $unit';

  Future<bool> _confirmAdditionalQuantity({
    required BranchExpiryProduct product,
    required String unit,
    required DateTime expiry,
    required num quantity,
    required List<BranchExpiryEntry> matches,
  }) async {
    final current = matches.fold<num>(0, (sum, entry) => sum + entry.quantity);
    final date = DateFormat('MM/yyyy').format(expiry);
    return await showDialog<bool>(
          context: context,
          barrierDismissible: false,
          builder: (dialogContext) => AlertDialog(
            backgroundColor: Colors.white,
            surfaceTintColor: Colors.transparent,
            elevation: 18,
            shadowColor: CountUi.primaryDeep.withValues(alpha: .18),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(22),
              side: const BorderSide(color: CountUi.fieldLine),
            ),
            title: const Text(
              'Product already recorded',
              style: TextStyle(color: CountUi.ink, fontWeight: FontWeight.w700),
            ),
            content: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 440),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    product.name,
                    style: const TextStyle(
                      color: CountUi.ink,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  const SizedBox(height: 10),
                  Text(
                    'A saved Near Check already exists for $unit · $date. '
                    'Current quantity: ${_quantityWithUnit(current, unit)}.',
                    style: const TextStyle(color: CountUi.muted, height: 1.45),
                  ),
                  const SizedBox(height: 8),
                  Text(
                    'Add ${_quantityWithUnit(quantity, unit)} to make '
                    '${_quantityWithUnit(current + quantity, unit)}?',
                    style: const TextStyle(
                      color: CountUi.ink,
                      fontWeight: FontWeight.w600,
                      height: 1.45,
                    ),
                  ),
                ],
              ),
            ),
            actionsPadding: const EdgeInsets.fromLTRB(18, 4, 20, 18),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(dialogContext, false),
                style: TextButton.styleFrom(foregroundColor: Colors.black),
                child: const Text('Cancel'),
              ),
              FilledButton(
                onPressed: () => Navigator.pop(dialogContext, true),
                style: FilledButton.styleFrom(
                  backgroundColor: CountUi.accent,
                  foregroundColor: Colors.white,
                ),
                child: Text('Add ${_quantityWithUnit(quantity, unit)}'),
              ),
            ],
          ),
        ) ??
        false;
  }

  void _lookup(String value) {
    if (value.trim().isEmpty) return;
    final exact = _products
        .where(
          (p) => p.code == value.trim() || p.barcodes.contains(value.trim()),
        )
        .toList();
    if (exact.length == 1) {
      _select(exact.single);
      return;
    }
    final matches = _products.where((p) => p.matches(value)).take(8).toList();
    if (exact.isEmpty && matches.isNotEmpty) {
      _select(matches[_highlight.clamp(0, matches.length - 1)]);
      return;
    }
    setState(() {
      _query = value.trim();
      _nameSuggestions = false;
      _selected = null;
      _unit = null;
      _error = exact.isEmpty
          ? (matches.isEmpty
                ? 'No product found. Check the barcode or try part of the product name.'
                : 'Choose the correct product from the list below.')
          : 'This barcode matches several products. Select the correct item.';
    });
  }

  void _search(String value, {required bool fromName}) {
    setState(() {
      _query = value.trim();
      _highlight = 0;
      _nameSuggestions = fromName;
      _selected = null;
      _unit = null;
      _error = null;
      _success = null;
      if (!fromName) _name.clear();
    });
  }

  Future<void> _camera() async {
    final value = await showBranchExpiryCamera(context);
    if (!mounted || value == null) return;
    _scan.text = value;
    _lookup(value);
  }

  Future<void> _save() async {
    if (!_enabled) return;
    final qty = num.tryParse(_quantity.text.trim());
    if (_selected == null ||
        widget.projectId == null ||
        _name.text != _selected!.name ||
        _unit == null ||
        _expiry == null ||
        (!widget.allowedExpiryMonths.contains(_expiry) &&
            !isSupportedOtherExpiryMonth(_expiry!)) ||
        qty == null ||
        !qty.isFinite ||
        qty <= 0) {
      setState(
        () => _error =
            'Select the product, unit, quantity and expiry month before approval.',
      );
      return;
    }
    final product = _selected!;
    final project = widget.projectId;
    final unit = _unit!;
    final expiry = _expiry!;
    final matching = _matchingSavedEntries(product, _unit!, _expiry!);
    if (matching.isNotEmpty) {
      setState(() => _confirming = true);
      widget.onSaving(true);
      bool approved;
      try {
        approved = await _confirmAdditionalQuantity(
          product: product,
          unit: unit,
          expiry: expiry,
          quantity: qty,
          matches: matching,
        );
      } finally {
        widget.onSaving(false);
        if (mounted) setState(() => _confirming = false);
      }
      if (!mounted ||
          !approved ||
          widget.projectId != project ||
          widget.readOnly) {
        return;
      }
    }
    setState(() {
      _saving = true;
      _error = null;
      _success = null;
    });
    widget.onSaving(true);
    var saved = false;
    try {
      saved = await widget.onSave({
        'session_id': project,
        'item_code': product.code,
        'unit_type': unit,
        'quantity': qty,
        'expiry_date': DateFormat('yyyy-MM-01').format(expiry),
        'barcode': product.barcodes.contains(_scan.text.trim())
            ? _scan.text.trim()
            : product.barcodes.firstOrNull,
      });
    } catch (_) {
      /* Show the repository's actionable message below. */
    } finally {
      widget.onSaving(false);
    }
    if (!mounted) return;
    setState(() {
      _saving = false;
      if (saved) {
        _clear();
        _success = '${product.name} saved';
      } else {
        _error =
            widget.errorMessage() ??
            'Not saved. Your details are still here. Check your connection and try saving again.';
      }
    });
    if (saved) {
      widget.onSaved();
      _scanFocus.requestFocus();
    }
  }

  KeyEventResult _suggestionKey(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent || _matches.isEmpty) {
      return KeyEventResult.ignored;
    }
    if (event.logicalKey == LogicalKeyboardKey.arrowDown ||
        event.logicalKey == LogicalKeyboardKey.arrowUp) {
      final direction = event.logicalKey == LogicalKeyboardKey.arrowDown
          ? 1
          : -1;
      setState(() {
        _highlight = (_highlight + direction).clamp(0, _matches.length - 1);
      });
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  void _step(int direction) {
    final current = _count != null && _count!.isFinite && _count! > 0
        ? _count!
        : 0;
    final next = current + direction;
    if (next > 0) setState(() => _quantity.text = ExpiryStyle.qty(next));
  }

  Widget _suggestions() => Container(
    margin: const EdgeInsets.only(top: 10),
    constraints: const BoxConstraints(maxHeight: 220),
    decoration: CountUi.card(),
    clipBehavior: Clip.antiAlias,
    child: ListView.separated(
      shrinkWrap: true,
      itemCount: _matches.length,
      separatorBuilder: (_, _) => const Divider(height: 1, color: CountUi.line),
      itemBuilder: (_, i) {
        final p = _matches[i];
        return Material(
          color: i == _highlight ? CountUi.soft : Colors.white,
          child: ListTile(
            dense: false,
            leading: Container(
              padding: const EdgeInsets.all(8),
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(9),
              ),
              child: const Icon(
                Icons.medication_outlined,
                color: CountUi.accent,
                size: 20,
              ),
            ),
            title: Text(
              p.name,
              style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 14),
            ),
            subtitle: Text(
              '${p.code}  ·  ${p.unit}',
              style: const TextStyle(color: CountUi.muted, fontSize: 11),
            ),
            trailing: const Icon(
              Icons.north_west_rounded,
              size: 16,
              color: CountUi.accent,
            ),
            onTap: _enabled ? () => _select(p) : null,
          ),
        );
      },
    ),
  );
  Widget _feedback(String text, {bool error = false}) => Container(
    margin: const EdgeInsets.only(top: 14),
    padding: const EdgeInsets.all(12),
    decoration: BoxDecoration(
      color: error ? const Color(0xFFFFF1EE) : CountUi.soft,
      borderRadius: BorderRadius.circular(10),
    ),
    child: Row(
      children: [
        Icon(
          error
              ? Icons.info_outline_rounded
              : Icons.check_circle_outline_rounded,
          color: error ? const Color(0xFFAD403B) : CountUi.green,
          size: 18,
        ),
        const SizedBox(width: 9),
        Expanded(
          child: Text(
            text,
            style: TextStyle(
              fontSize: 12,
              color: error ? const Color(0xFFAD403B) : CountUi.green,
              height: 1.4,
            ),
          ),
        ),
      ],
    ),
  );

  Widget _sectionTitle(String number, String title, String hint) => Row(
    children: [
      Container(
        width: 25,
        height: 25,
        alignment: Alignment.center,
        decoration: BoxDecoration(
          gradient: const LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: [Color(0xFF47C0EE), CountUi.accent],
          ),
          borderRadius: BorderRadius.circular(9),
        ),
        child: Text(
          number,
          style: const TextStyle(
            color: Colors.white,
            fontSize: 12,
            fontWeight: FontWeight.w700,
          ),
        ),
      ),
      const SizedBox(width: 9),
      Expanded(
        child: Text(
          title,
          style: const TextStyle(
            color: CountUi.ink,
            fontSize: 16,
            fontWeight: FontWeight.w700,
          ),
        ),
      ),
      if (MediaQuery.sizeOf(context).width >= 1180)
        Text(
          hint,
          style: TextStyle(
            color: CountUi.ink.withValues(alpha: .7),
            fontSize: 12,
          ),
        ),
    ],
  );

  @override
  Widget build(BuildContext context) {
    final compact = MediaQuery.sizeOf(context).width < 680;
    final selected = _selected;
    final months = widget.allowedExpiryMonths;
    final badCount =
        _quantity.text.isNotEmpty &&
        (_count == null || !_count!.isFinite || _count! <= 0);
    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.enter, control: true): () {
          if (_ready) _save();
        },
        const SingleActivator(LogicalKeyboardKey.enter, meta: true): () {
          if (_ready) _save();
        },
      },
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Container(
            padding: const EdgeInsets.fromLTRB(20, 18, 20, 20),
            decoration: BoxDecoration(
              gradient: LinearGradient(
                colors: [
                  CountUi.accent.withValues(alpha: .20),
                  const Color(0xFFEAF8FF),
                ],
              ),
              border: Border.all(color: CountUi.accent.withValues(alpha: .55)),
              borderRadius: BorderRadius.circular(16),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                _sectionTitle('1', 'Find a product', 'Scan or search'),
                const SizedBox(height: 16),
                TextField(
                  key: const ValueKey('expiry-scan-product'),
                  controller: _scan,
                  focusNode: _scanFocus,
                  autofocus: true,
                  enabled: _enabled,
                  style: const TextStyle(
                    fontSize: 18,
                    color: CountUi.ink,
                    fontWeight: FontWeight.w500,
                  ),
                  decoration:
                      CountUi.input(
                        'Scan or Search Product',
                        prefix: const Icon(
                          Icons.qr_code_scanner_rounded,
                          color: CountUi.ink,
                          size: 26,
                        ),
                        suffix: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            IconButton(
                              tooltip: 'Search product',
                              onPressed: _enabled
                                  ? () => _lookup(_scan.text)
                                  : null,
                              icon: const Icon(
                                Icons.search_rounded,
                                color: CountUi.ink,
                                size: 21,
                              ),
                            ),
                            if (kIsWeb)
                              IconButton.filledTonal(
                                tooltip: 'Scan with camera',
                                onPressed: _enabled ? _camera : null,
                                style: IconButton.styleFrom(
                                  backgroundColor: CountUi.soft,
                                  foregroundColor: CountUi.ink,
                                ),
                                icon: const Icon(
                                  Icons.document_scanner_outlined,
                                  size: 21,
                                ),
                              ),
                            const SizedBox(width: 4),
                          ],
                        ),
                      ).copyWith(
                        fillColor: Colors.white,
                        contentPadding: const EdgeInsets.symmetric(
                          horizontal: 20,
                          vertical: 21,
                        ),
                        prefixIconConstraints: const BoxConstraints(
                          minWidth: 58,
                        ),
                      ),
                  onChanged: (v) => _search(v, fromName: false),
                  onSubmitted: _lookup,
                ),
              ],
            ),
          ),
          if (!_nameSuggestions && _matches.isNotEmpty) _suggestions(),
          if (_loading)
            Padding(
              padding: const EdgeInsets.only(top: 10),
              child: BranchExpiryCatalogLoading(progress: _catalogProgress),
            ),
          const SizedBox(height: 18),
          _sectionTitle('2', 'Near Check details', 'Unit, quantity & expiry'),
          const SizedBox(height: 14),
          TextField(
            key: const ValueKey('expiry-item-name'),
            controller: _name,
            focusNode: _nameFocus,
            enabled: _enabled,
            style: const TextStyle(
              color: CountUi.ink,
              fontSize: 16,
              fontWeight: FontWeight.w600,
            ),
            decoration: CountUi.input(
              'Search by item name or code',
              label: 'Item Name',
              prefix: const Icon(
                Icons.medication_outlined,
                color: CountUi.ink,
                size: 20,
              ),
              suffix: selected == null
                  ? null
                  : const Icon(
                      Icons.check_circle_rounded,
                      color: CountUi.green,
                      size: 20,
                    ),
            ),
            onChanged: (v) => _search(v, fromName: true),
            onSubmitted: _lookup,
          ),
          if (_nameSuggestions && _matches.isNotEmpty) _suggestions(),
          if (selected != null)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Wrap(
                    spacing: 10,
                    runSpacing: 4,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      ExpiryBadge(selected.code, color: CountUi.muted),
                      if (selected.units.length > 1)
                        Text(
                          '1 ${selected.unit} = ${ExpiryStyle.qty(selected.subunitCount)} ${selected.subunit}',
                          style: const TextStyle(
                            fontSize: 12,
                            color: CountUi.muted,
                          ),
                        ),
                    ],
                  ),
                  if (_savedForProduct(selected).isNotEmpty) ...[
                    const SizedBox(height: 9),
                    Container(
                      key: const ValueKey('expiry-previous-product-notice'),
                      padding: const EdgeInsets.symmetric(
                        horizontal: 11,
                        vertical: 8,
                      ),
                      decoration: BoxDecoration(
                        color: const Color(0xFFFFF7E8),
                        borderRadius: BorderRadius.circular(9),
                        border: Border.all(color: const Color(0xFFF2D49B)),
                      ),
                      child: const Row(
                        children: [
                          Icon(
                            Icons.info_outline_rounded,
                            size: 17,
                            color: Color(0xFF9A6200),
                          ),
                          SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              'This product was scanned earlier in this project. '
                              'You will be asked before adding to the same unit and expiry month.',
                              style: TextStyle(
                                color: Color(0xFF704D07),
                                fontSize: 12,
                                height: 1.35,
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
          const SizedBox(height: 14),
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: DropdownButtonFormField<String>(
                  key: ValueKey('${selected?.code}:$_unit'),
                  initialValue: _unit,
                  isExpanded: true,
                  style: const TextStyle(
                    fontFamily: 'Roboto',
                    color: CountUi.ink,
                    fontSize: 15,
                    fontWeight: FontWeight.w600,
                  ),
                  iconEnabledColor: CountUi.ink,
                  decoration: CountUi.input(
                    'Select unit',
                    label: 'Unit Type',
                    prefix: const Icon(
                      Icons.inventory_2_outlined,
                      size: 19,
                      color: CountUi.ink,
                    ),
                  ),
                  items: (selected?.units ?? <String>[])
                      .map((u) => DropdownMenuItem(value: u, child: Text(u)))
                      .toList(),
                  onChanged: _enabled && selected != null
                      ? (value) => setState(() => _unit = value)
                      : null,
                ),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: TextField(
                  key: const ValueKey('expiry-quantity'),
                  controller: _quantity,
                  focusNode: _qtyFocus,
                  enabled: _enabled,
                  style: const TextStyle(
                    color: CountUi.ink,
                    fontSize: 17,
                    fontWeight: FontWeight.w700,
                  ),
                  keyboardType: const TextInputType.numberWithOptions(
                    decimal: true,
                  ),
                  decoration:
                      CountUi.input(
                        '0',
                        label: 'Quantity',
                        suffix: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            if (!compact)
                              IconButton(
                                tooltip: 'Decrease quantity',
                                onPressed: _enabled && (_count ?? 0) > 1
                                    ? () => _step(-1)
                                    : null,
                                icon: const Icon(
                                  Icons.remove_rounded,
                                  size: 18,
                                ),
                              ),
                            IconButton(
                              tooltip: 'Increase quantity',
                              onPressed: _enabled ? () => _step(1) : null,
                              icon: const Icon(
                                Icons.add_rounded,
                                color: CountUi.ink,
                                size: 18,
                              ),
                            ),
                          ],
                        ),
                      ).copyWith(
                        errorText: badCount
                            ? 'Enter a positive quantity'
                            : null,
                      ),
                  onChanged: (_) => setState(() {}),
                  onSubmitted: (_) {
                    if (_ready) _save();
                  },
                ),
              ),
            ],
          ),
          const SizedBox(height: 18),
          DropdownButtonFormField<DateTime>(
            key: ValueKey('expiry-month:$_expiry:$_expiryFieldVersion'),
            initialValue: _expiry,
            isExpanded: true,
            menuMaxHeight: 300,
            style: const TextStyle(
              fontFamily: 'Roboto',
              color: CountUi.ink,
              fontSize: 15,
              fontWeight: FontWeight.w600,
            ),
            iconEnabledColor: CountUi.ink,
            decoration: CountUi.input(
              'Select month and year',
              label: 'Expiry Date (MM/YYYY)',
              prefix: const Icon(
                Icons.calendar_month_outlined,
                color: CountUi.ink,
                size: 20,
              ),
            ),
            items:
                <DateTime>{...months, ?_expiry}
                    .toList()
                    .map(
                      (m) => DropdownMenuItem(
                        value: m,
                        child: Text(DateFormat('MM/yyyy').format(m)),
                      ),
                    )
                    .toList()
                  ..add(
                    DropdownMenuItem(
                      value: otherExpiryMonthOption,
                      child: const Text('Others…'),
                    ),
                  ),
            onChanged: _enabled ? _chooseExpiry : null,
          ),
          const SizedBox(height: 20),
          FilledButton.icon(
            key: const ValueKey('expiry-approve'),
            onPressed: _ready ? _save : null,
            iconAlignment: IconAlignment.end,
            style: FilledButton.styleFrom(
              backgroundColor: CountUi.accent,
              foregroundColor: Colors.white,
              elevation: _ready ? 2 : 0,
              shadowColor: CountUi.primaryDeep.withValues(alpha: .2),
              disabledBackgroundColor: const Color(0xFFD9E7F0),
              disabledForegroundColor: Colors.white70,
              minimumSize: const Size(double.infinity, 50),
              padding: const EdgeInsets.symmetric(vertical: 16, horizontal: 22),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(12),
              ),
            ),
            icon: _saving
                ? const SizedBox(
                    width: 18,
                    height: 18,
                    child: CircularProgressIndicator(
                      strokeWidth: 2,
                      color: Colors.white,
                    ),
                  )
                : const Icon(Icons.check_rounded, size: 20),
            label: Text(
              _saving ? 'Saving…' : 'Approve',
              style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w700),
            ),
          ),
          const SizedBox(height: 9),
          Text(
            _ready
                ? 'Ready to save · Ctrl + Enter to approve'
                : 'Select a product, quantity and expiry to approve',
            textAlign: TextAlign.center,
            style: const TextStyle(fontSize: 12, color: CountUi.muted),
          ),
          AnimatedSize(
            duration: const Duration(milliseconds: 160),
            child: Column(
              children: [
                if (_error != null) _feedback(_error!, error: true),
                if (_success != null) _feedback(_success!),
                if (!_loading && _products.isEmpty)
                  TextButton(
                    onPressed: _load,
                    child: const Text('Retry product download'),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
