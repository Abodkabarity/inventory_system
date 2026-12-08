# Branch Near Expiry

## Inventory cancellation of confirmation — backend installed 2026-12-08

Inventory can reopen a confirmed branch in the current Dubai calendar month.
The web UI places **Reopen month** beside confirmed branches in **Branch
status**; historical months retain their read-only behavior. A white confirmation
dialog names the branch/month, explains that all quantities remain saved, and
requires a short reason. The branch must Refresh, finish its work and Confirm
month again. Its products leave the confirmed Inventory report until then.

Installed `20261208095515_inventory_near_expiry_reopen_month.sql`. It adds an
Inventory-only action to the existing guarded workspace. Active Inventory and
branch-access checks precede even receipt replay. The original month advisory
lock, exact revision and original confirmation timestamp prevent stale reopening.
Only confirmation fields and duplicate-review acceptance are cleared; revision
increments. Source projects, unit rows, item versions, deleted rows and removal
archives remain intact. Actor, reason and before/after state are audited.

Requests use the existing immutable operation receipts. Replaying an old receipt
cannot unlock a later confirmation. Client intents are stored before sending,
under a separate account/branch-scoped Inventory namespace; **Check last save**
recovers the original UUID/payload after uncertain replies. Scanner pending writes
remain separate. Loading the receiving report never recovers writes automatically.
The report is invalidated after an explicit cancellation/recovery, and export is
disabled until an uncertain request is resolved. A later reconfirmation remains
visible and is never described as open solely because an old receipt exists.

Verification: 48 Flutter tests passed across Inventory reading/layout/reopening
and branch save recovery; isolated PostgreSQL tests cover authorization, stale
versions, exact replay, later confirmation, unchanged source rows and audit.
Original workspace/scanner/project-removal SQL regression suites also passed.
`inventory_reopen_live_check.py` verifies live guarded loads and rejected actions
without reopening any real branch. Installation verifies original private guards
and the public wrapper remain unchanged. Private helper execution stays denied.

The backend is active. The user approved publication of these web controls and
the STK Ledger import fix on 2026-12-08. This scoped release uses a clean worktree;
no branch confirmation was actually cancelled during verification and no APK was
built. See `docs/stock_ledger_and_expiry_reopen_rollout.md` for release scope.

## Scanner permission repair — installed 2026-12-07

The user explicitly requested repairing the mobile project-creation failure and
checking similar paths. Actual authenticated SAMA HTTP testing returned 403 /
42501 (`permission denied for function period`), while the month load returned
200 with December open. The scanner writes `stock_take_sessions` directly;
its expression index invokes `branch_near_expiry_private.period` as the caller.
The definer workspace tests previously missed that caller permission.

Installed `20261207120000_near_expiry_scanner_period_permission.sql` and recorded
it in `supabase_migrations.schema_migrations`. It grants authenticated execution
of that immutable timestamp-to-month calculation only. It does not read data,
use definer privileges, expose other private functions/tables, change RLS or
relax month/project-removal guards. Anonymous execution remains denied.

Actual SAMA Data API project creation now returned HTTP 201 and a subsequent
read returned 200. The exact diagnostic UUID was checked and removed; the
diagnostic auth session alone was closed. Existing phone sessions were retained.
No original project or item was removed. The fix is immediate for the existing
1.0.2+3 APK; it requires Refresh, not a new Release.

`scanner_permissions_live_check.py` verifies direct project creation, item
upsert/replay/edit/tombstone, archival, Stock Taking writes, Batch replacement,
unit mappings, catalogue/Stock Check reads and branch/month protections. All
test writes run in one rolled-back transaction. `--apply` is a separate explicit
installation mode for the reviewed migration, not part of ordinary verification.
The isolated workspace SQL suite now reproduces the original permission error,
applies the repair and tests the real scanner paths and confirmed-month locks.

The client now distinguishes permission failures from connection failures and
retains a previously verified month status after a denied write. This message
improvement is source-only; no further APK, Git push or web publication was made.

## Inventory receiving page — local web, 2026-12-04

