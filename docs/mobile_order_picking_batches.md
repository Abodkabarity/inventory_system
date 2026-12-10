# Mobile picking: batch reservations

## Current work-cycle rule (27 November follow-up)

The user confirmed a 9 PM UAE–9 PM next-day work cycle and explicitly approved
keeping a ledger imported during that cycle valid after midnight until the next
9 PM. Migration `20261127150213_mobile_pick_work_cycle_ledger.sql` is installed.
This supersedes earlier calendar-day ledger freshness descriptions below.
New allocations/increases use the latest coherent APG/68/STORE snapshot imported
within the current server-derived cycle; no public clock override exists. Old
or future report dates, mixed hashes and missing/future/out-of-cycle import times
are rejected. A new cycle does not release any prior reserved/submitted Qty.
Physical batch expiry still follows the actual Dubai date. The existing FEFO
function and claim fencing are unchanged. Transfer reconciliation keeps its
Inventory role, reference, revision, matching hash and newer-snapshot checks,
using this same cycle freshness rule.

The existing order-date key is the closing day: 27 Nov 9 PM–28 Nov 9 PM uses
order date 28 Nov. Mobile login/bootstrap now calculates it at login; earlier
work remains accessible through the date selector. The branch selector shows
the full cycle window and an explicit current-cycle action. No active scan or
Qty form is switched at midnight. This client follow-up is local; no new Release
APK was requested or built. The guard change is server-side and also applies
to already installed APKs using the existing guarded RPCs.

Cycle validation: `test/work_cycle_test.dart` and
`test/work_cycle_ledger_db_test.py`; UI/rollover and modal details are recorded
in `docs/store_picking_monitor.md`. All 50 mobile tests passed; all 10 Store
monitor tests passed; scoped static analysis and the Web Debug build passed.

Implemented 26 November 2026 in the separate `mobile_order_picking` Flutter app.
Backend installed in Inventory System (`rzvxjkbraufqbfhvftcy`), migration
`20261126161408_mobile_picking_fefo_reservations.sql`. No main-app release or Git
push is part of this change. Source ledger, stock calculations and existing jobs
are unchanged.

**Release build hold:** the user explicitly instructed on 26 November 2026 not
to create a Release version until requested. Verification built a local Debug
APK only. Do not run a Release build or distribute a Release artifact implicitly.

The user subsequently explicitly requested the current **Release APK** on
26 November 2026. This authorizes a local Android APK build of the reviewed
batch/completion changes. It does not request a Git push or app-store publication.
The existing Android release signing configuration uses the project's debug
key; no production signing key has been configured or changed by this task.

Release APK built successfully on 26 November 2026 with `flutter build apk
--release --no-pub` (66.2 MB). Android package
`com.alainpharmacy.mobile_order_picking`, version `1.0.0` / code `1`, minimum
Android API 24, ARM64/ARMv7/x86_64. Signature verification passed with the existing
project key (APK v2). Artifact SHA-256:
`22c682f021d6d60f6180c03ef4f627b49657ed494c3267a9b4a61f051ce25b78`.
Delivery copy:
`outputs/mobile_order_picking/mobile_order_picking-release-20261126-22c682f0.apk`.

Follow-up `20261126161901_mobile_picking_result_metadata.sql` retains the existing
source ID and item barcode fields in uploaded results. The batch logic is unchanged.

Follow-up `20261126163436_mobile_picking_completion_outcomes.sql` adds explicit
not-found results and server completion timestamps. The reviewed FEFO allocator
is retained behind a private dispatcher; the public RPC keeps its same signature.

## Picker workflow

1. Choose the order date, branch and picker name, then Medicine or General.
2. Tap a product: the original full-screen camera opens immediately, retaining
   its black surface, torch and white item panel. A detected wrong barcode keeps
   the camera open and shows a 5-second red SnackBar with bold white text.
   It opens no Qty dialog and makes no reservation. Empty detections show no notice.
3. A matching scan makes one `scan_reserve` RPC. The server validates the barcode
   again and atomically reserves the authoritative order Qty in FEFO order.
   The returned reservation is used immediately to open the form, without a second
   read, manual Reserve button or polling loop.
4. The compact white form shows a larger product name, total Required Qty, then
   each actual reserved batch and its Take Qty. Numbers retain leading zeros;
   missing batch numbers remain blank. Expiry dates and other pickers' free-stock
   tables are not shown. Unknown expiries are last; expired pools are excluded.
