import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart';

import '../../domain/entities/branch_near_expiry.dart';
import 'branch_expiry_month_picker.dart';
import 'branch_expiry_style.dart';

enum BranchExpiryEditField { all, quantity, expiry }

typedef BranchExpiryUnitEdit = ({
  BranchExpiryEntry? target,
  String unit,
  num quantity,
  DateTime expiry,
});

class BranchExpiryEntryEditor extends StatefulWidget {
  final BranchExpiryEntry entry;
  final List<BranchExpiryEntry> related;
  final BranchExpiryEditField field;
  final List<DateTime> allowedExpiryMonths;
  final Future<BranchExpiryProduct?> Function()? loadProduct;
  final Future<String?> Function(List<BranchExpiryUnitEdit> changes) onSave;

  const BranchExpiryEntryEditor({
    super.key,
    required this.entry,
    required this.related,
    required this.field,
    required this.allowedExpiryMonths,
    required this.loadProduct,
    required this.onSave,
  });

  @override
  State<BranchExpiryEntryEditor> createState() =>
      _BranchExpiryEntryEditorState();
}

class _UnitDraft {
  final BranchExpiryEntry? target;
  final String unit;
  final TextEditingController controller;
  _UnitDraft(this.target, this.unit)
    : controller = TextEditingController(text: '${target?.quantity ?? 0}');
}

class _BranchExpiryEntryEditorState extends State<BranchExpiryEntryEditor> {
  late DateTime _expiry = widget.entry.expiry;
  final _drafts = <_UnitDraft>[];
  BranchExpiryProduct? _product;
  bool _loadingUnits = false, _unitError = false, _saving = false;
  String? _error;
  bool get _expiryOnly => widget.field == BranchExpiryEditField.expiry;
  String _unitKey(String unit) => unit.trim().toLowerCase();

  @override
  void initState() {
    super.initState();
    _drafts.add(_UnitDraft(widget.entry, widget.entry.unit));
    for (final row in widget.related) {
      if (row.id != widget.entry.id) _drafts.add(_UnitDraft(row, row.unit));
    }
    if (!_expiryOnly && widget.loadProduct != null) _loadProduct();
  }

  Future<void> _loadProduct() async {
    setState(() {
      _loadingUnits = true;
      _unitError = false;
    });
    try {
      final product = await widget.loadProduct!();
      if (!mounted) return;
      setState(() {
        _product = product;
        for (final unit in product?.units ?? const <String>[]) {
          if (!_drafts.any((d) => _unitKey(d.unit) == _unitKey(unit))) {
            _drafts.add(_UnitDraft(null, unit));
          }
        }
        final order = product?.units.map(_unitKey).toList() ?? const <String>[];
        _drafts.sort((a, b) {
          final ai = order.indexOf(_unitKey(a.unit));
          final bi = order.indexOf(_unitKey(b.unit));
          return (ai < 0 ? order.length : ai).compareTo(
            bi < 0 ? order.length : bi,
          );
        });
        _loadingUnits = false;
      });
    } catch (_) {
      if (mounted) {
        setState(() {
          _loadingUnits = false;
          _unitError = true;
        });
      }
    }
  }

  void _selectMonth(DateTime month) => setState(() {
    _expiry = month;
    _error = null;
  });

  num? get _mainQuantity {
    if (_product == null) return null;
    num total = 0;
    for (final draft in _drafts) {
      final quantity = num.tryParse(draft.controller.text.trim());
      if (quantity == null || !quantity.isFinite || quantity < 0) return null;
      final value = _product!.toMainUnit(quantity, draft.unit);
      if (value == null) return null;
      total += value;
    }
    return total;
  }

