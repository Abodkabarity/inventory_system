# UPP Tibah Refill — source formula audit

Read-only inspection of `Cut off 03.11.2026 UPP Replenishment.xlsb`, local Documents
copy, on 2026-11-25. The original file is 146,939,674 bytes and was not modified.
An isolated, hidden Excel instance opened the exact local path read-only with
manual calculation, events/macros disabled and link updates disabled. It closed
without saving. The user's existing Excel instance was left open and unchanged.

The workbook has 13 sheets. Tibah Refill uses A1:Z5: one header row and four formula
rows, with Item Code blank in A2:A5. UPP Analysis also has blank item-code inputs.
Consequently the saved Refill results contain lookup/division errors rather than
usable completed product examples. Those zeros/errors are not validation cases.

## Direct fields and formulas

All formulas below come from row 2 of Tibah Refill. Copied rows have the same
relative R1C1 patterns. Preserve Excel's `ROUNDDOWN(...,0)` as truncation toward
zero, not FLOOR, and preserve MIN bounds and negative results. Do not replace
arbitrary failures with zero; only K/M have the explicit IFERROR fallback.

| Column | Name | Meaning / exact equivalent |
| --- | --- | --- |
| A | Item Code | Product selection/input; currently blank |
| B | Item Name | Exact VLOOKUP in Item Report A:E, column 5 |
| C | Taibah Sales | SUMIFS UPP Sales Report V by mapped item C and branch H = `Tibah- Main` |
| D | Disbursements | SUMIFS DOH Data C by facility A = `PF1016` and mapped item D |
| E | MRN | SUMIFS MRN P (Total QTY) by mapped item C and warehouse O = `Tibah- Main` |
| F | DVN from APG | SUMIF DVN to Tibah G (Item Code), summing L (QTY) |
| G | Total Value | Item Report Unit Cost (column P/16) × (E + F) |
| H | % of Supply From APG | `F / MIN(C,D)` |
| I | Total Pending Supply | `ROUNDDOWN(MIN(C,D)-F,0)` |
| J | Tibah Sales Vs APG | `MIN(C,D)/P` |
| K | Actual Pending Qty | `MIN(IFERROR(ROUNDDOWN((R-H)*MIN(C,D),0),0),I)` |
| L | Total Pending Supply 2 | `ROUNDDOWN(C-F,0)` |
| M | Actual Pending Qty 2 | `MIN(IFERROR(ROUNDDOWN((R-F/C)*C,0),0),L)` |
| N | Qty from Rafed Last Week | SUMIFS MRN F (derived helper) by mapped Item Code C |
| O | Shortage Qty | XLOOKUP UPP Analysis A → S; default 0 if item not found |
| P | Total Sales Qty | XLOOKUP UPP Analysis A → Y; default 0 if item not found |
| Q | Total MRN Qty | XLOOKUP UPP Analysis A → AE; default 0 if item not found |
| R | Fulfillment % | `Q/P` |
| S | UPP Scope | First exact XLOOKUP of Item Code in DOH List Record A → V |
| T | Included in Thiqa | First exact XLOOKUP of Item Code in DOH List Record A → W |
| U | Included In Basic | First exact XLOOKUP of Item Code in DOH List Record A → X |
| V | Category | Item Report column BC/55 |
| W | Sub_Cat | Item Report column BE/57 |
| X | Supplier | Item Report column BG/59 |
| Y | Item Barcode | Item Report column C/3 |
| Z | Store Classification | Item Report column CS/97 |

## Upstream helpers that change interpretation

- UPP Sales Report C maps **Activity Code on the invoice** (U) through Index DOH
  Vs Proactive Code A:B. It does not simply trust raw Item Code (R) or current
  HAAD Code (T). Unknown invoice drug codes produce a lookup error in Excel.
- DOH Data D/Q/X maps the respective raw drug codes through the same Index. The
  database Index currently has 5,162 unique drug codes and 4,929 product codes.
  Multiple drug codes can aggregate into one product; do not multiply line Qty
  by joining a nonunique product-to-drug list in the wrong direction.
- MRN B maps the original ERP Item Code U to the first Index drug code. MRN C
  maps that drug code back to its Index Item Code. Unmapped MRNs become blank and
  do not count toward a selected mapped product.
- MRN E is `IF(LEFT(Vendor,5)="rafed",Total QTY,"")`. Excel text comparison here
  is case-insensitive. It uses Total QTY, not Received Quantity, and the formula
  contains no Status condition.
- MRN F is `IF(AND(LEFT(Vendor,5)="rafed",(TODAY()-MRN.Date)<10),Total QTY,"")`.
  Despite its label, this is **10 days**, strictly `<10`, relative to TODAY(), not
  a seven-day window or Cut Off Date. There is no lower bound excluding future
  dates in the original formula. Do not silently change these boundaries.
- UPP Analysis Y is total V Qty from all groups in UPP Sales Report for the
  mapped product. AE is all MRN E Qty for the mapped product. S is
  `IF(Y>AE,Y-AE,0)`. Therefore O/P/Q can be calculated directly from the same
  underlying source aggregates; reproducing an empty intermediate sheet would
  incorrectly produce zeros.
- UPP Analysis B2 is Cut Off Date, saved as 2026-11-03, and B3 is B2−7. Those
  settings feed other cutoff columns, but the Refill O/P/Q lookups use the
  **total** columns S/Y/AE, not the cutoff-specific ones. C/D/E/F are also not
  date-limited by their Refill formulas.
- DOH List Record A maps its Drug Code C through **Item Report current HAAD Code
  AS**, not through the historical Index. S/T/U therefore follow current catalog
  HAAD identity and first-match Excel lookup order. Do not aggregate flags across
  all historical drug links without an explicit user decision.
