# DOH Drug

Inventory → UPP Analysis → DOH Drug reads `public."UPP_drugs"` through the
Inventory-authorized `doh_drugs_workspace` gateway. The page uses the shared
dashboard theme with a blue palette, responsive cards and reduced-motion support.
There are no branch fields or branch-scope changes in this feature.

## Workbook contract

- XLSX only, with exactly `Version` and `Drugs` worksheets.
- `Version` has Release Date and Effective Date, and one data row.
- `Drugs` has the original 32 headers, in their original order. The constant
  `dohDrugFields` is the application contract. The packaged empty template retains
  the attached workbook's formatting and sheet structure without its drug data.
- Drug Code is the unique matching key. Codes, package sizes and compound Strength
  values remain text; numeric prices retain decimal precision and dates retain
  calendar days. Formulas and Excel error cells are rejected.
- Export uses the currently filtered/sorted rows, in the original template column
  order. The import report is a separate workbook with a summary and field-level
  Before / After rows.

## Import flow

1. Parse and validate the entire workbook locally, including duplicate Drug Codes.
2. Stage validated rows privately in 4,000-row write batches. Retries of an identical
   batch are safe. Incomplete uploads cannot be reviewed or applied.
3. Compare against a server-computed catalog snapshot and show New, Updated,
   Removed, Code changed and Unchanged, plus old/new Version metadata. Changes open
   their field-level before/after values. Nothing changes in the public catalog or
   the applied audit table during preview. Signature matching runs first, then
   indexed new/old row comparisons resume in `DataBatchConfig.batchSize` batches.
   The dialog shows compared-record progress. A failed request resumes from the
   saved phase/cursor; each request rechecks authorization and the original full
   snapshot. Staging and Apply are blocked while status is `reviewing`.
4. **Apply updates** replaces the complete catalog using **TRUNCATE + INSERT in
   one transaction**. A Drug Code absent from the new file is removed. The resulting
   table contains exactly the uploaded file; explicitly supplied Status values,
   including Deleted, remain as supplied. Source-row IDs use the existing sequence.
   No CASCADE or separate committed clearing request is used. Any failed insert
   restores the complete old catalog and leaves the import unapplied.
5. Save applied changes in the new `public."UPP_drugs_changes"` table in that same
   transaction: change kind, previous/new Drug Code, complete before/after rows,
   changed fields, matching method, operator, timestamp, file name/hash and Version
   dates. Active Inventory users have SELECT access through RLS, with no client
   write/delete grants. Audit rows retain their import via a RESTRICT foreign key.
   Private preview reports and applied reports remain accessible in Import history
   and can be exported to Excel. Uncommitted previews belong to their creator.

### Drug Code changes

Same-code records match by Drug Code. A disappeared code and an introduced code
are classified as Code changed only when **all eight** attributes are nonblank
and match after case/whitespace normalization: Package Name, Generic Code, Generic
Name, Strength, Dosage Form, Package Size, Manufacturer Name and Agent Name.
The signature must be unique across **both complete catalogs**, including retained
codes. No match by name alone, partial identity or ambiguous duplicate is inferred;
those records remain separate Removed and New changes. The report searches both
old and new codes and exports both with the before/after field values. Index and
item-code associations are not automatically rewritten by this import.

### Legacy reports

Older applied imports used an upsert and retained absent codes (`not_in_file`).
Their history remains unchanged and is labelled historical/Retained. They are not
backfilled into the new applied audit table because their original retained rows
did not record full snapshots. Old reviewed previews cannot be applied with the
new replacement behavior: `PT409` requires a fresh preview. New previews carry
`summary.mode = snapshot`.

Every gateway request rechecks active Inventory access. Private tables and helper
functions have no direct authenticated/anonymous access. The public wrapper is
security-invoker; its private gateway is security-definer with a fixed search path.
Neither the client nor an uploaded file supplies a user identity or authorization
scope. Table locks and full snapshot checks reject stale previews with `PT409`;
repeating an already-applied import returns the saved result. Staging data is
removed after application; reports remain available.

Bulk catalog/report reads use 4,000-row batches, with stable snapshot, cursor,
duplicate and total-count checks. A failed refresh keeps the previous displayed
catalog while offering Retry.

