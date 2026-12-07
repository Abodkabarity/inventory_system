# UPP Files

Inventory ÃƒÂ¢Ã¢â‚¬Â Ã¢â‚¬â„¢ UPP Analysis ÃƒÂ¢Ã¢â‚¬Â Ã¢â‚¬â„¢ UPP Files is one page containing three responsive cards
and two primary actions per card: Export and Import. It does not load or display a
data grid. The purple dashboard uses the approved shared waves, pastel metrics,
hover motion and reduced-motion behavior.

| Card | Existing table | Original CSV columns | Matching key |
| --- | --- | --- | --- |
| All disbursements | `public."UPP_all_disbursements"` | 3 | Facility Identifier + Product Identifier |
| Fulfillments | `public."UPP_fulfillments"` | 11 | RDN Number + Product Code |
| Pending replenishments | `public."UPP_pending_replenishments"` | 5 | Provider + Drug Code |

The third card corresponds to the attached pending_replenishments.csv, resolving
the repeated Fulfillments name in the request. Original CSV headers and column
order are required for each card; exporting does not include database source-row
IDs or a dated filename. Codes remain text, numeric quantities keep decimal
precision, and timestamps remain timezone-free `YYYY-MM-DD HH:mm:ss` values.
These datasets contain provider/facility identifiers, not branch display labels.

## Import and export

CSV parsing supports UTF-8 with/without BOM, RFC 4180 quoted commas, escaped quotes,
embedded newlines and CRLF/LF row separators. It rejects wrong templates, duplicate
matching keys, missing identifiers, malformed quoting, non-finite quantities and
invalid dates/times. Text line endings are normalized according to the original
import's conventions; no identifiers are trimmed or recoded.

Validated records are staged in `DataBatchConfig.batchSize` batches of 4,000 rows.
The server validates types, template fields and keys again. An identical retry is
safe. Completeness validation checks the staged row count and consecutive positions
without reading the old records. A failed staging/validation call resumes without
uploading already completed batches again.

The white import dialog now validates the complete file and shows its record
count plus **Import & replace**. No record comparison or before/after report is
prepared. On 26 November the user explicitly replaced the former upsert behavior:
each imported file is the complete current snapshot for that card's dataset.

After successful validation, applying performs **TRUNCATE + INSERT in one database
transaction** for the selected table only. Records absent from the new file are
removed. They are absent from subsequent source calculations and exports; reload
prepared analysis pages such as Tibah Refill to recalculate their saved snapshot.
Existing other UPP tables are unchanged. The replacement and inserted row count
must both match the validated file; insertion errors, timeouts and verification
failures roll back the truncation. Canceling before applying keeps the old data.

Empty CSVs, duplicate keys, wrong templates and invalid values remain rejected.
Partial staged files cannot replace a table. A checksum taken when the import
starts prevents stale files from overwriting an intervening import; it is an
integrity check, not an old/new record comparison. Stale conflicts require
**Restart import**. Repeating an already-applied request returns the same completed
job without deleting or inserting again. Internal source-row IDs are newly
allocated, while public exports retain the original CSV headers and ordering.
File hash/name, expected record count and applied time remain in private import
metadata. Prior import reports stay available through the legacy API for history,
but no new change report is generated or shown by this page. Staging is removed
only after successful replacement. Old unfinished comparison jobs require a new
replacement import. The established RPC action name `review` now validates file
completeness only; the Dart repository exposes it as `validate`.

Export reads every row in 4,000-row cursor batches using a pinned server checksum.
Every page checks duplicate identities, monotonic source rows, snapshot and total
completeness. Data is downloaded only after the complete export succeeds.

## Backend and access

The single `upp_files_workspace` public security-invoker wrapper delegates to a
private fixed-search-path gateway. Every request checks authenticated, active
Inventory authorization, including exports and report reads. Dataset names,
tables, fields and keys come from a fixed server whitelist. Direct authenticated
access to source/private tables and private helper functions stays revoked.

Imports belong to their creator; prior applied reports may be read by active
Inventory users. Table locks and checksum validation prevent an import from being
applied to changed data. Stale conflicts use `PT409` and require a new import; genuine database failures are not treated as business conflicts.
An already-applied request is idempotent. No global role timeout is increased.