Inventory's Operations menu now includes **Near Expiry** (separate from the
existing Stock Management expiry report). It defaults to the Dubai calendar
month, supports historical month selection and displays only branches whose
installed monthly workspace returns `confirmed_at`. Draft projects never count
as finished and never enter the product report. Open the page or use Refresh
to receive newly confirmed results; there is no polling or new Realtime channel.

**Branch status** opens a searchable white dialog with All, Confirmed,
Unfinished, In progress and Not started filters. Selecting a confirmed branch
filters the products. The authoritative branch roster supplies the denominator,
including active branches with no projects. Inactive branches with saved work
remain identified as inactive for historical follow-up. Branch 71 labels refresh
from the registry and retain raw identities for requests and grouping.

The read-only adapter uses existing `branch_near_expiry_workspace` load requests:
one-row metadata probes, then complete confirmed results in shared 4,000-row
pages, following actual returned counts when the API caps a response. At most
two branch reads run, including during rapid month changes. Changed revisions,
duplicate IDs, missing pages and failed branch checks fail the complete read
rather than classifying an unread branch as Not started. Account and active
Inventory role are checked before and after loading, and before exporting.
No new SQL, grants, migrations, production data writes or mobile changes.

The installed active/unblocked catalogue RPC supplies authoritative unit ratios;
the app never directly selects private `item_report_apg`. Display and export
combine the same branch/product/batch/expiry across projects and normalize to
the main unit (BOX). A saved BOX-only value needs no conversion. Historical
rows remain visible if a product later leaves the eligible catalogue; missing
subunit conversions are marked explicitly and block the affected export.
Batch remains part of product identity; its grid and Excel columns were removed
at the user's request. Grid text is selectable; column filters, sorting and
resizing match the existing grid engine.

Excel contains **Confirmed products** (every matching grid row, not just the
visible viewport) and **Branch status** (the entire checked roster). Codes and
project names are text, quantities numeric and month/confirmation fields real Excel
dates; confirmation times are UAE. The existing branch Edit via Excel menu is
temporarily commented out at the user's request. Its two now-unreachable UI
scenarios remain explicitly skipped until restored; workbook validation and
guarded repository tests still run.

Tests: `test/inventory_near_expiry_{repository,reader,export,page}_test.dart`.
The reader test exercises real Supabase request construction, capped roster
pages, read-only RPC actions, catalogue permissions and role revocation. Widget
tests cover month/search/filter/export/dialog scope and 1440/390px goldens.
The live installed read interface and permissions were checked read-only; no
branch was confirmed or edited to generate example data. Visual fixtures are
synthetic. This implementation is local and has not been pushed or published.

Validation: 161 existing/new Near Expiry and Inventory/View retention tests
passed (one pre-existing skip and the two intentionally hidden Excel-menu UI
scenarios). An additional unit-conversion guard and focused repository/Excel
tests passed afterward, together with the final nine page/render tests. Scoped
analysis is clean. The supplemental Category shell test requires web because of
its existing `dart:html` imports; its Chrome run compiled but stalled before the
suite loaded and was stopped. Full browser navigation is therefore not claimed
as verified by that supplemental run.

The transactional monthly review workspace in `workspace.sql` is active on the
linked Inventory System database. No application bundle was pushed or deployed.
The Online Overview publication hold remains in force and independent of this work.
Only the Inventory **web** interface is changed. The APG Scanner mobile repository
is read as a schema/behavior reference and is not edited. No native camera plugin,
mobile permissions or native platform configuration are changed. The new drawer
entry is guarded by `kIsWeb`; phone-sized layouts refer to viewing the website in
a phone browser, not changes to the mobile application.

## Entry and behavior

The monthly review grid also bundles original unit rows per project/product/
expiry month (and stored batch identity, when present). Quantity and Pack use
the catalogue main unit, so BOX + STRIP displays as a single numeric BOX total.
Selection, visible-row exports and deletion expand back to the exact source IDs.
Editing opens the original unit quantities; no converted total is written back
over one source row. Duplicate review keeps the original unit-safe fingerprints,
with all related unit groups available in Project entries. Filters retain unit
context; differently dated or batched entries stay separate. If conversion data
cannot be loaded, the page displays a retry message and original source units
instead of guessing a conversion. Grouping adds no product or count writes.

