import 'dart:ui' as ui;
import 'package:flutter/material.dart';
import '../../../core/theme/app_button_colors.dart';
import '../../../domain/entities/upp_tibah_refill.dart';
import '../../widgets/dashboard_theme.dart';
import 'upp_tibah_refill_grid.dart';

const tibahRefillPalette = DashboardPalette(
  header: [Color(0xFF293B22), Color(0xFF536E3D), Color(0xFF23351E)],
  accent: Color(0xFF638543),
  wave: Color(0xFFA1BF75),
  edge: Color(0xFFE0F3C2),
  glow: Color(0xFFB5D789),
  surface: Color(0xFFF7F9F2),
  border: Color(0xFFD8E3CA),
);

Future<T?> showTibahRefillDialog<T>(
  BuildContext context,
  WidgetBuilder builder,
) => showGeneralDialog<T>(
  context: context,
  barrierDismissible: false,
  barrierLabel: 'Tibah Refill',
  barrierColor: const Color(0x99202E20),
  transitionDuration: MediaQuery.disableAnimationsOf(context)
      ? Duration.zero
      : const Duration(milliseconds: 220),
  pageBuilder: (context, _, _) => Theme(
    data: Theme.of(context).copyWith(
      colorScheme: Theme.of(context).colorScheme.copyWith(
        primary: tibahRefillPalette.accent,
        onPrimary: Colors.white,
      ),
      textButtonTheme: const TextButtonThemeData(style: AppButtonColors.plain),
      outlinedButtonTheme: const OutlinedButtonThemeData(
        style: AppButtonColors.plain,
      ),
    ),
    child: BackdropFilter(
      filter: ui.ImageFilter.blur(sigmaX: 3, sigmaY: 3),
      child: Builder(builder: builder),
    ),
  ),
  transitionBuilder: (_, animation, _, child) => FadeTransition(
    opacity: animation,
    child: ScaleTransition(
      scale: Tween(begin: .97, end: 1.0).animate(animation),
      child: child,
    ),
  ),
);

class TibahRefillDialogHeader extends StatelessWidget {
  final String title, subtitle;
  final String? badge;
  const TibahRefillDialogHeader({
    super.key,
    required this.title,
    required this.subtitle,
    this.badge,
  });
  @override
  Widget build(BuildContext context) => DashboardWaveHeader(
    palette: tibahRefillPalette,
    modal: true,
    child: Padding(
      padding: const EdgeInsets.fromLTRB(22, 16, 10, 16),
      child: Row(
        children: [
          const Icon(
            Icons.medication_liquid_outlined,
            color: Colors.white,
            size: 27,
          ),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Wrap(
                  spacing: 12,
                  runSpacing: 8,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    Text(
                      title,
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 20,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                    if (badge != null)
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 9,
                          vertical: 5,
                        ),
                        decoration: BoxDecoration(
                          color: Colors.white.withValues(alpha: .12),
                          borderRadius: BorderRadius.circular(8),
                        ),
                        child: Text(
                          badge!,
                          style: const TextStyle(
                            color: Colors.white,
                            fontSize: 10,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                  ],
                ),
                const SizedBox(height: 5),
                Text(
                  subtitle,
                  style: const TextStyle(
                    color: Color(0xFFE1EDCD),
                    fontSize: 12,
                  ),
                ),
              ],
            ),
          ),
          IconButton(
            tooltip: 'Close',
            onPressed: () => Navigator.of(context).pop(),
            icon: const Icon(Icons.close, color: Colors.white),
          ),
        ],
      ),
    ),
  );
}

const _formulaExplanations = {
  'tibah_sales':
      'Sales Qty for Tibah- Main, mapped from the Drug Code on the invoice through UPP Index.',
  'disbursements':
      'Disbursed Qty for facility PF1016, mapped through UPP Index.',
  'tibah_mrn':
      'Approved + Pending Total Qty received directly at Tibah- Main in company 13.',
  'dvn_from_apg': 'Delivery Note Qty from APG to the Tibah customer.',
  'total_value': 'Unit Cost × (MRN + DVN from APG).',
  'supply_from_apg_pct': 'DVN from APG ÷ MIN(Taibah Sales, Disbursements).',
  'total_pending_supply':
      'ROUNDDOWN(MIN(Taibah Sales, Disbursements) − DVN from APG, 0).',
  'tibah_sales_vs_apg': 'MIN(Taibah Sales, Disbursements) ÷ Total Sales Qty.',
  'actual_pending_qty':
      'MIN(ROUNDDOWN((Fulfillment % − % of Supply From APG) × MIN(Taibah Sales, Disbursements), 0), Total Pending Supply). The inner calculation falls back to 0 on division by zero, as in Excel.',
  'rafed_last_week':
      'RAFED Total Qty where calculation date − MRN date < 10 days. This keeps the workbook’s 10-day rule despite its Last Week label.',
  'shortage_qty': 'MAX(Total Sales Qty − Total MRN Qty, 0).',
  'total_sales_qty':
      'All UPP sales groups, mapped by the Drug Code recorded on the invoice.',
  'total_mrn_qty':
      'Approved + Pending RAFED receipts across APG and Tibah, mapped through UPP Index.',
  'fulfillment_pct':
      'Total MRN Qty ÷ Total Sales Qty. Values above 100% are retained.',
};

