# Store preparation monitor

## Retained reductions and compact monitor tools — 10 December 2026

Installed `20261210141051_store_correction_retained_batches.sql` after the user
removed the Store physical-return step. New corrections save final Qty without a
shelf confirmation. Excess picked allocations move to private retained budgets
for the same line, branch and batch; their quantities remain subtracted from
shared availability. Active allocation totals still match the picked/result Qty,
and zero-Qty products remain excluded from the exact ERP workbook. Same-line
increases reuse their own active retained batches before taking shared stock.

Only a verified ledger publication imported in a later UAE 9 PM work cycle ends
these retained budgets. A clock/cycle boundary alone or a same-cycle report does
not release them. Retired holds stay recorded and cannot be consumed again as
old credit; increases then need currently available stock. Original picked
commitments and Transfer guards retain their existing lifetime.

The original Store correction locks, role checks, source/revision fences, operation
UUID/payload recovery and original preparer remain intact. The legacy returned
boolean stays in immutable payloads for recovery, but all new reductions retain
the difference. Existing receipts replay verbatim. No Submit/import hook, cron,
heartbeat or per-product network request was added. The small retained-budget
lookup uses an item/batch index and existing global SKU locks.

Activation left 9,842 lines, 6,769 allocations and 12 authoritative pick results
unchanged. All 41 other private function definitions matched before/after. The
new table has RLS and no client grants/policies; its advisor INFO for no policy
is intentional denial of direct access. Anonymous correction and authenticated
table/helper access were independently denied. Evidence is stored in
`outputs/store_correction_retained_20261210/`.

`mobile_order_picking/test/store_retained_db_test.py` exercises disposable real
Postgres schemas: zero and partial reductions, FEFO and blank batches, original
preparer, identical/legacy receipt replay, own retained restoration, verified
later-cycle expiry, stale requests, zero export, concurrent reviewers and ACLs.
No production test order or physical preparation was written.

The UI now groups date/live/last-update/refresh inside the purple header. All
Branches replaces the Paused and Opened only metric cards and clears search and
filters; the underlying section statuses remain unchanged. Short branch dialogs
scroll instead of overflowing, including their empty-state action. These Flutter
changes remain local; no Release, push or web publication was performed.

## Save recovery, real start and correction history — 27 Nov 2026

Installed migration: `20261127152424_store_pick_recovery_history.sql`.
Flutter remains local; no Release APK, push or website deployment was made.

Each Store correction now persists a frozen payload and UUID before the write.
Recovery records use separate account/line/request keys, preserving simultaneous
browser attempts rather than overwriting one another. A lost reply triggers a
read-only receipt check. While uncertain, inputs stay locked and the user can
check again or explicitly retry the identical request. Closing or restarting
retains that request. A storage failure prevents sending; cleanup failure never
hides a confirmed receipt. Changing accounts fences the repository. Even a
settled result can be opened read-only to recover an earlier save.

`store_pick_correction_status(line,request)` checks active Store/Inventory and
the active submitted branch, then uses the same category/SKU lock order to wait
behind an in-flight save. As a VOLATILE function it sees the committed receipt
after the wait. Only its original actor may recover a matching Store correction.
No receipt means **unconfirmed**, not failed. A receipt whose revision is no
longer current is marked superseded; the UI suppresses old physical batch-taking
instructions and requests refresh. Retry receipts also get this freshness check.
The lookup does not acquire category ownership, allocate stock or change results.

Prepared summaries now include `started_items`/`work_started`: a source-matching
authoritative picking line is evidence that scanning/handling really began.
Merely acquiring/releasing a section claim leaves this count zero. Consequently,
after exit, **Opened only** is separate from **Paused**. A live lease still means
In progress; upload counts keep their Partial/Completed precedence. Connection
lost is a separate lease-expiry badge. No elapsed-time guess creates a stock
reservation or releases one. Existing records were backfilled through the same
summary function, without changing order lines or physical allocations.

`store_pick_correction_history(line,before,limit)` rechecks the same active role
and branch scope and returns 25 entries by default (maximum 50), using descending
event-ID cursors and a partial `(line_id,id DESC)` index for Store corrections.
The dialog loads only on demand. Each entry shows recorded author, UAE time,
before/after Qty/outcome/batch allocation and note. It excludes actor UUIDs,
ownership proofs and expiry dates; missing batch numbers stay blank. Private
events and operation tables remain inaccessible to clients.