5. Unconfirmed Actual picked Qty starts empty, including reserved resumes. A
   rescanned positive confirmed item preloads its prior Qty for amendment before
   upload. For the initial confirmation, the picker enters the blank Qty and
   presses Confirm Qty. One `confirm_pick` RPC atomically trims unused Qty from
   the final batches and confirms the already-scanned barcode. Any failure rolls
   back the trim too. Return unused physical units before confirming a smaller Qty.
6. The form closes after server success; the result updates the list immediately
   from that response, without a post-save reload. In-flight older reads/responses
   cannot overwrite a newer local server revision. A network failure never fakes
   a successful completion; Check saved status recovers an unknown response.
7. Upload completed items as before. Each item upload is atomic, resumable and
   deduplicated. Reservations survive upload until explicit Transfer reconciliation.

**Camera issue buttons:** Barcode unreadable records a separate purple zero-Qty
outcome; Not found records a red zero-Qty outcome. Neither requires a matching
scan or opens the quantity form. If an older reservation exists, explicit returned-
stock confirmation is required before the server releases it. A successful re-scan
can reopen an unuploaded issue safely. Uploaded issue records remain completed.

**27 November correction / release hold:** these scan-first changes and unreadable
outcomes supersede the earlier manual-reserve UI. Backend migration:
`20261127092114_mobile_picking_scan_first_flow.sql`. The user explicitly renewed
**no Release build until a new request** on 27 November. The historical 26 November
APK above does not contain this correction. No new Release build is authorized.

Both camera issue buttons have equal width, 68 px height and the same shape.
Each opens its own white confirmation dialog with Cancel before recording any
outcome. Barcode detection is ignored while that question is open, so a capture
cannot navigate away behind the confirmation. Cancel stays in the camera and
makes no server request. A prior physical reservation additionally requires the
existing returned-stock confirmation before any stock can be made available.

### Completion colors and list order

Unfinished items remain above completed items, retaining their original product
order. A reservation alone is unfinished. After the matching scan, entering actual
Qty and successfully confirming on the server, the dialog closes and the item moves
to the end of the list. Completed items follow their server completion time;
the newest completed item is last. Upload/reconciliation does not reset that time.

- Green: full requested Qty.
- Orange: positive picked Qty below the requested Qty.
- Red: **Not found**, explicitly recorded with picked Qty zero and no barcode.
- Purple: **Barcode unreadable**, a separate zero-Qty scan issue, not prepared stock.

The **Not found** button works without an existing reservation or available stock.
If there are reserved/physically picked units, the picker must explicitly confirm
all of them are back on the shelf. The server atomically releases those allocations
and records the not-found outcome, using the same item lock, owner/version checks,
request idempotency and active authorization. Offline/failed requests never mark
the item completed locally. Other branches' reservations are unaffected.

Not-found results upload as `not_found=true`, `picked_qty=0`, `is_matched=false`,
with no scanned barcode. They require no physical Transfer or stock reconciliation.
Unreadable results instead retain `barcode_unreadable=true` and `not_found=false`.
Both preserve their server completion timestamps across upload.
The completed order line remains protected against duplicate picking. Before
upload, Return & release can reopen a not-found item; a new reservation clears
its completion flag/time and brings it back to the unfinished section.

The form shows its own committed reservation, using the successful scan response.
There is no eight-second polling loop or extra stock table in the form. Each
new allocation rechecks stock under the item lock. No expiry, picker name or available Qty supplied by a phone
can override that calculation.

Closing the app/dialog, navigating back, signing out, losing connectivity or
uploading results **does not release stock**. A picker may already have removed
physical units. Resume using the same authorized account, exact picker name,
order date, branch and category; the date selector supports earlier orders.
**Return & release** requires explicit confirmation that no units were taken or
all reserved units are back on the shelf. Confirmed picks can be returned this
way; uploaded picks require Inventory reconciliation.

## Inventory transfer reconciliation

The source is an ERP snapshot, not a transfer event stream. There is no reliable
link between a mobile reservation and an ERP batch transfer in the supplied
table. Therefore a report refresh, a clock, a stock decrease, or an upload alone
must never silently release the reservation: doing so could let another picker
take the same units before the ERP deduction appears.

After posting the actual Transfer in ERP and importing a newer STORE ledger
that includes its deduction, an active Inventory user can open their uploaded
item and choose **Record posted Transfer**, enter the real Transfer reference,
and explicitly confirm it is represented by the refreshed ledger. Store users
cannot perform this action. The server requires the exact line revision and
the displayed ledger hash, plus a current-day snapshot imported after upload.
It then ends the additional mobile deduction, retains every batch allocation
and audit event, and keeps the original order line completed to prevent repicking.