Future<void> showTibahRefillDetails(
  BuildContext context,
  TibahRefillRow row,
  String asOf,
) => showTibahRefillDialog(
  context,
  (_) => Dialog(
    backgroundColor: Colors.white,
    clipBehavior: Clip.antiAlias,
    insetPadding: const EdgeInsets.all(18),
    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(22)),
    child: ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 1028, maxHeight: 780),
      child: Column(
        children: [
          TibahRefillDialogHeader(
            title: row.text('item_name'),
            subtitle: row.code,
            badge: row.hasIndex ? 'INDEX LINKED' : 'NO INDEX LINK',
          ),
          Expanded(
            child: DefaultTabController(
              length: 2,
              child: Column(
                children: [
                  const ColoredBox(
                    color: Color(0xFFF0F4E9),
                    child: TabBar(
                      labelColor: Color(0xFF49682F),
                      unselectedLabelColor: Color(0xFF718163),
                      tabs: [
                        Tab(text: 'Calculations'),
                        Tab(text: 'Product & Drug Codes'),
                      ],
                    ),
                  ),
                  Expanded(
                    child: TabBarView(
                      children: [
                        ListView(
                          padding: const EdgeInsets.all(20),
                          children: [
                            Text(
                              'Calculated as of $asOf',
                              style: const TextStyle(
                                fontSize: 12,
                                color: Color(0xFF718163),
                              ),
                            ),
                            const SizedBox(height: 14),
                            for (final field in tibahRefillFields.where(
                              (f) => _formulaExplanations.containsKey(f.key),
                            ))
                              Container(
                                margin: const EdgeInsets.only(bottom: 10),
                                padding: const EdgeInsets.all(14),
                                decoration: BoxDecoration(
                                  color:
                                      field.key.startsWith('actual_pending_qty')
                                      ? const Color(0xFFEDF4E4)
                                      : const Color(0xFFFAFBF8),
                                  border: Border.all(
                                    color: tibahRefillPalette.border,
                                  ),
                                  borderRadius: BorderRadius.circular(12),
                                ),
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Row(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      children: [
                                        Expanded(
                                          child: Text(
                                            field.label,
                                            style: const TextStyle(
                                              fontWeight: FontWeight.w700,
                                              fontSize: 13,
                                              color: Color(0xFF3B542D),
                                            ),
                                          ),
                                        ),
                                        const SizedBox(width: 12),
                                        SelectableText(
                                          displayTibahRefillValue(row, field),
                                          style: const TextStyle(
                                            fontWeight: FontWeight.w800,
                                            fontSize: 16,
                                            color: Color(0xFF49682F),
                                          ),
                                        ),
                                      ],
                                    ),
                                    const SizedBox(height: 7),
                                    Text(
                                      row.problem(field.key) ??
                                          _formulaExplanations[field.key]!,
                                      style: const TextStyle(
                                        color: Color(0xFF718163),
                                        fontSize: 12,
                                        height: 1.55,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            const Text(
                              'ROUNDDOWN truncates toward zero. Negative results are retained; filters do not change the underlying source period.',
                              style: TextStyle(
                                fontSize: 12,
                                color: Color(0xFF718163),
                                height: 1.5,
                              ),
                            ),
                          ],
                        ),
                        ListView(
                          padding: const EdgeInsets.all(22),
                          children: [
                            for (final field in tibahRefillFields.where(
                              (f) => f.kind == RefillFieldKind.text,
                            ))
                              Padding(
                                padding: const EdgeInsets.only(bottom: 15),
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      field.label,
                                      style: const TextStyle(
                                        fontSize: 11,
                                        color: Color(0xFF819173),
                                      ),
                                    ),
                                    const SizedBox(height: 4),
                                    SelectableText(
                                      row.text(field.key).isEmpty
                                          ? '—'
                                          : row.text(field.key),
                                      style: const TextStyle(
                                        fontSize: 13,
                                        color: Color(0xFF344633),
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            const Divider(),
                            Text(
                              'Current HAAD Code: ${row.text('current_drug_code')}',
                              style: const TextStyle(fontSize: 12),
                            ),
                            const SizedBox(height: 12),
                            const Text(
                              'Drug Codes in UPP Index',
                              style: TextStyle(
                                fontWeight: FontWeight.w700,
                                fontSize: 13,
                              ),
                            ),
                            const SizedBox(height: 10),
                            Wrap(
                              spacing: 7,
                              runSpacing: 7,
                              children: [
                                for (final code
                                    in (row.values['index_drug_codes']
                                            as List? ??
                                        []))
                                  Chip(
                                    label: SelectableText(
                                      '$code',
                                      style: const TextStyle(fontSize: 12),
                                    ),
                                    backgroundColor: const Color(0xFFF0F4E9),
                                    side: BorderSide(
                                      color: tibahRefillPalette.border,
                                    ),
                                  ),
                              ],
                            ),
                            if (row.notes.isNotEmpty) ...[
                              const SizedBox(height: 16),
                              for (final note in row.notes)
                                Padding(
                                  padding: const EdgeInsets.only(bottom: 8),
                                  child: Text(
                                    note,
                                    style: const TextStyle(
                                      fontSize: 12,
                                      color: Color(0xFF997432),
                                      height: 1.5,
                                    ),
                                  ),
                                ),
                            ],
                          ],
                        ),
                      ],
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

Future<void> showTibahRefillSources(
  BuildContext context,
  TibahRefillRegister register,
) => showTibahRefillDialog(
  context,
  (_) => Dialog(
    backgroundColor: Colors.white,
    clipBehavior: Clip.antiAlias,
    insetPadding: const EdgeInsets.all(18),
    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(22)),
    child: ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 850, maxHeight: 750),
      child: Column(
        children: [
          TibahRefillDialogHeader(
            title: 'Sources & calculation rules',
            subtitle: 'Prepared ${register.generation['built_at']}',
            badge: 'APPROVED + PENDING',
          ),
          Expanded(
            child: ListView(
              padding: const EdgeInsets.all(22),
              children: [
                const Text(
                  'The page includes only unblocked products from item_report_apg. Sources are aggregated once into a complete prepared snapshot.',
                  style: TextStyle(
                    fontSize: 13,
                    color: Color(0xFF344633),
                    height: 1.6,
                  ),
                ),
                const SizedBox(height: 18),
                for (final source in [
                  ('UPP Sales', 'sales_rows', 'sales_from', 'sales_through'),
                  ('MRN', 'mrn_rows', 'mrn_from', 'mrn_through'),
                  ('APG Delivery Notes', 'dvn_rows', 'dvn_from', 'dvn_through'),
                ])
                  Container(
                    margin: const EdgeInsets.only(bottom: 10),
                    padding: const EdgeInsets.all(15),
                    decoration: BoxDecoration(
                      color: const Color(0xFFF7F9F2),
                      border: Border.all(color: tibahRefillPalette.border),
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          source.$1,
                          style: const TextStyle(fontWeight: FontWeight.w700),
                        ),
                        const SizedBox(height: 6),
                        Text(
                          '${register.sources[source.$2] ?? 0} rows · ${register.sources[source.$3] ?? '—'} to ${register.sources[source.$4] ?? '—'}',
                          style: const TextStyle(
                            fontSize: 12,
                            color: Color(0xFF718163),
                          ),
                        ),
                      ],
                    ),
                  ),
                Text(
                  'Tibah MRN: ${register.sources['tibah_mrn_rows']} rows. All sources include ${register.sources['pending_mrn_rows']} Pending MRN rows.',
                  style: const TextStyle(fontSize: 12, height: 1.6),
                ),
                const SizedBox(height: 10),
                Text(
                  'DOH release: ${register.sources['doh_release_date']} · effective: ${register.sources['doh_effective_date']}',
                  style: const TextStyle(fontSize: 12),
                ),
                const SizedBox(height: 18),
                for (final rule in [
                  'Unmapped source lines: Sales ${register.sources['unmapped_sales_rows'] ?? 0}, RAFED MRN ${register.sources['unmapped_mrn_rows'] ?? 0}, PF1016 disbursements ${register.sources['unmapped_disbursement_rows'] ?? 0}. These lines have no UPP Index match and do not enter mapped totals.',
                  'Drug codes linked to multiple products: ${register.sources['ambiguous_index_drugs'] ?? 0}. Mapping follows the first Index row, matching Excel lookup order.',
                  'Taibah Sales uses invoice Activity Code mapped through UPP Index, not the current catalog HAAD Code.',
                  'Disbursements uses facility PF1016. MRN Qty uses Total Qty, not Received Qty.',
                  'Total MRN Qty includes RAFED receipts from both APG and Tibah. Direct Tibah MRN enters Total Value; pending supply subtracts DVN from APG.',
                  'Total Value uses Unit Cost (reference_metric), not Retail.',
                  'The Last Week column uses the original 10-day TODAY rule, with no future-date lower bound. Today is calculated in Dubai.',
                  'The workbook’s Cut Off Date does not limit these total columns. Reload recalculates from all currently loaded source reports.',
                  'Ratios with a zero denominator display —; CSV keeps #DIV/0! as in Excel. Actual Pending Qty keeps the workbook’s inner IFERROR fallback.',
                  'Negative pending Qty and fulfillment above 100% remain unchanged. Blank DOH flags mean no current catalog HAAD match.',
                  'CSV ratios are stored as decimal ratios (0.5 = 50%). Raw Qty/values retain exact decimal precision.',
                ])
                  Padding(
                    padding: const EdgeInsets.only(bottom: 13),
                    child: Text(
                      rule,
                      style: const TextStyle(
                        fontSize: 12,
                        color: Color(0xFF718163),
                        height: 1.6,
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ],
      ),
    ),
  ),
);