Product loading now shows verified row progress, for example 4,000 / 12,715 and
31%. The additive read-only migration
`20261201130401_branch_near_expiry_catalog_progress.sql` is installed. It counts
exactly the active/unchecked APG catalogue through the original active-account
role guard, with a private definer and public invoker wrapper. It changes no
existing scanner function, table or product row. Anonymous callers are denied.
Catalogue reads share one in-flight operation, use the shared 4,000-row batch,
and only report 100% after count/revision validation. A changed revision restarts
progress; incomplete downloads never become a complete cache. Source scanner
form and review-page conversion loading use the same progress widget.

2026-12-01 follow-up: the monthly page exposes the same blue/orange animated
Go to Order Page control as the other branch workspaces. It pulses over 1,200 ms,
honors reduced-motion settings, stays available during initial loading/errors,
and closes the standalone route before restoring Daily Order even when Near
Expiry was opened from another branch subpage. New project opens the scanner
after a confirmed successful creation, with that exact new project selected.
Creating a project while already scanning changes the selected project without
pushing a second scanner route. Cancelled/failed creation does not navigate.

The expiry rule is copied from APG Scanner's
`near_expiry_bloc.dart::_generateNearExpiryMonths` and its project-load options:
eight months starting two months after the current calendar month, plus saved
expiry months in the same project. The user explicitly confirmed this rule on
2026-12-01. Use the current UAE month, never the historical reporting month.
The scan dropdown, bounded month/year editor, workbook choices, per-row import
validation and the final UI write guard share this policy. Preserving a saved
historical date is allowed; it does not make that date available to another
project. No stored dates are rewritten. This follow-up changes client validation
only and does not install a database migration or modify APG Scanner/mobile.

Open the branch Orders drawer → **Near Expiry**. The page collects the branch's
non-archived `near_expiry` sessions for the current Dubai calendar month, using
`source_created_at` for imported projects and `created_at` otherwise. It reads the
same `stock_take_sessions` and `stock_take_near_expiry_items` used by `apg_scanner`.

The monthly review RPC drives review, duplicate handling and confirmation.
**Start Near Check** opens a standalone full-screen web page using the APG Scanner reference
layout: Scan or Search Product, Item Name, Unit Type/Quantity, expiry month,
**Approve**, then Search Scanned Products and the saved entries underneath. All
fields remain visible before a product is selected. The title's project menu
switches/creates projects; header actions synchronize counts and download Excel.
Creating
projects, adding, editing and soft deleting counts work without new database DDL.
Saving here updates the same projects used by APG Scanner. The mobile app is untouched.

Source-table updates compare the old row timestamp, quantity, expiry and project,
and reject conflicting writes. A source snapshot fingerprint rejects known stale
screens. A changed count never silently overwrites a newer quantity. Repeated scans
increment the matching row; concurrent new inserts can produce duplicate rows for
monthly review, preserving both counts. Permission/network errors do not trigger
fallback writes. The transactional workspace validates multi-row merge, duplicate
acknowledgement and final confirmation under the same monthly lock.

The complete workspace supports:

- Projects, APG product/name/code/barcode search, USB scanner input and camera scan.
- Product base/subunit selection and quantity entry; no addition of unlike units.
- Expiry month selection matching the scanner; repeated scans add within the same
  project, product, normalized unit and expiry month.
- Duplicate groups sorted first across all monthly projects; project filters keep
  whole duplicate groups visible to avoid reviewing only part of a duplicate.
- Edit quantity/expiry, soft delete, atomic merge, or explicitly keep separate.
- Review fingerprints that become invalid if the source rows or quantities change.
- Final confirmation only after all duplicates are reviewed and quantities valid.
- A database trigger lock for the entire branch/month, including direct scanner
  upserts, new projects, archive/delete, project identity changes and row moves.
- Revision checks and an append-only private audit trail for review actions and
  source changes. Removed/merged tombstones cannot be resurrected by offline scans.
- Registry-based branch 71 labels and UI refresh after branch metadata loads.

## Monthly review design

The web review follows the user's supplied Monthly Review Dashboard reference:
blue wave header/footer, a warehouse photo in the month banner, compact glossy
summary cards (108 px desktop), and one white review panel containing controls
and the spreadsheet. The generated photo is a local bundled asset; provenance and
its exact generation prompt are in `design_asset_notes.md`.