Verification covered real PostgreSQL transactions in disposable schemas: exact
replay without extra audit entries/allocations; receipt ownership; in-flight
write/read locking; superseded results; blank/leading-zero batches; paged history;
partial-index use; anonymous/inactive rejection; opened-only versus scanned work.
Flutter checks additionally cover lost responses, frozen retries, restart,
storage failures, duplicate clicks, conflict fencing, account/request isolation,
history pagination, narrow layout and superseded guidance. All 20 monitor tests
passed, along with scoped static analysis and the final Web Debug build. Golden previews were visually checked.
Store correction/concurrency and 9 PM ledger/Transfer regression scripts also passed.
All disposable test schemas were removed; final server checks found no retained
test schema, blocked session or confirmed-allocation mismatch.

Installed-server read-only verification: 27 branches / 54 sections, no confirmed
allocation-total mismatch and no blocked sessions at the time of the check.
Warm database execution was 4.721 ms for the monitor, 0.948 ms for history and
0.678 ms for recovery; these are sample database timings, not network or load-test
guarantees. New RPCs have empty search paths, active-role checks, authenticated
execution and revoked anonymous execution. Health advisors returned no findings.

Advisor comparison: no new security category; two expected authenticated
SECURITY DEFINER execution warnings correspond to the guarded RPCs. The new
partial index covers one previously unindexed event foreign key and initially
appears as unused because production has no Store corrections yet; retain it.
Existing unrelated findings include seven
[SECURITY DEFINER views](https://supabase.com/docs/guides/database/database-linter?lint=0010_security_definer_view)
and forty [public tables without RLS](https://supabase.com/docs/guides/database/database-linter?lint=0013_rls_disabled_in_public).
Those predate this work and require a separate scoped review; this verification
does not certify the entire project or alter unrelated access policies.

## Work-cycle and dialog follow-up

The user clarified that one work cycle runs from **9 PM UAE to 9 PM the next
day**, not calendar midnight. The existing authoritative order date names the
closing day: 27 Nov 21:00 through 28 Nov 21:00 is order date 28 Nov. The monitor
uses a pure UTC+4 helper rather than the computer's local timezone. A single
boundary timer and resume check follow the current cycle. If a branch review or
Qty correction is open, the existing cycle remains selected until that review
closes. Manually selecting a historical date pins that cycle, with a Current
cycle action to resume following. Changing cycle is a display/read operation;
it never deletes results, releases inventory, changes claims or remaps source
orders. Existing submitted results remain under their original order date.

Mobile's existing 21:00 rule was retained and given explicit boundary tests.
Login/bootstrap refresh the selected date at that moment rather than retaining
an app-initialization date from a previous cycle. The branch selector displays
the full 9 PM window and an explicit Open current work cycle action; earlier
orders remain resumable and no active picking form is switched at midnight.

The branch dialog was redesigned after the user's screenshot: raised Order
items / Uploaded / Needs review summaries, full-width counted All / Medicine /
General tabs, aligned search, result filter, refresh and Excel controls, and a
contextual upload-empty panel. The empty desktop dialog is capped at 650 px
instead of leaving an 820 px blank work area. Show all order items changes only
the result-view filter and retains the selected section; it makes no new read or
stock write. Product data, Qty correction, authorization and XLSX are unchanged.
The mobile layout scrolls controls/content without squeezing the desktop grid.

Checks cover exact 20:59:59/21:00, midnight, UTC+4 versus other device zones,
year rollover, boundary while a review is open, resume after midnight and the
compact empty-upload action. All ten monitor tests and all 50 mobile tests pass;
both scoped/root-monitor and mobile static analysis are clean.

**Approved and installed stock policy:** after the explicit user reply, migration
`20261127150213_mobile_pick_work_cycle_ledger.sql` replaced the calendar-day
freshness lookup with a private, server-derived 21:00 cycle check. The latest
APG / branch ID 68 / STORE report must have a single nonblank source hash,
complete nonfuture import timestamps entirely inside the current cycle, and a
report date within the real dates covered so far by that cycle. A nightly report
remains valid at midnight and next morning; it stops authorizing additional
units exactly at the next 21:00. Reimporting an older-dated report, future-dated
reports, mixed-source snapshots and foreign company/branch reports are rejected.

The narrow patch changes only freshness/hash lookup in reservation, confirmed
Qty increases and Store corrections. APG/STORE read metadata now references the
same snapshot. Existing global SKU/category locks, source authority, request
receipts, line revisions, stock deductions and FEFO/physical expiry stay intact.
Expiry continues to use the actual Dubai calendar date. Cycle boundaries never
clear reservations, results or allocations. A failed new reservation after the
boundary leaves already held quantities unchanged; explicit returned-unit
reductions still work. Reconciliation retains the Inventory-only public wrapper,
nonblank Transfer reference, submitted revision and matching verified snapshot
newer than the pick. Its freshness window follows the same cycle.

`work_cycle_ledger_db_test.py` verifies 22:00 upload through midnight/08:00/20:59,
exactly 21:00 invalidation and replacement, year rollover and other database
session timezones, stale/future/mixed/foreign reports, real scan/confirm/amend/
Store correction, durable allocations after invalidation, explicit returns,
reconciliation constraints and private helper grants. It compares allocator,
amend and Store-correction bodies to prove no other code changed. All writes are
confined to disposable schemas. Installed verification confirmed the real report
is accepted in the current cycle, helpers are inaccessible to clients, and the
original stock/FEFO function, claim fencing and Inventory-only Transfer wrapper
remain byte-for-byte unchanged. Security advisor finding categories are unchanged.

No new Release APK, Git push or website deployment is authorized for these
follow-ups. Existing release binaries do not contain the new UI/date changes.

Implemented locally on 27 November 2026 inside the existing Store Dashboard
sidebar (`StoreShellPage`), under **Preparation monitor**. This is separate from
the original Dashboard, Transfer Report, Product Movement, Branch Order and Stock
Check pages. Sidebar navigation scrolls on shorter screens so the new entry
does not hide existing actions. No Git push, website deployment or mobile Release
is part of this task.

## Workflow and design

The date defaults to the current 21:00 UAE work cycle. Active branches with submitted
orders appear with independent Medicine and General preparation sections. Search
matches the authoritative branch display name (including group 71) and preparer
names. Status metrics filter the displayed cards without changing totals.

- Completed: every positive authoritative product has been uploaded. Green.
- Partial complete: some products uploaded; section text says Partial Medicine
  or Partial General. Amber. The section may also still be in progress.
- In progress: an active category lease exists, with no upload yet. Blue.
- Paused: work started and the picker exited or the lease expired. Slate.
- Opened only: entered/exited without a source-matching scan/handling line. Muted blue.
- Not started: no preparation or category claim yet. Lavender.

Zero Not found and Barcode unreadable outcomes count as handled once uploaded,
as previously agreed. They remain visible in review and issue counts; the
completed state does not imply every requested piece was physically found.

The purple gradient wave header and pastel cards follow the shared dashboard
theme. The user subsequently requested more pronounced 3D cards: layered side
faces, bevels, multiple soft shadows, raised colored icons, progress rings and
two inset section panels. Perspective/lift affects only the hovered card and
returns smoothly. Reduced-motion disables movement; there are no animation loops.
Names remain black. White/transparent button text/icons are black, dark buttons
explicitly use white. Product dialogs have white backgrounds and compact wave
headers. Narrow screens use product cards rather than a squeezed desktop table.

## Live data and connection state

Installed migration: `20261127142920_store_picking_monitor.sql`.

`public.mobile_pick_monitor_status` is a small prepared summary per raw branch,
date and section, with authoritative required count, prepared/uploaded counts,
issue counts, original preparers and revision. Private line triggers update only
the relevant branch/day. Submission triggers run after the existing movement
synchronizer. Source stock/order calculations, jobs, old tables and their RLS
remain unchanged. Backfill covers recent submitted days and existing workspaces;
an uncached older day uses a bounded read of that day's authoritative order.

`store_pick_monitor(date)` combines summaries and display-only category lease
facts in one stable snapshot. It never returns owner IDs, client UUIDs or claim
tokens. Existing private lease heartbeats stay at once/minute with a 120-second
lease. Completed sections do not display connection loss. For unfinished work:

- An unexpired active lease means working.
- Explicit release means paused, preserving the last picker.
- An active lease that expired means connection lost.

This detects the absence of heartbeats, not the physical cause of the loss. A
crash, network loss or stopped app may look the same. Loss is established after
the lease deadline (up to about two minutes); it is not immediate. Stock remains
reserved. The desktop's own disconnected channel shows Reconnecting / stale data.

Realtime uses the existing private `mobile-pick-live:YYYY-MM-DD` channel, date
filters and the new summary's Postgres changes. Events coalesce for 450 ms.
The desktop observes Presence but never tracks itself as a picker. A local timer
rechecks the small summary at the next displayed lease deadline, because the
private heartbeat does not broadcast every renewal. No product/stock polling.
Timers pause when hidden, and reconnect/resume refreshes. Reads use navigation
epochs; an event during a read queues one follow-up. Authorization denial clears
the visible cached branch data. The currently open branch's product list reloads
only when its summary revision changes or the user requests it.

## Uploaded result review

`store_pick_items(branch,date)` loads all authoritative products for one branch.
Uploaded is the default view; All items and Needs review are optional filters.
The grid/card displays required and actual Qty, outcome, original preparer,
supplier for Medicine (first 18 characters with full tooltip), and last Store
corrector. Only uploaded, source-matching, unsettled results can be edited.

`store_pick_correct(line,revision,qty,outcome,returned,request_id,note)`:

1. Rechecks active Store/Inventory access, active submitted branch, current
   source Qty/category, linked uploaded result and allocation totals.
2. Uses the existing category lock/claim fence, ledger SHARE lock and global
   per-SKU advisory lock. Concurrent mobile pickers and other Store reviewers
   cannot allocate the same free units. Stale versions are PT409.
3. Reserves only an increase in FEFO order, retaining already picked batches.
   Additional Qty requires the current cycle's verified ledger, as in preparation.
   Insufficient free stock rolls back the entire change.
4. Reducing Qty requires confirmation that only the removed pieces were returned
   to the shelf. It releases only that delta. Qty zero must explicitly be Not
   found or Barcode unreadable; initial zero-issue entry remains blank.
5. Preserves the original owner and prepared_by, updates the linked result and
   line atomically, increments revision, records the corrector/time, and writes
   before/after batch evidence with the optional note. Request UUIDs are
   idempotent. No automatic blind retries after an uncertain response.
6. Shows saved Qty and additional units to take, then the total batch allocation
   before closing. Positive reconciled Transfers are not editable; zero issue
   rows are recoverable because no stock Transfer was settled for those units.

These endpoints are intentionally available to active Store and Inventory,
matching the picking application's authorization. All other roles and anonymous
callers are denied. Summary RLS is read-only. Private functions/tables remain
unavailable for direct client writes. SECURITY DEFINER functions use an empty
search path and explicit grants and perform the authorization check before data
reads/writes. Existing advisor findings remain outside this change.

## Excel

Medicine, General or Both may be downloaded for one branch. A section must be
fully uploaded. Both requires all nonempty sections to be complete and combines
their rows in the same first data sheet, with no section separators/extra columns.
It uses the same ERP `TransferItemsPage.xlsx` template as the mobile exporter.
All other ZIP parts are unchanged. `Quantity` is actual item total repeated per
batch row; `Batch Qty` is each allocation. Missing batch/date stays blank, text
codes retain leading zeroes, Qty is numeric and expiry uses a real Excel date.
Zero missing/unreadable rows are excluded; all-zero exports show a message.

The separate `store_pick_transfer_export` uses stable server authority and the
existing guarded export. It never exports local edits/drafts, changes claims,
releases stock or settles a Transfer. File names contain the display branch and
Medicine / General / Medicine and General. Browser saving uses the XLSX MIME;
native saving retains the root application's existing file-picker API without
changing its dependencies. No metadata cells, notes or summary tabs are added.

## Verification

- `mobile_order_picking/test/store_monitor_db_test.py`: real disposable schemas;
  independent progress, zero issues, manual recovery, blank/multiple batches,
  idempotency, original preparer/owner, explicit returned delta, expiry versus
  intentional exit, settled/source/Qty guards, denied anonymous/inactive access,
  exact combined positive-only output, two simultaneous reviewers sharing a SKU.
- `test/picking_monitor/`: state distinctions, authoritative group-71 naming,
  byte-identical unchanged template parts, read race, authorization/cache behavior,
  coalescing and background pause, desktop/mobile layout and correction flow,
  3D hover isolation, smooth return and reduced motion. Goldens are development
  previews, not live branch facts.
- Installed server read: 27 branches / 54 sections; one branch detail returned
  60 products. No lease proofs exposed. Anonymous grants denied. No retained test
  schemas. Business result writes were exercised only in disposable fixtures.

No native handset or external ERP import is claimed by these checks. Existing
mobile APKs receive server corrections when they restore their workspace; a new
mobile APK was neither built nor distributed for this Store page.

Final local checks: all 20 monitor tests passed, scoped static analysis found
no issues, and the main application's Web Debug build succeeded. The browser
bundle contains the exact original XLSX template. The ordinary JavaScript web
build passed; the repository still reports its existing `dart:html` limitations
for the separate WebAssembly dry run. No WASM migration was part of this task.
Security advisors add the expected authenticated SECURITY DEFINER execution
notices for the four deliberately guarded RPCs; existing finding categories are
unchanged. Their empty search paths, authorization and revoked anonymous grants
were checked separately.
