import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';
import 'package:crypto/crypto.dart';
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import '../../../core/config/all_branches_trial_config.dart';
import '../../../core/utils/stock_excel_export.dart';

const _navy = Color(0xff1b3555);
const _teal = Color(0xff087471);
final _qty = NumberFormat('#,##0.##');
String _number(dynamic n) => n is num ? _qty.format(n) : '—';
String _pct(dynamic n) => n is num ? '${(100 * n).toStringAsFixed(1)}%' : '—';

Color _rankColor(String rank) => switch (rank) {
  'A' => _teal,
  'B' => const Color(0xff3557b7),
  'C' => const Color(0xffac345a),
  'N' => const Color(0xff955414),
  'M' => const Color(0xffa34418),
  'T' => const Color(0xff7342b0),
  'S' => const Color(0xff1f6390),
  _ => _navy,
};

Widget _rankBadge(String rank, {String? count}) {
  final color = _rankColor(rank);
  final label = rank == 'REVIEW' ? 'Review' : rank;
  return Container(
    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
    decoration: BoxDecoration(
      color: color.withValues(alpha: .075),
      border: Border.all(color: color.withValues(alpha: .24)),
      borderRadius: BorderRadius.circular(10),
    ),
    child: Text(
      count == null ? label : '$label    $count',
      style: TextStyle(color: color, fontWeight: FontWeight.w700, fontSize: 15),
    ),
  );
}

class OnlineMasterTrialPage extends StatefulWidget {
  const OnlineMasterTrialPage({super.key, this.client, this.saveFile});
  final SupabaseClient? client;
  final Future<void> Function(Uint8List, String)? saveFile;
  @override
  State<OnlineMasterTrialPage> createState() => _OnlineMasterTrialPageState();
}

class _OnlineMasterTrialPageState extends State<OnlineMasterTrialPage> {
  Map<String, dynamic>? _state;
  List<dynamic> _rows = [];
  int _page = 0, _request = 0;
  int? _download;
  bool _busy = true, _more = false;
  String _search = '', _error = '';
  Timer? _timer;
  late final _client = widget.client ?? Supabase.instance.client;
  late final _user = _client.auth.currentUser?.id;

  void _check() {
    if (!mounted ||
        !AllBranchesTrialConfig.canAccess(_user) ||
        _client.auth.currentUser?.id != _user) {
      throw StateError('Sign in with your Inventory account.');
    }
  }

  Future<dynamic> _read(
    String action, {
    String generation = '',
    int offset = 0,
    String search = '',
  }) async {
    _check();
    final value = await _client.rpc(
      'get_local_online_master_trial',
      params: {
        'p_action': action,
        'p_generation': generation,
        'p_offset': offset,
        'p_search': search,
      },
    );
    _check();
    return value;
  }