The table uses the same Syncfusion engine as Daily Order, with Entry ID (source
item code), expiry month, duplicate status, product, Pack (source unit), project
count and numeric quantity. Each source entry retains its own row and quantity.
Project counts open the complete group's source-project details. No pack counts,
project dates, quantities or status values are fabricated to match the reference.

Column menus provide Excel-style value/search and typed text/number/date filters.
Filtered matches retain the complete duplicate group for safe review; sorting
preserves duplicate priority and adjacency. Column resizing persists across filter
changes. Desktop freezes the checkbox/code and action columns. Ctrl/Cmd+C copies
the current cell. Native column filters are also respected by Export. The header
checkbox selects the currently visible rows, including their duplicate context.
Export writes selected visible entries, or all visible entries when none are selected,
using the shared branch-decorated Excel rows. Source barcode and full project name
are retained in the export even though the reference table does not show barcode.
**Edit via Excel** downloads a separate workbook with all entries for the selected
month. Quantity, expiry month/year and the Keep/Delete/Add action are editable.
Deleting a worksheet row skips it. To delete a saved entry, select Delete in
Action and confirm the import preview. The preview lists spreadsheet row numbers
and rejects the whole workbook if any row fails validation.

Installed upgrade `20261130155140_branch_near_expiry_excel_and_save_recovery.sql`
adds atomic imports and account-scoped operation receipts. `workspace.sql` is
the original bootstrap fixture. Do not reinstall its workspace function over
the upgraded function. The migration preserves that function as a private base
and retains the installed PT409 conflict handling, source guards and locking.

New Excel rows use Add with an open project, active item code, valid unit,
positive quantity and expiry month/year. The preview explicitly shows added
quantity against matching saved entries. Mixed Add and update/delete for the
same project/product/unit require separate reviews. Imports allow up to the
shared 4,000 changes in one transaction. The real-server rollback test verified
4,000 updates as authenticated under the existing eight-second statement limit.

New exports retain original row values in a hidden column. Unchanged stale rows
are skipped. Changed stale rows report the Excel row and current quantity.
Earlier exports without original values retain conservative stale-row checking.

Before a write, the client persists its UUID and frozen request for that account
and raw branch. Lost responses are checked against a private guarded receipt.
Check last save recovers the same request after reopening, never a new UUID.
Receipt replay returns the original success even after subsequent changes or
confirmation. Pending recovery blocks another write and clears the scanner form
after confirmed recovery. The receipt table and private base are inaccessible
to authenticated clients. No Git publication was performed.

The summary cards still filter all entries, duplicates or pending review and can
focus the project selector. Branch identities refresh through the shared registry.

The month dropdown loads projects by their original creation month in UAE time,
using `source_created_at` for imports and `created_at` otherwise. At the user's
request, unconfirmed historical months temporarily permit editing, deleting,
merging and exact duplicate removal in local debug builds. The banner and footer
identify historical test editing. Confirmed months remain permanently read only;
project creation and confirmation still require the current month. The local branch navigation currently opens October 2026 for the user's
inspection via `initialMonth`; the page itself defaults to the current month.
Month selection is passed through every RPC page and through source-table fallback.
No source projects or entries are moved between months.

## Spreadsheet editing and removal

Double-click a quantity or expiry cell in an editable month to open its editor.
Expiry uses a month and year picker. The quantity editor shows all available
units together for the same product, project and expiry month. Unused units start
at zero. Existing source quantities are retained in their original units; zeroing
a saved unit removes that unit entry, while all-zero products use explicit Delete.
Changes to multiple units and their common expiry use the already-installed
atomic import RPC, with original values and row versions on every update/delete.
A single changed unit retains its original guarded update/add/delete path.
Failed writes keep both inputs open for retry. Auto-refresh
pauses while the editor is open. Original quantity,
expiry and row version are included as expected values so a stale editor cannot
overwrite a newer scan even if the page has acquired a fresh revision/token.