Inventory can also reconcile another picker's line through the guarded
`mobile_pick_reconcile(p_line_id,p_revision,p_transfer_reference,p_ledger_hash)`
RPC after reviewing the transfer evidence. Normal clients cannot write to the
private tables. Do not mark a transfer reconciled merely to clear a shortage.

Until explicit reconciliation, reservations are deducted conservatively from
the latest snapshot, including after a new report date/hash. This can temporarily
understate free stock after ERP already deducted a transfer. It prevents premature
reuse; the supplied batch snapshot cannot safely resolve that ambiguity by itself.

## Server guarantees

- `mobile_picking_private` holds order lines, allocations, request receipts and
  before/after audit events. RLS is enabled; no browser/mobile table access exists.
- Every public RPC checks `auth.uid()` against active `app_users` with Inventory
  or Store role. Reconciliation additionally requires Inventory. Public/anonymous
  execute grants are revoked. Fixed empty search paths and qualified objects are
  used throughout. Definer wrappers are intentional: the ledger/private tables
  are not exposed to client roles.
- A transaction advisory lock on APG/STORE/item serializes reservations across
  **all branches, dates and pickers**, including blank batch pools. SHARE locking
  the source ledger prevents its DELETE/INSERT snapshot replacement from crossing
  an allocation transaction. Locks/timeouts are bounded (5/15 seconds).
- Available Qty is the net sum of **all** source `actual_qty` rows in a batch,
  including negatives, minus active mobile allocations. Positive rows are never
  summed in isolation. Grouping uses trimmed batch text, with blank/null unified;
  the earliest known expiry of a batch pool determines FEFO, unknown expiry last.
  A pool with a known expired earliest date is excluded conservatively.
- Order quantities/category are derived from authoritative daily-order movement
  and detail rows. Revision checks reject stale mutations with `PT409`, with no
  blind write retries. A UUID request receipt makes identical transport retries
  idempotent. The server validates scanned barcodes against catalog/daily-order
  candidates, using the same whitespace/case/`.0` normalization as the app.
- Reservations require today's Dubai ledger. The operational order date may be
  tomorrow after 9 PM; the physical stock still comes from today's report.
  **The ledger importer must be run daily**; this change does not schedule it.
- Each order item can have only one active owner. Legacy uploaded items block
  new picking until reviewed. Old local scans/queued uploads are retained on
  device but are not accepted as server reservations or silently replayed.
- Direct authenticated writes to the two old mobile result/session tables were
  revoked to prevent bypass by older apps. Existing rows/report reads remain.
  **Update all picking devices before using this workflow.**
- Shared group-71 branch formatting is mirrored from
  `lib/core/utils/store_branch_identity_registry.dart` into the standalone app's
  `lib/core/store_branch_identity_registry.dart`. Metadata is awaited before
  displaying the loaded branches; raw identities stay in queries and writes.

## Verification

27 November scan-first verification: all 15 Flutter tests passed and analyzer
reported no issues. Tests cover camera-first navigation, non-reserving mismatch notice, one
reserve call and one confirmation call, no extra form reads, blank Qty, red/purple
outcomes, equal 68 px camera buttons, both confirmation/cancel paths, suppression
of detections behind confirmation, explicit stock return and failed-write safety.
Mobile form/camera previews are saved under `mobile_order_picking/test/goldens/`.
The Debug APK compiled successfully. No new Release was built; the historical
Release hash above remains unchanged.

`test/verify_live_scan_flow.py` verified installed barcode/freshness guards and
unreadable result/upload persistence inside an explicit rollback. Its issue RPC
round trip was 229 ms in this environment; this is not a device/network latency
guarantee or a measurement of actual allocation against a current-day report.
The live ledger was still dated 26 November, so positive reservation correctly
requires importing the 27 November snapshot before that day's live picking.
The isolated integration test passed atomic scan reservation, barcode rejection,
resume/idempotency, atomic trim/confirmation, distinct unreadable persistence and
two truly concurrent 10/5 allocations from a shared 15 units. No test picks remain.

- `flutter analyze --no-pub`.
- `flutter test --no-pub`: scanner matching, blank Actual Qty on reserve/resume,
  lost-response recovery, offline failure, explicit return confirmation, group-71
  naming, blank batch identifiers and mobile/wide visual snapshots. Test fonts
  load from the local Flutter SDK rather than embedding new runtime assets.
- `python -u mobile_order_picking/test/batch_reservations_db_test.py`: executes
  the real migration in two disposable isolated schemas; it never inserts test
  rows into business tables. Covers FEFO/splits, partial shortages, leading zeros,
  blank/unknown/expired pools, duplicate negative/zero stock rows, revisions,
  owner conflicts, lost-response idempotency, barcode normalization, restart,
  upload deduplication, refresh survival, reconciliation and denied access.