  @override
  void initState() {
    super.initState();
    _load(refresh: true);
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  Future<void> _load({bool refresh = false, int page = 0}) async {
    final request = ++_request;
    setState(() {
      _busy = true;
      _error = '';
    });
    try {
      final state = refresh || _state == null
          ? Map<String, dynamic>.from(await _read('state') as Map)
          : _state!;
      final rows =
          await _read(
                'products',
                generation: state['generation'],
                offset: page * 40,
                search: _search,
              )
              as List;
      if (mounted && request == _request) {
        setState(() {
          _state = state;
          _more = rows.length > 40;
          _rows = rows.take(40).toList();
          _page = page;
          _busy = false;
        });
      }
    } catch (e) {
      if (mounted && request == _request) {
        setState(() {
          _busy = false;
          _error = 'Could not load the trial. Reload to try again.';
        });
      }
    }
  }

  Future<void> _export() async {
    if (_download != null) return;
    final state = _state!;
    setState(() => _download = 0);
    try {
      final total = state['bytes'] as int, hash = state['generation'] as String;
      const chunk = 262144;
      final bytes = BytesBuilder(copy: false);
      for (var offset = 0; offset < total; offset += chunk * 3) {
        final offsets = [
          for (var i = offset; i < offset + chunk * 3 && i < total; i += chunk)
            i,
        ];
        final parts = await Future.wait([
          for (final i in offsets) _read('file', generation: hash, offset: i),
        ]);
        for (final part in parts) {
          bytes.add(
            base64.decode((part as String).replaceAll(RegExp(r'\s'), '')),
          );
        }
        if (mounted) {
          setState(() => _download = (bytes.length * 100 / total).round());
        }
      }
      final file = bytes.takeBytes();
      if (file.length != total || sha256.convert(file).toString() != hash) {
        throw StateError('Incomplete workbook');
      }
      _check();
      await (widget.saveFile ?? saveStockExcelBytes)(
        file,
        'Online Master ${state['sales_end']}.xlsx',
      );
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Export failed. Reload and try again.')),
        );
      }
    } finally {
      if (mounted) setState(() => _download = null);
    }
  }

  void _details(dynamic row) => showDialog<void>(
    context: context,
    builder: (context) => AlertDialog(
      backgroundColor: Colors.white,
      surfaceTintColor: Colors.transparent,
      title: Text(
        '${row['name']}',
        style: const TextStyle(color: _navy, fontWeight: FontWeight.bold),
      ),
      content: SizedBox(
        width: 925,
        child: SingleChildScrollView(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                '${row['code']}   ·   Rank ${row['rank']}',
                style: const TextStyle(
                  color: _teal,
                  fontWeight: FontWeight.bold,
                ),
              ),
              const SizedBox(height: 8),
              Text('${row['reason']}'),
              const SizedBox(height: 10),
              const Text(
                'No online sales in 90 days? New products need at least 1 Qty. Older products need a review before restocking.',
              ),
              const Divider(height: 28),
              SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: DataTable(
                  columnSpacing: 20,
                  columns: [
                    for (final h in [
                      'Branch',
                      'Type',
                      'Stock',
                      'Status',
                      'Required Qty',
                      'Send Qty',
                      'Restock?',
                    ])
                      DataColumn(label: Text(h)),
                  ],
                  rows: [
                    for (final b in row['branches'])
                      DataRow(
                        cells: [
                          for (final v in [...b, if (b.length == 6) '—'])
                            DataCell(
                              Text(v is num ? _number(v) : '${v ?? '—'}'),
                            ),
                        ],
                      ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Close', style: TextStyle(color: Colors.black)),
        ),
      ],
    ),
  );

  void _availability() => showDialog<void>(
    context: context,
    builder: (context) => AlertDialog(
      backgroundColor: Colors.white,
      surfaceTintColor: Colors.transparent,
      title: const Text('Stock for 21 days'),
      content: SingleChildScrollView(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            const Text(
              'Share of products in each rank with enough stock. Goals: A 95%, B 30%, C 5% in regular branches or 10% in hubs, S 100%.',
            ),
            SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: DataTable(
                columns: [
                  for (final h in ['Online branch', 'Type', 'A', 'B', 'C', 'S'])
                    DataColumn(label: Text(h)),
                ],
                rows: [
                  for (final b in _state!['availability'])
                    DataRow(
                      cells: [
                        DataCell(Text('${b['name']}')),
                        DataCell(Text('${b['type'] ?? 'Not assigned'}')),
                        for (final k in ['A', 'B', 'C', 'S'])
                          DataCell(Text(_pct(b['values'][k]))),
                      ],
                    ),
                ],
              ),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Close', style: TextStyle(color: Colors.black)),
        ),
      ],
    ),
  );

  @override
  Widget build(BuildContext context) {
    final s = _state;
    if (_error.isNotEmpty) {
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(_error),
            TextButton(
              onPressed: () => _load(refresh: true),
              child: const Text(
                'Reload',
                style: TextStyle(color: Colors.black),
              ),
            ),
          ],
        ),
      );
    }
    if (s == null) return const Center(child: CircularProgressIndicator());
    return ColoredBox(
      color: const Color(0xfff1f5f9),
      child: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Container(
            padding: const EdgeInsets.all(20),
            decoration: BoxDecoration(
              gradient: const LinearGradient(
                colors: [_navy, Color(0xff155f6d)],
              ),
              borderRadius: BorderRadius.circular(16),
            ),
            child: Wrap(
              alignment: WrapAlignment.spaceBetween,
              crossAxisAlignment: WrapCrossAlignment.center,
              runSpacing: 12,
              children: [
                Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text(
                      'Online Master',
                      style: TextStyle(
                        fontSize: 24,
                        fontWeight: FontWeight.w700,
                        color: Colors.white,
                      ),
                    ),
                    Text(
                      'Sales through ${s['sales_end']}  ·  Stock as of ${s['stock_day']}',
                      style: const TextStyle(color: Colors.white, fontSize: 15),
                    ),
                  ],
                ),
                FilledButton.icon(
                  onPressed: _download == null ? _export : null,
                  style: FilledButton.styleFrom(
                    backgroundColor: Colors.white,
                    foregroundColor: Colors.black,
                    disabledBackgroundColor: Colors.white,
                    disabledForegroundColor: Colors.black,
                  ),
                  icon: const Icon(Icons.file_download_outlined),
                  label: Text(
                    _download == null
                        ? 'Export Excel'
                        : 'Downloading $_download%',
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 12),
          Card(
            color: Colors.white,
            surfaceTintColor: Colors.transparent,
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(
                    '${_number(s['products'])} products  ·  ${s['branches']} online branches',
                    style: const TextStyle(
                      color: _navy,
                      fontSize: 19,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                  const SizedBox(height: 6),
                  const Text(
                    'Excel includes Product Level and Branch Level. Stock needs use 90 days of online sales.',
                  ),
                  const SizedBox(height: 12),
                  Wrap(
                    spacing: 8,
                    runSpacing: 6,
                    children: [
                      for (final k in [
                        'A',
                        'B',
                        'C',
                        'N',
                        'M',
                        'T',
                        'S',
                        'REVIEW',
                      ])
                        _rankBadge(k, count: _number(s['counts'][k] ?? 0)),
                    ],
                  ),
                  const Divider(height: 26),
                  Wrap(
                    spacing: 12,
                    runSpacing: 8,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      SizedBox(
                        width: 260,
                        child: TextField(
                          decoration: const InputDecoration(
                            isDense: true,
                            border: OutlineInputBorder(),
                            prefixIcon: Icon(Icons.search),
                            labelText: 'Find a product',
                          ),
                          onChanged: (v) {
                            _search = v.trim();
                            _request++;
                            _timer?.cancel();
                            _timer = Timer(
                              const Duration(milliseconds: 300),
                              () => _load(),
                            );
                          },
                        ),
                      ),
                      OutlinedButton.icon(
                        onPressed: _availability,
                        icon: const Icon(Icons.storefront_outlined),
                        label: const Text('Branch availability'),
                        style: OutlinedButton.styleFrom(
                          foregroundColor: Colors.black,
                        ),
                      ),
                      IconButton(
                        tooltip: 'Reload trial',
                        onPressed: _busy || _download != null
                            ? null
                            : () => _load(refresh: true),
                        icon: const Icon(Icons.refresh),
                      ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  if (_busy)
                    const LinearProgressIndicator()
                  else if (_rows.isEmpty)
                    const Padding(
                      padding: EdgeInsets.all(16),
                      child: Text('No products found.'),
                    )
                  else
                    SingleChildScrollView(
                      scrollDirection: Axis.horizontal,
                      child: DataTable(
                        showCheckboxColumn: false,
                        dataRowMaxHeight: 92,
                        dataRowMinHeight: 60,
                        border: const TableBorder.symmetric(
                          inside: BorderSide(color: Color(0xffdfe8f1)),
                        ),
                        columnSpacing: 22,
                        headingRowColor: const WidgetStatePropertyAll(
                          Color(0xffecf2f8),
                        ),
                        columns: [
                          for (final h in [
                            'Product',
                            'Online rank',
                            'Group rank',
                            'Final rank',
                            'In stock',
                            'Enough for 21 days',
                            'Send Qty',
                          ])
                            DataColumn(label: Text(h)),
                        ],
                        rows: [
                          for (final r in _rows)
                            DataRow(
                              onSelectChanged: (_) => _details(r),
                              cells: [
                                DataCell(
                                  SizedBox(
                                    width: 280,
                                    child: Column(
                                      mainAxisAlignment:
                                          MainAxisAlignment.center,
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      children: [
                                        Text(
                                          '${r['name']}',
                                          overflow: TextOverflow.ellipsis,
                                          style: const TextStyle(
                                            fontWeight: FontWeight.w600,
                                          ),
                                        ),
                                        Text('${r['code']}'),
                                      ],
                                    ),
                                  ),
                                ),
                                for (final k in ['online', 'group'])
                                  DataCell(Center(child: Text('${r[k]}'))),
                                DataCell(
                                  Center(child: _rankBadge('${r['rank']}')),
                                ),
                                DataCell(
                                  Center(child: Text(_pct(r['physical']))),
                                ),
                                DataCell(
                                  Center(child: Text(_pct(r['sufficient']))),
                                ),
                                DataCell(
                                  Center(child: Text(_number(r['send']))),
                                ),
                              ],
                            ),
                        ],
                      ),
                    ),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.end,
                    children: [
                      IconButton(
                        tooltip: 'Previous page',
                        onPressed: _page > 0 && !_busy
                            ? () => _load(page: _page - 1)
                            : null,
                        icon: const Icon(Icons.chevron_left),
                      ),
                      Text('Page ${_page + 1}'),
                      IconButton(
                        tooltip: 'Next page',
                        onPressed: _more && !_busy
                            ? () => _load(page: _page + 1)
                            : null,
                        icon: const Icon(Icons.chevron_right),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}