  Future<void> _save() async {
    if (_saving || _loadingUnits) return;
    final changes = <BranchExpiryUnitEdit>[];
    for (final draft in _drafts) {
      final quantity = _expiryOnly
          ? draft.target!.quantity
          : num.tryParse(draft.controller.text.trim());
      if (quantity == null || !quantity.isFinite || quantity < 0) {
        setState(
          () => _error = 'Enter zero or a positive quantity for ${draft.unit}.',
        );
        return;
      }
      if (draft.target == null && quantity == 0) continue;
      final original = draft.target?.expiry;
      final expiry =
          original != null &&
              original.year == _expiry.year &&
              original.month == _expiry.month
          ? original
          : _expiry;
      changes.add((
        target: draft.target,
        unit: draft.unit,
        quantity: quantity,
        expiry: expiry,
      ));
    }
    if (!changes.any((change) => change.quantity > 0)) {
      setState(
        () => _error =
            'Enter a quantity greater than zero in at least one unit. To remove the product, use Delete.',
      );
      return;
    }
    setState(() {
      _saving = true;
      _error = null;
    });
    String? error;
    try {
      error = await widget.onSave(changes);
    } catch (_) {
      error =
          'Could not complete the save. Check the connection and try again.';
    }
    if (!mounted) return;
    if (error == null) {
      Navigator.of(context).pop();
    } else {
      setState(() {
        _saving = false;
        _error = error;
      });
    }
  }