- True simultaneous database connections reserve 10 and 5 from a shared 15,
  never 20; simultaneous claims on one order item have exactly one winner.
- Live installation read-back verified RLS, execute/direct-write restrictions,
  zero test reservations and the unchanged 12,298 source rows/file hash.
  `python -u mobile_order_picking/test/verify_live_batch_backend.py` also executes
  the installed reserve/confirm/upload sequence against real source/result types
  in a transaction that is always rolled back; no test picks survive.
- Advisor review added only expected private-table no-policy INFO notices and
  the intentionally authenticated, guarded definer-RPC warnings; no new ERROR.
  See [private table/RLS guidance](https://supabase.com/docs/guides/database/database-linter?lint=0008_rls_enabled_no_policy)
  and [authenticated definer function guidance](https://supabase.com/docs/guides/database/database-linter?lint=0029_authenticated_security_definer_function_executable).

## Retirement / change safety

Do not drop/release outstanding allocations or re-enable legacy direct writes
while stock is physically being picked. Review active lines and Transfer
evidence first. Preserve the audit history and original ledger snapshots.


## 27 November: live directory and category handoff

Installed migrations:
- `20261127093332_mobile_pick_submission_day_fix.sql`: one-line weekday repair
  in `sync_product_movement_for_branch`, using `p_run_date` instead of
  `current_date`. An after-9-PM submission for the next order day now creates its
  existing daily-order movements. No reorder mathematics or schedules changed.
  Existing submitted eligible orders with no daily movements were synchronized;
  Damac Hills - DXB / 27 November has 177 rows, total Qty 456.
- `20261127095314_mobile_pick_branch_workspace.sql`: private category claims,
  handoff audit/provenance, guarded picking entry and read-only live metadata.

Branch entry publishes display-only Presence (branch/date/picker) to the private
`mobile-pick-live:YYYY-MM-DD` channel. Selecting Medicine or General acquires that
section exclusively; another picker can simultaneously acquire the other section
in the same branch. Presence never authorizes writes and contains no client/claim
proofs. Active Store/Inventory checks apply to directory, claims, picking and
Realtime authorization. Public status rows contain no proof IDs and cannot be
written by clients.

The client keeps a private per-install UUID and receives a server-generated
claim UUID. Every batch read/write uses `mobile_pick_batch_claimed`; the old
public entry also checks the transaction-local proof, preventing older clients
from bypassing section exclusion. The server holds a shared lock on the claim
through each batch transaction, so release/takeover cannot race a former owner's
write. Category acquisition/release uses its own advisory lock and row lock.
Stock allocation retains the existing independent cross-branch per-SKU lock.

Exit from a section/branch, logout or app background sends immediate release.
An unexpected disconnect expires within 120 seconds of its last private renewal;
one tiny private-row heartbeat is sent per minute only with an open foreground
section. Heartbeats do not update public metadata or broadcast. Explicit exit
returns to category selection; resume does not automatically take a section back
from a colleague. Late acquisitions and late UI responses are fenced.

Releasing a section does **not** return or free batch stock. A successor adopts
its nonreleased lines atomically, increments revisions, and restores the same
allocations, confirmed Qty, issue colors, timestamps and uploaded result links.
Original per-item `prepared_by` stays visible and is retained on upload even if
another picker uploads it. A pending Actual picked Qty field still opens blank.
The existing explicit stock-return and Transfer reconciliation rules remain.

`mobile_pick_directory` reads submitted active branch metadata, authoritative
branch groups and current category status only. New submit/status events are
coalesced for 300 ms before one small directory read; they never reload order
products. Presence synchronization updates names locally. Reconnect performs a
small directory resync. A single delayed resync after Presence changes handles
expired abandoned leases, without a recurring directory polling loop. Exact
network delivery time depends on connection; this reduces load but is not zero
server/network work.

Verification:
- `category_handoff_db_test.py`: disposable-schema integration, true concurrent
  category acquisition, independent sections, shared saved work, stale/null proof
  denial, lease expiry, original preparer, read-only status RLS and inactive denial.
- `live_workspace_test.dart`: metadata refresh without product reload, section
  exit/resume/background, late acquisition and responsive In process badges with
  group-71 labels. Mobile visual: `test/goldens/category_in_process.png`.
- Existing FEFO/scan/outcome integration suite still passes, including simultaneous
  stock allocation. Live installed directory/auth and scan/upload checks pass;
  every verification business write is rolled back.
- Security advisor changes are expected: two deliberately inaccessible private
  RLS tables with no client policies and three guarded authenticated RPCs.
- Debug APK built successfully. No new Release build or publication.

At verification the newest ledger was still 26 November while today was
27 November. New positive reservations correctly require a fresh daily ledger;
this safeguard was retained. No-stock/unreadable outcomes remain independently
recordable through their existing guarded paths.


### Temporary scan notices (27 November follow-up)

The user replaced the earlier silent-mismatch instruction: an actually decoded,
nonmatching barcode now shows `Barcode read, but it does not match this product.`
in a red floating SnackBar with bold white text. It sits above the item panel,
retains the camera, and never reserves stock or opens Qty. A matching barcode
wins even if the same capture contains a wrong one. Blank detections produce no
notice. A camera-local messenger is cleared on match or issue confirmation;
repeated frames do not queue notices or keep the same warning visible.

All SnackBars and the formerly persistent top notification banner expire after
5 seconds. A newer message replaces queued SnackBars; an old banner timer cannot
clear a newer message. Inline form validation and live section status remain
ordinary UI state. Tests cover colors, font weight, expiry, burst suppression,
blank captures, match priority and the newer-message timer. Visual verification:
`test/goldens/scanner_wrong_barcode.png`. No Release build was requested.

Only In progress appears inside a small green badge; branch and picker names
remain black. In the branch selector the picker name sits below the branch and
the compact badge sits beside it. Medicine/General keep picker names outside
the green badge too. This is display-only and does not change category claims.

Medicine item cards show `Supplier:` below the name, truncated to the first
18 characters using the same rule as `PrintService` in Store Dashboard. A tooltip
retains the full supplier. Empty suppliers omit the row; General is unchanged.
The existing fetched/cached supplier is reused, with no new server request.


## Release APK requested 27 November 2026

The user explicitly requested the current Release APK and then asked to continue.
Built version 1.0.1+2 using `flutter build apk --release --no-pub`.
Artifact: `outputs/mobile_order_picking/mobile_order_picking-release-20261127-v1.0.1-8f5d7df8.apk`
Bytes: 69917176; SHA-256: `8f5d7df89808e99245391b0e35c043da076f3693de023497a2d1d50ca1cef841`.
The existing project Android Debug signing key was retained; APK v2 signature
verification passed. Package: com.alainpharmacy.mobile_order_picking; minimum
API 24, target API 36, ARM64/ARMv7/x86_64. Release has no debuggable flag.
Analysis passed and all 21 current Flutter tests passed. This local artifact
includes the latest 5-second notices, green In progress-only badges and the
Medicine supplier first-18-character display. No Git push or store publication.

Disclosed limitations remain: a submit event during an in-flight directory read
can be dropped until a later refresh, and a delayed restore can replace the
displayed state after reopening a category. These two extra review checks had
failed; they were not part of the 21 passing current-suite tests. Server owner,
claim and revision guards remain. The ledger current-day date restriction was
not changed for a next-morning shift. Future releases require explicit requests.


## 27 November Release camera failure and broader regression review

User screenshot: camera startup failed with `l4.d l4.c.a(h4.c)` on a null
receiver. The exact 1.0.1 R8 mapping resolves this to the ML Kit barcode client
factory. Its `usage.txt` explicitly lists the removed public no-arg constructor
of `BarcodeRegistrar`; the APK DEX check also fails for all three reflective
ML Kit registrars. The package's 7.2.0 consumer rule is only
`-keep class com.google.mlkit.* { *; }`, which does not protect nested packages.
Upstream broadened this to `com.google.mlkit.**` and also keeps the internal
barcode implementation. References:
- https://github.com/juliansteenbakker/mobile_scanner/blob/master/android/proguard-rules.pro
- https://github.com/juliansteenbakker/mobile_scanner/blob/master/CHANGELOG.md
- https://developer.android.com/topic/performance/app-optimization/add-keep-rules

The app now adds those package-specific keep rules in
`android/app/proguard-rules.pro`, wired into its existing Release configuration.
R8 stays enabled for the rest of the app. Dependency versions and signing key
remain unchanged. Replacement version: 1.0.2+3, within the repair of the requested
Release APK. No database function, source ledger, reorder calculation or job was
changed during this review.

Additional confirmed client problems fixed:
- Submit/status events received during a directory request now queue one small
  follow-up resync rather than being dropped; no full product reload or polling.
- Old restore responses and old errors are rejected after a section exit/reopen;
  navigation epoch, exact claim ID, latest read ID and newer writes are checked.
- Two concurrent restores keep the latest request even when the first finishes
  last. Removing a branch from a live directory clears an invalid selector value.
- Background while saving the picker name cannot later enter the branch or issue
  a stale product read. Duplicate background notifications are ignored.
- Leaving/losing a section closes all open scanner/Qty routes and fences their
  callbacks and commands; a stale dialog cannot act under a new section claim.
- Fresh server data is retained if local cache storage fails. Server auth errors
  still cannot fall back to cached data. Directory/restore requests have bounded
  timeouts. Existing business writes are never blindly repeated on failure.
- Camera startup/permission/unavailable failures use short, understandable
  messages and Retry camera instead of exposing native exception details.
  Flashlight failure is handled. Technical camera failure never marks an item
  Not found or Barcode unreadable automatically.

Verification coverage:
- `flutter analyze --no-pub`: clean.
- `flutter test --no-pub`: 33 tests pass, including seven new workspace race and
  lifecycle tests and five camera/cache recovery checks.
- Disposable database FEFO/scan/outcome tests and category handoff tests pass,
  including true simultaneous requests, stale versions, explicit stock return,
  preserved reservations through ledger refresh, original preparer and RLS.
- Live installed read/auth/scan-issue/upload verification passes; writes roll
  back and test schemas are dropped. No business test rows are retained.
- `test/verify_release_scanner.py` parses the actual APK's DEX, verifying all
  three public no-arg registrar constructors; a successful Gradle build or
  a preserved class name alone is insufficient. It rejects the affected 1.0.1.

No Android phone is connected through ADB and no emulator AVD is installed here.
Therefore physical preview, autofocus, flashlight and permission interaction on
specific phone hardware have not been exercised by this review. Widget tests
simulate the camera feed; they do not count as native camera tests. The corrected
APK still needs a scan on the user's handset. Do not claim every possible device
fault has been excluded.

The current-day ledger freshness requirement and explicit Transfer settlement
remain unchanged. A late-night report for the preceding day is still rejected
for new next-morning reservations; changing shift validity requires an explicit
business-rule decision. Existing reservations remain durable.


Corrected Release artifact verified: `outputs/mobile_order_picking/mobile_order_picking-release-20261127-v1.0.2-545b9fb8.apk`.
Bytes: 70212388; SHA-256: `545b9fb8318220a89b078c15880ac35da24ce23130a61ba3a55be86b426a5578`. All three public no-arg ML Kit
registrar constructors are present in the actual DEX; APK v2 signature verified
with the same signing certificate as 1.0.1. Version 1.0.2 / code 3; minimum API
24 / target 36, ARM64/ARMv7/x86_64; no debuggable flag. The 1.0.1 artifact metadata
is marked superseded because its camera failure is confirmed. Use this replacement.


## Compact picking list cards (27 November follow-up)

The user requested removing batch panels from list cards because the completed
cards were too tall. The list now uses a two-line large name with full-name
tooltip, first-18-character Medicine supplier, smaller glowing Required Qty,
compact outcome/preparer row and one-line code/barcode. The large leading
status tile is replaced by a small outcome icon. Batch allocations remain in
the post-scan Qty dialog with their existing highlights. Data, FEFO, server
reservations, completion colors/order and scan-first navigation are unchanged.
No Release build is included in this UI change.


## Compact-card Release APK requested 27 November 2026

The user explicitly requested a new Release APK after the compact-card change.
Built 1.0.3+4 using `flutter build apk --release --no-pub`.
Artifact: `outputs/mobile_order_picking/mobile_order_picking-release-20261127-v1.0.3-bb9064aa.apk`.
Bytes: 70212388; SHA-256: `bb9064aa8de2cdd094f62385be39a44af0a24c9ef78ddbb9c54898f9f203f5ef`.
Analysis is clean; all 33 Flutter tests pass. The actual APK DEX retains all
three ML Kit registrar public no-arg constructors. Signature verification passed
with the unchanged project key (APK v2), version/code confirmed 1.0.3/4, with
no debuggable flag. No Git push, store publication, offline implementation or
ledger freshness/Transfer rule change. Native camera hardware was not tested.


## Amend confirmed picked Qty after re-scan (27 November)

Installed migration `20261127120611_mobile_pick_amend_confirmed_qty.sql` adds a
private `amend_pick` routine to the existing claimed dispatcher. On a successful
re-scan of a positive confirmed line before upload, the dialog shows its saved
Qty in the editable field (an explicit user exception to initial blank Qty).
The picker enters the new TOTAL, not merely the additional units.

Update Qty is one guarded server transaction. It checks the active section
claim, exact owner/picker, scanned barcode, revision and current authoritative
order Qty/category. It retains all existing physical batch allocations. An
increase reserves only the difference from currently free FEFO pools using the
same APG/STORE/SKU advisory lock and stable source SHARE lock as other branches.
If the full difference cannot be reserved, the entire amendment rolls back,
including tentative allocations, revision and completion time. Existing positive
Qty cannot be edited into a zero/issue result or beyond the required Qty.

A reduction lists the removed units from the last allocated batches and requires
explicit returned-stock confirmation. It trims only that difference and keeps
the earliest original batches. Initial confirmation still trims unused reserved
units using its established workflow. Uploaded/reconciled results cannot be
amended through this action; Transfer reconciliation remains separate.

Successful amendments retain confirmed status, update completion/provenance via
the existing trigger, and record before/after audit and request receipt. Identical
request replay is idempotent; stale versions and lost ownership are rejected.
No local success is shown for a failed/uncertain write. The dialog stays open
with the updated full batch allocation after saving, so extra batch instructions
remain visible; Close applies that server response to the list without a reload.
The list becomes green when the new total meets Required Qty.

Verification: 36 Flutter tests pass (previous-Qty preload, increase/save display,
returned-delta confirmation/cancel, upload read-only and failed save). The new
`amend_pick_db_test.py` tests actual guarded SQL in disposable schemas, including
FEFO difference-only allocation, idempotency, stale/wrong-barcode rejection,
shortage rollback, concurrent two-branch increase against the final unit,
explicit returned Qty, uploaded/released-claim rejection and denied private
calls. Installed function/dispatch/grants were read back; security advisor counts
are unchanged. No test schemas or business test rows are retained. Debug-only
verification; no new Release APK was requested or built for this feature.


## Persisted branch/section upload milestones (27 November)

Installed `20261127122631_mobile_pick_branch_completion.sql` adds server-derived
completion metadata. `public.mobile_pick_branch_completion` is keyed by raw
branch and movement_date and stores section required counts, complete/partial
flags, completion_status, completion time, final picker and revision. Existing
`mobile_pick_category_status` gains is_completed/is_partially_completed,
required_items, completed_at and completed_by. Active Store/Inventory can read;
client writes/private maintenance calls are denied. No main Store Dashboard UI
was changed or published: these rows are available for its future integration.

The UI labels are Partial Medicine, Partial General, Partial Medicine & General,
Medicine completed, General completed and Fully completed. One complete section
plus a partial other section shows both labels. Branch/picker names remain black;
partial is amber, completion blue, and existing In progress stays green. A notice
includes the authoritative formatted branch name after Upload and when live
completion state changes. Branch/category selection retain the badges across
restart. Uploaded-only sections show Uploaded on the disabled upload button.

A private AFTER status trigger updates these metadata inside the same transaction
as each successful upload. It compares all positive daily-order movement products
with uploaded/reconciled private lines having the same category and expected Qty
and a result ID. Not found, unreadable and short Qty count after upload. No submit
or zero uploaded products is pending; a proper subset is partial. Completion is
independent of browsing leases and happens immediately at final upload, including
old mobile clients. Opening/closing an uploaded section cannot clear its completion.
No metadata update is written on each intermediate product if the milestone flags
are unchanged. Existing category-status Realtime notifications refresh the small
branch directory; no product polling or new recurring server job is added.

The branch milestone uses a per-branch/date transaction advisory lock, so final
Medicine and General uploads may happen simultaneously without losing the full
completion state. Stock locks/reservations, outcomes, ERP and Transfer workflow
are untouched. Metadata refresh never takes row locks on source products or other
picker lines. A partial covering index bounds authoritative reads to branch/date;
the previous plan scanned 6,664 historical branch rows (848 blocks) for 60 current
products, measured at 39.4 ms cold. Completion queries reuse the existing daily
order primary-key lookup for classification and add no stock scans.

The zz_mobile_pick_submission_completion trigger runs after the existing
trg_order_submission_product_movement synchronizer, recalculating only an existing
mobile workspace's metadata on a submitted order. A new item/changed expected Qty
invalidates stale completion. A nonempty branch with only one required section
can finish; an entirely empty branch cannot be marked complete. Backfill considers
only existing uploaded mobile workspaces and does not scan the global branch roster.

Verification: 40 Flutter tests pass; completion tests cover persisted notices,
identity formatting and mixed partial/finished section UI. The disposable-schema
branch_completion_db_test.py tests section and full completion, zero/short outcomes,
stable timestamps/revisions, changed/resubmitted orders, partial Medicine/General/
both, empty sections, simultaneous final uploads, read-only RLS and directory.
Live read/auth/scan-issue/upload tests run inside rollback, leaving no business test
rows. SQL functions, trigger, RLS and new index were read back. Debug-only build;
no new Release version has been built for the amendments or completion statuses.


Installed completion verification: the branch/date read returned 60 products in
0.187 ms with 32 shared buffer hits and zero reads after the scoped index (warm
cache; this is a local measurement, not a device/network guarantee). Security
advisor counts are unchanged. No test schemas, verification category claims or
verification result rows remain. Final display composes `General completed ·
Partial Medicine` or `Medicine completed · Partial General` when applicable, with
both-section partial text explicit. The last label refinement passed targeted
widget tests and analysis; no Release APK was built.
# ERP Transfer Excel export (2026-11-27)

The category selection page provides independent Medicine and General Excel
buttons per selected branch/day. A button becomes available only after that
section is fully uploaded. The other section may still be pending or partial.
The file is named `<display branch> Medicine.xlsx` or `<display branch> General.xlsx`,
including the authoritative group-71 prefix once. The Android system Save dialog
lets the user choose where to store the XLSX. Cancel does not claim success.

`assets/TransferItemsPage.xlsx` is an unchanged copy of the supplied ERP template.
The writer changes only the first sheet's data rows. The header row, styles,
relationships, shared strings, widths, margins and the two original empty sheets
stay intact. There are exactly six fields in the existing order:
`Item Code`, `Quantity`, `Description`, `BatchNo`, `Expiry Date`, `Batch Qty`.
There are no added titles, metadata, notes, totals or columns. Text codes retain
leading zeroes; Qty cells are numeric and expiry is a numeric Excel date using
the template's `dd/mm/yyyy` format. Missing batch and expiry cells stay blank.
Rows grow beyond the template's 1,000 reserved rows without truncating data.

Each positive uploaded item has one row per physically picked batch. `Quantity`
repeats its actual uploaded total on those rows; `Batch Qty` records each batch's
share, and the shares must sum to the total. Short positive picks export their
actual Qty, never the requested balance. Not found and Barcode unreadable with
zero Qty remain tracked in picking results but produce no transfer row. An
all-zero section displays a message instead of saving an empty import workbook.

Installed migration: `20261127132925_mobile_pick_transfer_excel_export.sql`.
The read-only stable RPC validates active Inventory/Store authorization and an
active submitted branch order, then uses one server snapshot to validate every
current positive authoritative section item against submitted/reconciled lines,
exact expected Qty, linked uploaded results and allocation totals. A partial or
changed order is PT409. Export sorting follows existing section print fields,
then expiry/batch within each item. No SKU polling, claim acquisition, stock
release, settlement, audit/result writes or ledger reads occur during export.
Stored allocation expiry survives ledger replacement. Saving the XLSX is not
evidence of a posted ERP Transfer; reconciliation remains a separate guarded step.

Validation: `transfer_export_db_test.py` exercises real disposable schemas for
split batches, partial/completed sections, blank batch/date, zero issues, source
changes, allocation mismatch, ledger replacement, read-only behavior and denied
anonymous/wrong-role/inactive access. Dart workbook checks compare every unchanged
ZIP part byte-for-byte, inspect exact header/style/types, escaping, dates, totals,
file naming and exports beyond 1,000 rows. Widget checks cover enabled sections,
one request per tap sequence, temporary messages, no claim acquisition, stale
source rejection, all-zero results and canceled saves. Sample output was read
back independently and rendered alongside the source. Native handset saving and
the external ERP import still require device/system verification. Debug only;
the existing 1.0.3 Release APK does not contain this feature.

All 49 Flutter tests passed and static analysis was clean. The installed RPC's
stable snapshot setting, empty search path and anonymous/authenticated grants
were verified. Security advisors add the expected authenticated-executable
SECURITY DEFINER notice for this new guarded endpoint; the existing findings are
unchanged. Anonymous execution is revoked, and the function performs the same
active Inventory/Store check before any branch/result read. Original template
SHA-256: `4a0799443e83035763d5431633187055e46ff359c1462a68d3dcf2bb19909c83`.

File saving pins `file_picker 13.4.1` and its resolved platform dependencies.
Use its current `saveFile` API with bytes, filename and the XLSX MIME type; it
returns the saved URI or null on cancellation and writes on all target platforms.
The older 8.3.7 attempt failed native AAR metadata checks because it compiled at
Android 34 while its lifecycle dependency required 36. No Gradle/pub-cache
override or scanner dependency change was used to resolve this incompatibility.
The final Android Debug build succeeded and its bundled template SHA-256 matches
the user's original file. All 49 tests and static analysis passed again with the
final file-saving dependency. No Release build or Git push was performed.