`DataBatchConfig.batchSize` is the shared application default for new/modified
bulk reads and supported file imports. DOH Drug, UPP Index and the existing Stock
Management compatibility configuration all use this same constant. Explicit small
pages and specialized writes retain their server-specific limits.

Import staging validates and inserts each complete batch as one set, retaining
duplicate, conflicting-position, numeric and retry checks. Review serializes each catalog row once, compares the complete
business row, and builds field-level reports only for changed drugs. Added/removed
rows save all 32 fields; updated/code-change rows compare JSON values once per
field. A bounded planner row estimate prevents newly staged import IDs with no
statistics from causing quadratic nested loops during signature matching. Strict
product signatures are only computed for candidate package names shared by
disappeared/introduced codes. Field comparisons use indexed 4,000-row requests;
the API statement timeout is not increased.
The timeout regression runs with the API role's actual 8-second statement limit;
there is no application-wide timeout increase.

The original failed import (23,592 staged rows) was reproduced under that limit:
the old review exceeded 8 seconds; the optimized review completes in about 2
seconds. Its pending upload can be resumed with Retry. XML CRLF/CR is normalized
to LF, matching Excel's XML semantics and preventing false multiline text changes.

Decimal conversion touches only the nine numeric fields while retaining exact
values. The replacement regression verifies all 23,592 rows changed and all Drug
Codes replaced, under the same 8-second statement timeout. All verification writes
roll back; the live catalog checksum/count and import history must remain equal
to their starting values.

## Verification

Verified on 2026-11-26: migration `20261126093152` is installed and registered.
All 14 DOH Flutter tests passed, targeted analysis is clean, and the web debug
build succeeded. Desktop/phone report screenshots were inspected. Rollback-only
database verification covered the 23,592-row catalog with every package changed,
then every Drug Code replaced. Per-request comparison time was at most 4.92s,
including whole-catalog signature matching; indexed comparison batches took
0.87–1.91s. Atomic applications took 2.95s and 3.41s, within the actual API 8s
statement timeout. The code-replacement fixture matched 23,494 unambiguous
identities; 98 incomplete/ambiguous identities stayed separate New/Removed rows.
Installed-RPC smoke tests passed after deployment of the backend. All test writes
rolled back and the live catalog remains 23,592 rows with checksum
`db0ef0ce2b30d94f5c38949920da6bc3`. The new applied audit is initially empty and
starts recording on the next applied import. Security advisors reported no DOH
finding. Frontend changes remain local; no Git push or frontend publication ran.

Audit `before_row` / `after_row` preserve all 32 workbook values and their Version
metadata. In the staged after-row, `source_row` is the uploaded worksheet record
position; the active catalog's internal source-row IDs are allocated on apply.
Drug Code is the business identity and the audit separately records both codes.

- `flutter test --no-pub test/doh_drug_test.dart`
- `python tools/verify_doh_drugs_workspace.py "C:/Users/abdulrahim/Downloads/Drugs (1).xlsx"`
  is the original upsert-era workbook regression.
- `python tools/verify_doh_drugs_snapshot.py`
  checks current replacement behavior, strict/ambiguous code matching, full audit
  snapshots, exact decimals, authorization/RLS, incomplete/stale/legacy previews,
  insert failure after TRUNCATE, idempotency and complete-file timeout scenarios.
  Pass `--migration <SQL path>` to test candidate migration DDL without installing
  it. The live catalog's sequence is substituted transactionally during tests so
  verification does not consume its identities.
- Targeted Dart analysis and a web debug build verify the navigation integration.

Verified on 2026-11-25: eight Flutter tests passed, including a complete original
workbook export/reimport round trip. The attached file has 23,592 unique drugs and
matches all current catalog values: 0 new, 0 updated, 23,592 unchanged, 0 absent.
Live rollback tests passed; the final catalog checksum/count was unchanged and no
test import jobs remained. The Supabase security advisor reported no finding for
the new DOH objects. Dart analysis was clean and the web debug build succeeded.

The frontend is implemented in this workspace. This feature does not authorize
publication of unrelated local work or any protected Overview/Recall changes.