  @override
  void dispose() {
    for (final draft in _drafts) {
      draft.controller.dispose();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final title = switch (widget.field) {
      BranchExpiryEditField.all => 'Edit Near Check entry',
      BranchExpiryEditField.quantity => 'Edit Near Check quantity',
      BranchExpiryEditField.expiry => 'Edit expiry month',
    };
    return PopScope(
      canPop: !_saving,
      child: CallbackShortcuts(
        bindings: {
          const SingleActivator(LogicalKeyboardKey.escape): () {
            if (!_saving) Navigator.of(context).pop();
          },
        },
        child: Focus(
          autofocus: _expiryOnly,
          child: AlertDialog(
            scrollable: true,
            backgroundColor: Colors.white,
            surfaceTintColor: Colors.transparent,
            elevation: 18,
            shadowColor: const Color(0xFF12365A).withValues(alpha: .20),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(24),
              side: const BorderSide(color: Color(0xFFDCEBFA)),
            ),
            titlePadding: const EdgeInsets.fromLTRB(28, 26, 28, 4),
            contentPadding: const EdgeInsets.fromLTRB(28, 14, 28, 8),
            actionsPadding: const EdgeInsets.fromLTRB(20, 8, 24, 22),
            title: Text(
              title,
              style: const TextStyle(
                color: ExpiryStyle.ink,
                fontWeight: FontWeight.w700,
              ),
            ),
            content: SizedBox(
              width: 410,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    widget.entry.itemName,
                    style: const TextStyle(fontWeight: FontWeight.w700),
                  ),
                  const SizedBox(height: 5),
                  Text(
                    '${widget.entry.projectName} · ${DateFormat('MMM yyyy').format(widget.entry.expiry)}',
                    style: const TextStyle(color: ExpiryStyle.muted),
                  ),
                  const SizedBox(height: 18),
                  if (_expiryOnly)
                    BranchExpiryMonthPicker(
                      selected: _expiry,
                      allowedMonths: widget.allowedExpiryMonths,
                      onSelected: _saving ? null : _selectMonth,
                    )
                  else ...[
                    const Text(
                      'Quantities by unit',
                      style: TextStyle(
                        color: ExpiryStyle.ink,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    const SizedBox(height: 6),
                    const Text(
                      'Enter each unit below. Leave unused units at 0.',
                      style: TextStyle(color: ExpiryStyle.muted, fontSize: 12),
                    ),
                    for (final draft in _drafts) ...[
                      const SizedBox(height: 14),
                      _quantityField(draft),
                    ],
                    if (_loadingUnits) ...[
                      const SizedBox(height: 8),
                      const Text('Loading available units…'),
                    ],
                    if (_unitError)
                      TextButton.icon(
                        onPressed: _saving ? null : _loadProduct,
                        icon: const Icon(Icons.refresh, size: 16),
                        label: const Text('Retry loading available units'),
                      ),
                    const SizedBox(height: 8),
                    const Text(
                      'Setting a saved unit to 0 removes that unit entry.',
                      style: TextStyle(color: ExpiryStyle.muted, fontSize: 12),
                    ),
                    if (_drafts.map((d) => _unitKey(d.unit)).toSet().length <
                        _drafts.length) ...[
                      const SizedBox(height: 6),
                      const Text(
                        'Repeated entries stay separate. Each field edits one saved entry.',
                        style: TextStyle(
                          color: ExpiryStyle.muted,
                          fontSize: 12,
                        ),
                      ),
                    ],
                    if (_mainQuantity != null) ...[
                      const SizedBox(height: 14),
                      Container(
                        width: double.infinity,
                        padding: const EdgeInsets.all(12),
                        decoration: BoxDecoration(
                          color: ExpiryStyle.primary.withValues(alpha: .10),
                          borderRadius: BorderRadius.circular(12),
                        ),
                        child: Text(
                          'Total: ${ExpiryStyle.qty(_mainQuantity!)} ${_product!.unit}',
                          key: const ValueKey('expiry-edit-main-total'),
                          style: const TextStyle(
                            color: ExpiryStyle.ink,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                    ],
                    if (widget.field == BranchExpiryEditField.all) ...[
                      const SizedBox(height: 12),
                      OutlinedButton.icon(
                        style: OutlinedButton.styleFrom(
                          foregroundColor: Colors.black,
                          backgroundColor: const Color(0xFFF5FAFF),
                          side: const BorderSide(color: Color(0xFFAFD6F3)),
                          shape: const StadiumBorder(),
                        ),
                        onPressed: _saving
                            ? null
                            : () async {
                                final month = await pickExpiryMonth(
                                  context,
                                  initial: _expiry,
                                  allowedMonths: widget.allowedExpiryMonths,
                                );
                                if (mounted && month != null) {
                                  _selectMonth(month);
                                }
                              },
                        icon: const Icon(Icons.calendar_month_outlined),
                        label: Text(
                          'Expiry month · ${DateFormat('MMM yyyy').format(_expiry)}',
                        ),
                      ),
                    ],
                  ],
                  if (_error != null) ...[
                    const SizedBox(height: 12),
                    Semantics(
                      liveRegion: true,
                      child: Text(
                        _error!,
                        style: TextStyle(
                          color: Theme.of(context).colorScheme.error,
                        ),
                      ),
                    ),
                  ],
                ],
              ),
            ),
            actions: [
              TextButton(
                style: TextButton.styleFrom(foregroundColor: Colors.black),
                onPressed: _saving ? null : () => Navigator.of(context).pop(),
                child: const Text('Cancel'),
              ),
              FilledButton(
                onPressed: _saving || _loadingUnits ? null : _save,
                style: FilledButton.styleFrom(
                  backgroundColor: ExpiryStyle.primary,
                  foregroundColor: Colors.white,
                  disabledForegroundColor: Colors.white.withValues(alpha: .78),
                  disabledBackgroundColor: ExpiryStyle.primary.withValues(
                    alpha: .58,
                  ),
                  padding: const EdgeInsets.symmetric(
                    horizontal: 22,
                    vertical: 13,
                  ),
                  shape: const StadiumBorder(),
                ),
                child: Text(_saving ? 'Saving…' : 'Save changes'),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _quantityField(_UnitDraft draft) {
    final original = draft.target?.id == widget.entry.id;
    final repeated = _drafts
        .where((d) => _unitKey(d.unit) == _unitKey(draft.unit))
        .toList();
    return TextField(
      key: original
          ? const ValueKey('expiry-edit-quantity')
          : ValueKey(
              'expiry-edit-quantity-${_unitKey(draft.unit)}${repeated.length > 1 ? '-${draft.target?.id}' : ''}',
            ),
      controller: draft.controller,
      readOnly: _saving,
      autofocus: original,
      keyboardType: const TextInputType.numberWithOptions(decimal: true),
      decoration: ExpiryStyle.input('0').copyWith(
        labelText: repeated.length > 1
            ? '${draft.unit} · Entry ${repeated.indexOf(draft) + 1}'
            : draft.unit,
        suffixText: draft.unit,
        fillColor: Colors.white,
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: const BorderSide(color: ExpiryStyle.primary, width: 1.6),
        ),
      ),
      onTap: () {
        draft.controller.selection = TextSelection(
          baseOffset: 0,
          extentOffset: draft.controller.text.length,
        );
      },
      onChanged: (_) => setState(() => _error = null),
      onEditingComplete: () {},
      onSubmitted: (_) => _save(),
    );
  }
}