## Button contrast

Dark Import/Apply backgrounds use white text and icons. Export and transparent or
white buttons use black text and icons. `AppButtonColors` records the shared rule;
the application's plain button defaults and the existing DOH Apply updates button
were corrected without changing their backgrounds.

## Verification

- `flutter test --no-pub test/upp_files_test.dart`
- `flutter test --no-pub test/doh_drug_test.dart`
- `python tools/verify_upp_files_workspace.py`
- Targeted Dart analysis, web debug build and Supabase security advisor.

The CSV tests parse/export/reimport all three attached files and compare all field
values and headers. Widget tests verify desktop/phone layouts without a data
table, color contrast, 4,000 + 1 batching, explicit replacement, absence of comparison/report actions and timeout retry.
Live tests enforce the actual 8-second statement limit, exercise access,
duplicates, stale imports, precision and atomic/idempotent replacement, and roll back
all test changes before verifying source-table checksums.

Previous upsert version, verified on 2026-11-25: all nine UPP Files tests passed, including complete
round trips of the three original CSVs, and the DOH Apply updates contrast
regression passed. Dart analysis was clean, the web debug build succeeded, and
the Supabase security advisor reported no finding for the new workspace.

The previous upsert versionâ€™s all-record-changed rollback fixtures passed under the 8-second statement
limit: disbursements (38,047 rows) applied in 2.44 seconds; fulfillments (73,300)
in 6.69 seconds; pending replenishments (1,543) in 0.32 seconds. Comparison used
10, 19 and 1 bounded calls respectively. Final checksums matched the initial
source tables, and all test jobs, staged rows and reports were rolled back.

Replacement update verified on 2026-11-26:

- Eight current Dart tests pass; the original external-file round-trip fixture is
  skipped because those dated input files are no longer at the original paths.
  Synthetic CSV parsing, exact precision, empty-file rejection and replacement UI
  tests pass. Desktop/phone import-dialog renders were inspected.
- Live rollback-only tests use the existing 8-second server timeout. Atomic
  replacement takes 1.03 s for 38,288 disbursements, 2.93 s for 74,386 fulfillments
  and 0.29 s for 1,654 pending replenishments. Staging uses at most 4,000 rows.
- Exact new-file contents, removal of absent old rows, isolation of other tables,
  idempotent retry, rejected partial/invalid/stale imports and access checks pass.
  An intentional insert constraint failure after clearing the table proves the old contents
  are rolled back. No comparison rows are generated.
- Test DDL, source edits and replacement sequences are rolled back. Checksums
  confirm all production datasets are unchanged. Installing the two replacement
  helpers also leaves all existing records unchanged; the next user import applies
  replacement semantics. The migration is `20261126083449`.
- Security advisors report no finding for UPP Files objects. Private helpers
  remain inaccessible directly to clients; the original active Inventory gateway
  and fixed table whitelist remain in force.

The initial replacement helper used full-table DELETE. The API rejected it with
`DELETE requires a WHERE clause` (safeupdate); the direct managed-SQL verification
connection did not load that API guard. On the user's explicit request it is
replaced by `TRUNCATE TABLE ... CONTINUE IDENTITY RESTRICT` in migration
`20261126084719`. The table whitelist, Inventory guard, checksum, complete-file
validation and atomic insert remain unchanged. It never uses CASCADE or resets
production sequences. Access-exclusive locking begins before the integrity check
so there is no lock upgrade during truncation. Test connections cannot load the
managed safeupdate library; they verify transactions, full-size replacement and
failure rollback directly without changing the API's guard configuration.

TRUNCATE rollback fixtures passed for all three current tables: 38,288
records in 0.97 s, 74,386 in 2.91 s and 1,654 in 0.25 s, with the 8-second
statement limit retained. Both forced insert failure and full outer rollback
restored original source checksums. Installing the repair did not import a file
or change current source data. An already validated replacement can be retried
from the existing dialog after the backend repair; no Hot Restart is needed.

The feature is implemented locally. No frontend publication is authorized by this
work, and unrelated protected Overview/Recall content remains excluded.