Scanned products displays one card per project/product/expiry month. Its main
quantity is the total in the catalogue's main unit (BOX for the referenced
product), with the original BOX + STRIP breakdown below. Conversion uses only the
authoritative subunit_count; missing/invalid conversion metadata keeps the unit
breakdown instead of guessing a BOX quantity. Catalogue loading is shared with
the scan form rather than performing a second full read. Deleting a combined card
confirms and removes exactly its original unit rows atomically. Duplicate review
and editable Excel files retain their original individual rows. Repeated same-unit
entries remain separate fields in the editor and are never merged implicitly.
This follow-up needs no new migration and changes neither mobile nor publication.

Both standard Export buttons now consolidate the selected/exported scope into
one row per item code and expiry month across projects, summing each source unit
through its catalogue conversion to the main unit. STRIP-only entries therefore
export as fractional BOX, with numeric quantities retaining their precision.
Near Expiry report number formatting shows up to eight decimal places in native
and browser-worker files; other reports keep their existing formats. A missing
conversion stops the report with a product-specific message instead of exporting
a misleading quantity or an incomplete file. Edit via Excel retains the original
unit rows and row identities for safe import. The scanner header's Sync button is
labelled Upload at the user's request; its existing action remains unchanged.

Selection shows Delete selected and Merge quantities. One-row deletion uses the
existing source-table CAS path; multiple rows use `delete_selected`. Selected
merge requires the same item/unit/expiry group, sums selected quantities only and
leaves unselected rows unchanged. Remove all duplicates uses
`remove_exact_duplicates` over the whole branch/month, independent of filters.
It keeps one unchanged row per item code, trimmed item name/barcode, normalized
unit, expiry month and numeric quantity. Project/row IDs and timestamps are
provenance, not equality fields. Deletion is a soft-delete tombstone with audit
metadata, including the retained row ID for exact duplicate removal.

Bulk delete, exact duplicate removal and merge are implemented transactionally in
`workspace.sql` under the shared month lock/revision checks. Invalid selections,
cross-branch/month IDs, stale revisions and confirmed months roll back the whole
action. The active workspace RPC saves these operations to the server. Individual
deletion and cell editing remain protected by the same row/version checks. This
does not publish the application or modify APG Scanner mobile code.

## Temporary historical editing switch

`lib/core/config/branch_near_expiry_edit_config.dart` owns the client policy:
`allowHistoricalEditing` is enabled only in debug builds, and can be disabled with
`--dart-define=BRANCH_NEAR_EXPIRY_EDIT_HISTORY=false` or by restoring its default
to false after the trial. Both the page and source-write repository use it.
The local SQL draft has the corresponding explicit temporary constant
`allow_history_editing_for_testing` in the workspace function; restore false there
when returning the server workspace to the current-month rule. Historical source updates reload and validate the
selected month's source token, never the current month's. Future-month writes,
historical project creation/confirmation, and cross-month row IDs remain rejected.

## Counting redesign

The counting interface was redesigned locally on 2026-11-04 around the shared
`AppColors.primaryColor` and `AppColors.secondaryColor`, with dark text on the
primary-colored actions for contrast. Desktop browsers give the larger remaining
width to the entry panel on the right and 500–600 px to the saved list on the left,
with independent scrolling. Saved entries use compact cards on a tinted list surface. Project,
period and status live with the form; the table keeps its search and column header
visible. The empty state fills the table rather than floating in a narrow card.
Browsers narrower than 1180 px stack the form above the list. A GlobalKey preserves
pending input when crossing this breakpoint. Floating field labels stay visible.
The current visual treatment uses a compact navy app bar, a white title and a
live branch badge beside Sync and Export. The form separates product search in a
blue area from count details using numbered section headings; these are labels,
not wizard steps. Tinted input surfaces, blue focus borders, green status pills
and primary-colored approval use the shared primary/secondary palette. Project
and month share a row when the entry panel has enough width. Disabled approval
includes a brief explanation of the required fields.
All fields are visible together in the original order: scan/search, editable item
name, unit and quantity, expiry month, then Approve. The progressive wizard and its
navigation prompts were reverted at the user's request. Both panels use coordinated
typography and primary-color accents; the project controls sit in a separate context
band, and scan input has a distinct bordered area. Product selection defaults the
quantity to 1 and selects it for immediate replacement. Arrow keys and Enter,
quantity steppers and Ctrl/Cmd+Enter remain available. Expiry month options use
the loaded reporting month; relative month shortcuts were removed at the user’s request. Successful approval returns
focus to scan; a failed save retains quantity and expiry for retry. Cached search
results and recovery from a removed remote project during Sync remain intact.

