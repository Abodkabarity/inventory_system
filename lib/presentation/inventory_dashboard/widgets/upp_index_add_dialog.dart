import 'dart:async';

import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../../domain/entities/upp_index.dart';

class UppIndexAddDialog extends StatefulWidget {
  final UppIndexRepository repository;
  final String initialItemCode;

  const UppIndexAddDialog({
    super.key,
    required this.repository,
    this.initialItemCode = '',
  });

  @override
  State<UppIndexAddDialog> createState() => _UppIndexAddDialogState();
}

class _UppIndexAddDialogState extends State<UppIndexAddDialog> {
  final _form = GlobalKey<FormState>();
  late final TextEditingController _item;
  final _drug = TextEditingController();
  Timer? _debounce;
  UppIndexProduct? _product;
  List<UppIndexProduct> _results = const [];
  int _generation = 0;
  bool _lookingUp = false, _saving = false;
  bool _searched = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _item = TextEditingController(text: widget.initialItemCode);
    if (widget.initialItemCode.isNotEmpty) _lookup();
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _item.dispose();
    _drug.dispose();
    super.dispose();
  }

  void _itemChanged(String value) {
    _debounce?.cancel();
    _generation++;
    setState(() {
      _product = null;
      _results = const [];
      _searched = false;
      _error = null;
      _lookingUp = false;
    });
    if (value.trim().isNotEmpty) {
      _debounce = Timer(const Duration(milliseconds: 400), _lookup);
    }
  }

  Future<void> _lookup() async {
    _debounce?.cancel();
    final code = _item.text.trim();
    if (code.isEmpty || _saving) return;
    final generation = ++_generation;
    setState(() {
      _lookingUp = true;
      _product = null;
      _results = const [];
      _error = null;
    });
    try {
      final results = await widget.repository.searchProducts(code);
      if (!mounted || generation != _generation) return;
      setState(() {
        _results = results;
        _searched = true;
      });
      if (results.length == 1 &&
          results.single.itemCode.toLowerCase() == code.toLowerCase()) {
        _select(results.single);
      }
    } catch (error) {
      if (mounted && generation == _generation) {
        setState(
          () => _error = _message(
            error,
            'Could not search the APG catalog. Try again.',
          ),
        );
      }
    } finally {
      if (mounted && generation == _generation) {
        setState(() => _lookingUp = false);
      }
    }
  }

  void _select(UppIndexProduct product) {
    _debounce?.cancel();
    _generation++;
    setState(() {
      _product = product;
      _item.text = product.itemCode;
      _results = const [];
      _searched = false;
      _lookingUp = false;
      _error = null;
    });
  }

  Future<void> _save() async {
    final product = _product;
    if (_saving ||
        _lookingUp ||
        product == null ||
        !_form.currentState!.validate()) {
      return;
    }
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      final created = await widget.repository.addLink(
        product.itemCode,
        _drug.text,
        catalogKey: product.catalogKey,
      );
      if (mounted) Navigator.of(context).pop(created);
    } catch (error) {
      if (mounted) {
        setState(
          () =>
              _error = _message(error, 'Could not save this link. Try again.'),
        );
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: !_saving,
    child: AlertDialog(
      scrollable: true,
      backgroundColor: Colors.white,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(22)),
      title: const Row(
        children: [
          Icon(Icons.add_link_rounded, color: Color(0xFF147D79)),
          SizedBox(width: 12),
          Text('Add Index'),
        ],
      ),
      content: SizedBox(
        width: 490,
        child: Form(
          key: _form,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              const Text(
                'Find an APG item and link its Drug Code.',
                style: TextStyle(color: Color(0xFF64748B)),
              ),
              const SizedBox(height: 24),
              TextFormField(
                key: const ValueKey('upp-item-code-input'),
                controller: _item,
                autofocus: widget.initialItemCode.isEmpty,
                enabled: !_saving,
                onChanged: _itemChanged,
                onFieldSubmitted: (_) => _lookup(),
                textInputAction: TextInputAction.search,
                decoration: InputDecoration(
                  labelText: 'Item Code or Name',
                  hintText: 'Search APG items by code or name',
                  suffixIcon: _lookingUp
                      ? const Padding(
                          padding: EdgeInsets.all(15),
                          child: SizedBox.square(
                            dimension: 18,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          ),
                        )
                      : IconButton(
                          tooltip: 'Find item',
                          onPressed: _saving ? null : _lookup,
                          icon: const Icon(Icons.search_rounded),
                        ),
                ),
              ),
              if (_results.isNotEmpty) ...[
                const SizedBox(height: 10),
                Container(
                  height: (_results.length * 82.0).clamp(82.0, 240.0),
                  clipBehavior: Clip.antiAlias,
                  decoration: BoxDecoration(
                    color: Colors.white,
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(color: const Color(0xFFD9EAE7)),
                  ),
                  child: Material(
                    color: Colors.white,
                    child: ListView.separated(
                      shrinkWrap: true,
                      itemCount: _results.length,
                      separatorBuilder: (_, _) =>
                          const Divider(height: 1, color: Color(0xFFE8EEF1)),
                      itemBuilder: (_, index) {
                        final product = _results[index];
                        return ListTile(
                          key: ValueKey(
                            'upp-candidate-${product.catalogKey ?? product.itemCode}',
                          ),
                          onTap: () => _select(product),
                          contentPadding: const EdgeInsets.symmetric(
                            horizontal: 14,
                            vertical: 3,
                          ),
                          title: Text(
                            product.itemName,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              fontSize: 13,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                          subtitle: Text(
                            product.itemCode,
                            style: const TextStyle(
                              fontSize: 12,
                              color: Color(0xFF64748B),
                            ),
                          ),
                          trailing: product.showBlockBadge
                              ? _BlockBadge(product: product)
                              : const Icon(
                                  Icons.chevron_right_rounded,
                                  size: 19,
                                  color: Color(0xFF147D79),
                                ),
                        );
                      },
                    ),
                  ),
                ),
                if (_results.length >= 30)
                  const Padding(
                    padding: EdgeInsets.only(top: 8),
                    child: Text(
                      'Showing 30 matches. Refine your search for more specific results.',
                      style: TextStyle(fontSize: 11, color: Color(0xFF64748B)),
                    ),
                  ),
              ],
              if (_searched &&
                  _results.isEmpty &&
                  _product == null &&
                  !_lookingUp)
                const Padding(
                  padding: EdgeInsets.only(top: 10),
                  child: Text(
                    'No APG items match this code or name.',
                    style: TextStyle(color: Color(0xFF64748B), fontSize: 12),
                  ),
                ),
              const SizedBox(height: 16),
              Container(
                width: double.infinity,
                padding: const EdgeInsets.all(16),
                decoration: BoxDecoration(
                  color: const Color(0xFFF1F8F7),
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: const Color(0xFFD9EAE7)),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text(
                      'ITEM NAME',
                      style: TextStyle(
                        fontSize: 10,
                        fontWeight: FontWeight.w700,
                        letterSpacing: .7,
                        color: Color(0xFF64748B),
                      ),
                    ),
                    const SizedBox(height: 8),
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Expanded(
                          child: Text(
                            _product?.itemName ??
                                (_lookingUp
                                    ? 'Searching the APG catalog…'
                                    : 'Select an item from the search results'),
                            style: const TextStyle(
                              color: Color(0xFF203448),
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                        if (_product case final product?
                            when product.showBlockBadge) ...[
                          const SizedBox(width: 10),
                          _BlockBadge(product: product),
                        ],
                      ],
                    ),
                    if (_product case final product?
                        when product.drugCodes.isNotEmpty) ...[
                      const SizedBox(height: 16),
                      const Text(
                        'Already linked',
                        style: TextStyle(
                          fontSize: 12,
                          color: Color(0xFF64748B),
                        ),
                      ),
                      const SizedBox(height: 6),
                      Wrap(
                        spacing: 6,
                        runSpacing: 6,
                        children: [
                          for (final code in product.drugCodes)
                            Chip(
                              label: Text(
                                code,
                                style: const TextStyle(fontSize: 11),
                              ),
                              backgroundColor: Colors.white,
                              side: const BorderSide(color: Color(0xFFD9EAE7)),
                              visualDensity: VisualDensity.compact,
                            ),
                        ],
                      ),
                    ],
                  ],
                ),
              ),
              const SizedBox(height: 20),
              TextFormField(
                key: const ValueKey('upp-drug-code-input'),
                controller: _drug,
                enabled: !_saving,
                onChanged: (_) => setState(() {}),
                onFieldSubmitted: (_) => _save(),
                decoration: const InputDecoration(
                  labelText: 'Drug Code',
                  hintText: 'Enter the Drug Code to link',
                  prefixIcon: Icon(Icons.medication_outlined),
                ),
                validator: (value) {
                  final code = value?.trim() ?? '';
                  if (code.isEmpty) return 'Enter a Drug Code.';
                  if (_product?.drugCodes.any(
                        (existing) =>
                            existing.toLowerCase() == code.toLowerCase(),
                      ) ??
                      false) {
                    return 'This Drug Code is already linked to this item.';
                  }
                  return null;
                },
              ),
              if (_error != null) ...[
                const SizedBox(height: 16),
                Text(_error!, style: const TextStyle(color: Color(0xFFB42318))),
              ],
            ],
          ),
        ),
      ),
      actionsPadding: const EdgeInsets.fromLTRB(24, 8, 24, 24),
      actions: [
        TextButton(
          onPressed: _saving ? null : () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
        FilledButton.icon(
          key: const ValueKey('upp-save-link'),
          onPressed:
              _saving ||
                  _lookingUp ||
                  _product == null ||
                  _drug.text.trim().isEmpty
              ? null
              : _save,
          icon: _saving
              ? const SizedBox.square(
                  dimension: 16,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : const Icon(Icons.add_link_rounded, size: 19),
          label: Text(_saving ? 'Saving…' : 'Link Drug Code'),
        ),
      ],
    ),
  );
}

String _message(Object error, String fallback) =>
    error is PostgrestException ? error.message : fallback;

class _BlockBadge extends StatelessWidget {
  final UppIndexProduct product;
  const _BlockBadge({required this.product});

  @override
  Widget build(BuildContext context) => Tooltip(
    message: [
      if (product.isBlocked) 'Blocked in the APG catalog.',
      if (product.duplicateCode)
        'This Item Code appears more than once in the APG catalog.',
    ].join(' '),
    child: Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
      decoration: BoxDecoration(
        color: const Color(0xFFD92D20),
        borderRadius: BorderRadius.circular(7),
      ),
      child: const Text(
        'Block',
        style: TextStyle(
          color: Colors.white,
          fontWeight: FontWeight.w700,
          fontSize: 11,
        ),
      ),
    ),
  );
}