- E (Taibah MRN) enters G's value but is not subtracted by I/L pending formulas.
  Pending formulas use DVN F. R can exceed 100%; the source has no percentage cap.

## Database mapping verified so far

| Workbook source | Database |
| --- | --- |
| Index DOH Vs Proactive Code | `public."upp index doh"` |
| UPP Sales Report | `public.sales_upp`, mapping `activity_code_on_invoice` through the Index; Taibah is company 13, branch `Tibah- Main` |
| DOH Data disbursements | `public."UPP_all_disbursements"`, facility `PF1016` |
| DVN to Tibah | `public.delivery_note_upp` |
| MRN | `public.mrn_rafed` (company 3/APG and completed company 13/Tibah backfill) |
| Item Report | `public.item_report_apg` |
| Item Report Unit Cost | `item_report_apg.reference_metric` |
| DOH List Record | `public."UPP_drugs"` joined to current catalog `haad_code` |

The Unit Cost mapping is confirmed by existing Inventory SQL and four workbook
samples. Values 103.87, 86.125, 2.2553 and 1405.98 match `reference_metric` exactly;
Retail differs and must not be substituted.

## Confirmed decisions and original source gap

1. Product population **confirmed by user**: source product codes from
   `public.item_report_apg` (not only the linked Index products and not a manual
   four-row list). The subsequent user decision excludes blocked products entirely.
   Keep Index mappings for the calculation's drug-code joins.
2. Taibah direct MRN: neither the workbook's populated MRN data nor `mrn_rafed`
   contains a `Tibah- Main` warehouse. Confirm this is intentionally zero or identify
   its missing source before treating missing coverage as a known balance. This
   original source gap is resolved by the completed backfill recorded below.
3. MRN statuses **confirmed by user**: include both Approved and Pending. Do not
   copy the workbook's current Approved-only data population into this rule.

The user requested verification of the missing Tibah MRN pull before proceeding.
The follow-up live check found 231,119 `mrn_rafed` rows, all company 3/APG, dated
2025-06-02 through 2026-11-17, and no Tibah warehouse. Other current MRN tables
likewise had no Tibah warehouse records. Do not treat the missing company feed as
an established zero or use APG receipts as Tibah receipts.

The user subsequently authorized a Tibah-only ERP backfill into the same
`public.mrn_rafed`, company_id 13, from 2025-06-01 through 2026-11-25. The run
`automation/mrn_tibah_rafed.py` includes Approved/Pending and enforces vendor names
starting case-insensitively with `rafe` after download. Its separate monitor and
state live in `automation/mrn_tibah_rafed_run/` (local/excluded). The first verified
nonempty source was November 2026: seven Approved Tibah- Main rows were committed
and compared field-for-field. June 2025 was explicitly confirmed empty by ERP,
with the confirmation saved alongside its export. Other months continue in the
background; source completeness is not established until the final month/status
audit succeeds. The user asked to monitor this run and notify us when it ends.
Existing APG rows (231,119) and their monthly status counts/Qty were verified
unchanged. The old APG audit was scoped to company 3 so adding Tibah does not
incorrectly invalidate that existing importer.

On the user's completion check, all 18 monthly exports were complete through
2026-11-25. Each saved XLSX hash/filter proof was rechecked, and all 38 stored
columns of every Tibah row were compared exactly with the parsed source files:
175 rows matched, 175 Approved and 0 Pending, total Qty 901.00. Include Unposted
was enabled in all reports; no Pending rows were returned by ERP. June 2025 was
explicitly confirmed empty; the actual receipt dates span 2025-07-04 through
2026-11-19. Every stored company-13 vendor begins with `rafe`; there were no
excluded rows or worker errors. APG monthly row counts, statuses and total Qty
still matched the pre-run baseline. The verification evidence is saved locally
as `automation/mrn_tibah_rafed_run/completion_verification.json`. Tibah MRN source
coverage for the requested interval is now established; its direct MRN quantity
must be calculated from these rows rather than assumed zero.

Raw source snapshots/formula profiles are local under
`local_development/upp_tibah_refill/`. Do not publish the supplied workbook or raw
extracted business data. No source tables, calculation jobs, workbook formulas or
frontend routes were changed as part of this inspection.

## Arithmetic verification

`tools/verify_tibah_refill_math.py` expands the extracted row-2 formulas into
independent numeric expressions and evaluates them in an isolated Excel instance.
The decimal reference calculator matched 135 outputs across 15 synthetic cases:
ordinary supply, lower disbursements, lower Tibah sales, oversupply, missing sales,
missing disbursements, missing global sales/MRN, no APG supply, no activity,
negative returns, fractional pending Qty, negative fractional truncation,
fulfillment above 100% and direct-MRN valuation. This verifies the arithmetic and
IFERROR/MIN/ROUNDDOWN behavior; it does not claim that live source populations or
blank product selections have already been reconciled. The original workbook and
database were not modified. Real-data validation still requires the decisions
above and matching input periods/populations.


## Completed live verification

The final implementation and live verification are described in
`upp_tibah_refill.md`. All 12,688 unblocked products matched independent source
aggregates, metadata and calculation checks. All 114,192 derived cells were
compared with native Excel using the same real inputs. Integer rounding matched
exactly; numeric valuation/ratios/decimal shortages matched within 1e-8.
The original blank product inputs were not mistaken for completed examples.

The full-population comparison detected a precision boundary that the initial
15 synthetic cases did not cover: K/M must preserve binary arithmetic and
Excel's 15-significant-digit ROUNDDOWN conversion. Finite-scale PostgreSQL
numeric division and algebraic simplification both changed some integer results.
The installed calculator preserves expression order and converts the binary
result to numeric at 15 significant digits before truncation. The complete
native Excel comparison and additional 24 real-product direct evaluations pass.