Responsive layout checks cover desktop and phone/tablet web browser widths; the
APG Scanner mobile application is still unchanged.

## Server workspace

`workspace.sql` remains outside `supabase/migrations` and is the source of the
active transactional review workspace. Its 2026-11-05 server activation did not
publish the web application and does not authorize publishing Online Overview.

No source rows were rewritten during installation. The script is intended to be
applied once. Before any future recreation of this workspace, create a real
migration using the Supabase CLI and verify the live prerequisites first.

The database lock deliberately also rejects old scanner clients' writes to a
confirmed month. Their offline pending counts must be synchronized and reviewed
before final confirmation. A failed stale revision requires a fresh review.

## Local validation

### Project chooser before scanning (2026-12-04, local web only)

The monthly header now has one **Start Near Check** action. It first opens a
compact white project chooser with each project's full name, distinct-product
count and existing guarded delete action. Selecting an open project opens that
exact project's scanner. Closed projects remain visible but cannot start scans.
**New project** is inside this chooser; its name form opens directly when no
projects exist. Successful creation selects the new project and opens scanning.
Deleting the last project switches to the name form, while Undo restores the
project list. Neither cancelling nor browsing creates any project.

Creation/deletion failures remain in the chooser and require checking the latest
projects before retrying. A check returns to the refreshed list when projects
exist, preventing a known/uncertain creation from being repeated blindly. The
existing guarded archival/Undo, month and role rules and operation recovery are
unchanged. No database migration, server installation, mobile change or website
publication is part of this UI update.

### Project deletion and Undo (server activation approved 2026-12-01)

Selecting one project in the existing monthly project dropdown exposes
**Delete project**, with the project's complete distinct-product count in a
white confirmation dialog. Search filters do not limit the affected project.
Cancel changes nothing. After deletion an inline **Undo** remains available to
the same signed-in actor after reopening/refreshing, until month confirmation.
The default All projects scope never offers whole-month deletion. The historical
debug trial keeps deletion/Undo scoped to that selected month.

After the user explicitly requested activation, migration
`20261201160707_branch_near_expiry_project_removal.sql` was installed on Inventory
System (`rzvxjkbraufqbfhvftcy`). Its local filename matches the recorded server
version. This approval applies only to backend project deletion/Undo, not web
publication, Git push or a mobile release. The UI never falls back to unguarded writes.
The local workspace function is wrapped, preserving its implementation plus
the operation-receipt wrapper. New guarded actions archive the exact project,
exclude it from all monthly reads/reports/review, and restore its original
status through the private removal record. Source rows and already-deleted item
tombstones are retained unchanged. Undo never restores a previously deleted
item. Restores are actor/branch/month scoped and retain optimistic revisions,
project versions, receipt recovery, active-role checks and final-month locks.

A private removal tombstone prevents stale scanner/import/table upserts from
reopening a removed project or modifying its source items. The shared month
lock is acquired before checking that tombstone. The change has no source-row
rewrite at installation and no changes to mobile binaries. Local PostgreSQL
tests validate isolation, permissions, exact restoration, stale conflicts,
idempotent delete/restore receipts, empty projects and confirmation locks.
They do not simulate multi-connection contention. Flutter tests cover filtered
counts, unit/date preservation, cancel, lost reads, restart, historical months,
in-flight controls and desktop/narrow layouts.

Post-installation read-only verification under an authenticated SAMA branch
account returned `project_delete_ready=true`, operation recovery ready, four
projects and five entries, with every project version present. The private
removal table remained empty: no actual project was deleted during activation.
Both removal guards are enabled; authenticated/anonymous users cannot read the
private removal table or execute either private workspace implementation. The
original outer recovery wrapper, source guard and month-lock function hashes
were unchanged. The security advisor added only the expected informational
no-policy entry for the private, RLS-enabled, ungranted removal table; no new
warning/error category was introduced. This is deliberate denial of direct access.

### Confirmation review (2026-12-01, local only)

