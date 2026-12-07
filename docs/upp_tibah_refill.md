# UPP Tibah Refill

Local Inventory workspace under **UPP Analysis → UPP Tibah Refill**. No frontend
publication, push or deployment is part of this change. The additive Supabase
calculation cache/RPCs are installed on the existing project.

## Product population and sources

- Include only unblocked `item_report_apg` products, as explicitly requested.
  The initial complete generation has 12,688 unique product codes.
- Show 24 columns in the workbook's relative order. On 26 November the user
  removed Total Pending Supply 2 and Actual Pending Qty 2 from the table,
  detail fields, filters and CSV. Original backend calculations are retained.
  Extraction and mapping rules are in `upp_tibah_refill_formula_audit.md`.
- Sales use invoice Activity Code mapped through `upp index doh`. Multiple Drug
  Codes can contribute to one product without multiplying source Qty. MRN uses
  the workbook's original two-step, first-match Index mapping.
- Tibah sales are company 13 / `Tibah- Main`. Disbursements are facility PF1016.
  APG delivery notes are company 3 / customer 1425. Direct Tibah MRN and RAFED
  MRN use Total Qty and include **Approved and Pending**.
- Current HAAD Code supplies DOH flags; historical Index links supply quantities.
  Unit Cost is `reference_metric`, never Retail. Null cost remains unavailable.
- The Last Week column deliberately preserves `TODAY()-MRN.Date < 10`, including
  the original lack of a future-date lower bound. Today is the Dubai date.
- No extra cutoff filter is imposed on the workbook's total columns. Source
  periods and report row counts are visible in **Sources & calculation rules**.

The initial source reports contain 1,063,998 sales lines through 16 November 2026,
231,294 Approved/Pending MRN lines through 19 November, 25,084 delivery-note lines
through 16 November and 1,683 PF1016 disbursement lines. The calculation date is
distinct from the last date available in each report. Reload reads the currently
loaded tables; it does not fetch new ERP reports.

There are 1,625 sales lines, 48 RAFED MRN lines and 10 PF1016 disbursement lines
without an Index match. They are excluded from mapped totals, following Excel's
SUMIFS behavior for unmatched helper lookups. A visible warning and source-by-source
breakdown explain the exclusions. Products without Index/DOH/cost can be filtered.

## Calculations and precision

Preserve the original `MIN`, `IFERROR`, negative pending Qty and fulfillment above
100%. Only the two Actual Pending Qty formulas use the original IFERROR fallback.
Other ratios with a zero denominator remain unavailable, rather than becoming 0.

In particular, K/M retain the workbook's expression order and Excel-style binary
arithmetic converted to 15 significant digits before ROUNDDOWN. PostgreSQL's
`double precision → numeric → trunc` reproduces this boundary behavior. Using
finite-scale numeric division directly or simplifying the expression algebraically
can change an integer pending result by 1. Source Qty, valuation and exported
decimals otherwise remain numeric strings, and card totals use exact BigInt sums.

The original workbook's four Item Code inputs are blank, so saved sheet results
cannot be claimed as completed product examples. Verification instead injects
the real, independently reconciled source inputs into an unsaved, isolated Excel
workbook and applies the extracted formulas. The supplied workbook is never saved.

## Interface and export

Olive gradient/wave header, pastel interactive cards, shared reduced-motion/hover
behavior, responsive filters and Excel-style column filters/sorting/resizing.
Product code/name, current and historical Drug Code, barcode and supplier are
searchable. The per-product information button opens calculation explanations,
inputs, metadata and every linked Drug Code.

Table headers use continuous full-cell color bands, including native sort/filter
controls: slate identifiers, blue sales, teal receipts, amber pending supply,
indigo ratios, rose shortages, berry DOH flags and purple catalog attributes.
Bands track horizontal scroll, frozen columns, resizing and text direction.
Labels/icons stay white with readable contrast. Cards show products, net Actual
Pending Qty, the number of products with positive pending Qty and UPP activity.

The cards and export use the same searched, filtered and sorted rows, including
native column filters. Positive-pending views are optional; negative results remain
in the default register and net totals. Export includes all 24 visible columns and exact
raw values, retains `#DIV/0!` for undefined ratios and uses decimal ratios
(`0.5 = 50%`). It is a CSV download, without a second data-writing/import workflow.
Dark action buttons use white text/icons; transparent/white controls use black.

## Backend isolation and loading

`upp_tibah_refill_private` holds generations, calculated rows and the active pointer.
One SQL statement reads a consistent snapshot of all source aggregates. Only a
complete generation is activated. A transaction lock prevents competing builders;
old complete generations remain readable for a day while clients finish loading.

Every prepare/read call checks the current active Inventory account server-side.
Clients cannot read the private tables directly. RLS is enabled as additional
protection; public wrappers use SECURITY INVOKER and the guarded internal
dispatcher uses a fixed search path. Anonymous execution is revoked. No original
source table, policy, job, Overview function or role configuration is changed.

`prepare_upp_tibah_refill` has an isolated 30-second function timeout, with observed
preparation around 7.5 seconds. Normal page reads retain the existing 8-second
role timeout. Refresh builds only this cache, and retains the prior visible result
if a request fails. A recent complete generation can be reused for 60 seconds;
Reload forces a fresh generation and updates the Dubai calculation date.

Bulk reads use the shared `DataBatchConfig.batchSize = 4000`; the existing RPC
accepts this request size. The former separate 5000-row client default was removed.
The client pins generation/count, uses an ordered item-code cursor and rejects
duplicate, incomplete or changed results before replacing the visible register.

## Verification

- `test/upp_tibah_refill_test.dart`: seven tests covering the 24-column contract,
  removed fields, header color groups/contrast, exact totals/CSV, null ratios,
  negative Qty, pinned shared 4000-row reads, duplicate and
  incomplete responses, search/column filters/export consistency, failed refresh,
  details, desktop/mobile layout and button contrast.
- Targeted Dart analysis passes, and `flutter build web --debug` succeeds.
- The grouped-header update was checked at 1440 px and 430 px, including
  horizontal scroll to pending and catalog columns. Live guarded 4000-row reads
  returned 4000 + 4000 + 4000 + 694 rows; each query completed within 0.33 seconds
  under the existing 8-second server timeout.
- `tools/verify_tibah_refill_math.py`: 135 synthetic native-Excel comparisons.
- `tools/verify_tibah_refill_excel_rows.py`: all prepared inputs are calculated in
  an isolated unsaved Excel workbook. Saved validation inputs/results stay in the
  excluded `local_development/upp_tibah_refill` directory.
- `tools/verify_upp_tibah_refill.py`: independently grouped raw sources, catalog
  flags, all calculated cells, native Excel results, authenticated paging, denied
  identities, expired-generation/limit errors and unchanged source totals.
- Live reconciliation passed for all 12,688 products and 114,192 calculated
  cells, including native Excel comparisons (exact integer rounding; floating
  valuation/ratio differences within 1e-8). The 135 synthetic SQL outputs and
  216 additional direct Excel evaluations also passed.
- Authenticated reads returned 5,000 + 5,000 + 2,688 unique product codes from
  the same generation. Eight authorization/grant/error checks passed. The
  prepared source counts and Qty totals remained unchanged. Mapped pending
  RAFED receipts include 353 Qty across the original source population; direct
  Tibah MRN includes all 901 Qty from the completed backfill.
- Supabase security advisors report no issue mentioning this feature's objects.

No branch labels appear in the register/export. Existing branch identities are
used only as raw calculation filters; no group-71 display transformation is needed.