**Confirm month** now opens a white comparison dialog even when duplicates remain.
Desktop width is 75% of the viewport; smaller screens use the available width.
All duplicate products are listed independently of table search/filters. Each
project has one compact BOX quantity tile beside the product name, combining its
units using authoritative catalogue conversion. A separate remove icon deletes
that project's complete displayed quantity for this product/batch/expiry only;
Undo restores every included source unit together. Stored unit quantities remain
unchanged until the guarded final save. Missing conversion is explicitly shown
as unavailable, never replaced with a guessed BOX value or raw STRIP display.
Per-product merge and the top remove-identical/merge-all controls remain available.
Desktop comparisons use compact aligned rows: product details, 48 px project
quantity fields with icon-only removal, and an inline total plus Merge action.
Reviews of up to three products fit their content within the viewport limit;
longer reviews retain a fixed-height, lazily built scrolling list.
Identical removal preserves one original quantity; differing quantities remain
for manual review. Different expiry months, batches and units never get summed
as if they were the same unit. Display totals use authoritative BOX conversion.

Decisions are local until the dialog's final **Confirm**. Undo restores the last
decision; Cancel discards the plan. Existing `import_excel` transactions persist
the planned updates/deletions with original row versions and operation receipts.
The shared 4,000-row limit is respected without splitting a product/unit merge
across transactions. Large reviews may require multiple coherent transactions;
failure stops the workflow and clearly requires reloading committed results.

Remaining visible duplicate groups are explicitly accepted by final confirmation,
recorded through the existing guarded `review` action, then `confirm` locks the
month. Every intermediate read must still match the reviewed content. Changes
from another device, failed reads and uncertain saves prevent automatic locking
or blind resend. Known successful confirmation with a failed refresh is reported
as confirmed and recovered through a read, never as a failed write. Controls and
closing remain disabled while a save is in flight.

The current-month lock policy is unchanged. The historical debug trial offers
**Save review**, which saves edits without confirming a historical month. No new
database migration, production write, mobile change or publication was needed.
Tests cover source-row deletion, exact removal, single/all merge, undo/cancel,
remaining differing quantities, guarded saves, partial-read recovery, stale/final
confirmation failures, large batches and 75%-width/phone goldens. An isolated
PostgreSQL regression verifies atomic merge rollback and idempotent replay.

```powershell
node supabase/tests/branch_near_expiry_workspace_test.cjs
node test/branch_near_expiry_camera_test.cjs
flutter test test/branch_near_expiry_test.dart test/branch_near_expiry_repository_test.dart test/branch_near_expiry_source_count_test.dart
flutter analyze lib/presentation/branch_near_expiry lib/domain/entities/branch_near_expiry.dart lib/data/repositories/branch_near_expiry_repository.dart
```

The SQL test uses the existing local PGlite runtime under
`validation/stock_cache_sql_runtime/node_modules`; it creates an isolated in-memory
PostgreSQL database with synthetic fixtures and never reads credentials. It tests
actual RLS and trigger execution, not a SQL-text approximation. It does not prove
multi-connection contention behavior, which requires a full local PostgreSQL.

The widget suite exercises review/confirmation, barcode counting, desktop/phone
layout and late branch metadata. The repository suite covers 5,001 rows, duplicate
ID detection, snapshot restart and scanner source scope. Source-write tests cover
first-project creation, repeated scans, unit separation, edit/delete, version
conflicts and refusing fallback writes after permission failures. Camera hardware and
permissions require a manual device/browser pass; no physical camera was used by
these tests. Browser camera access requires HTTPS or localhost.
The camera bridge uses a locally bundled, pinned ZXing browser decoder and stops
all video tracks when closed, when hidden or when a barcode is detected. Its
JavaScript lifecycle tests include camera permission resolving after the dialog
has already closed. It adds no mobile dependency.

Validated locally on 2026-11-03: Flutter model/repository/widget tests, the
isolated PostgreSQL regression including 5,001 rows, browser camera lifecycle
tests, static analysis without issues, and the main application's debug web build.
Native platform diffs are empty. The local web bundle is under
`build/branch_near_expiry_local`; it has not been served or published externally.

```powershell
flutter build web --debug --no-wasm-dry-run --dart-define=BRANCH_NEAR_EXPIRY_WEB_LOCAL=true --output=build/branch_near_expiry_local
```
