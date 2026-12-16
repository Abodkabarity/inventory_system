# Project instructions

## Readable compact Store cards and report cleanup publication — 2026-12-16

- User explicitly requested publishing remaining font/spacing/report changes to
  master. Content-sized rows/sections remove the fixed-height gap, detail text is
  larger/heavier/darker, and optional offline handoff/verifier details stay visible
  across 390/1024/1460px normal/1.4 text. Existing action/finish/filter/sort guards
  remain. All 66 Store tests passed with one existing skip; scoped analysis clean.
- Time Excel starts at row 1 with Item QTY header; filters/freeze/styles preserved.
  Issues Excel has an empty editable Note column, with matching header/borders and
  filter scope. Independent workbook checks passed. No new backend migration,
  request/polling, business write, APK or version change accompanies this push.
- The user-requested prior 5-preparation/1-scanner disconnect is already complete;
  publishing these files must never repeat it or disconnect newly opened sessions.
  No batch allocations or saved results were cleared. Private backup/receipt stays
  local under outputs/disconnect_current_sessions_20261216/.
- Preserve both publication guards, protected features, workflows and original
  shared index. Publish only this scoped follow-up; no deployment wait. Details:
  docs/store_report_layout_followup_20261216.md and
  docs/store_typography_session_disconnect_20261216.md.


## Section timing and operational Excel reports — 2026-12-16

- User requested preparation/scanning minutes per section, separate time/issues
  Excel reports, status-colored bordered workbooks and a wider polished search/
  report toolbar, before the pending authorized master push. Both reports follow
  the displayed order date. One row per nonempty section in time report; uploaded
  Not found/Partially prepared/Barcode unreadable rows in issues report, with
  branch/section/product/order/prepared quantities, preparer and order date.
- Elapsed time includes pauses/offline/upload wait; stages may overlap. Prep uses
  earliest section acquire and full-upload completion. New scans record private
  scan_started_at; old/working sessions without a real start show Not recorded.
  No guessed backfill. Leave/resume with saved counts keeps start; empty reset
  clears it. Counts on offline devices remain absent until synced.
- Installed 20261216095449_store_section_work_times and
  20261216095809_store_preparation_issues_report. Do not reapply. Monitor enrichment
  preserves finish hashes; one new Store-only on-demand issue read, no per-scan
  calls/polling/workers. Private trigger helper revoked, new RPC anon/scanner denied.
  467 unrelated functions, 259 policies, monitor ACL/owner and 19 business-table
  fingerprints preserved. No real preparation/scan/count/stock/approval/export writes.
- All 60 Store tests passed (one existing skip), analysis clean, independent
  openpyxl validates colors/borders/filters/frozen headers/numeric minutes/exact IDs.
  Disposable SQL fixtures rolled back; post-commit server readback passed. Observed
  monitor/issues reads ~226ms. Reviewed 390/1460px toolbar/time layouts and goldens;
  web Release build passed. No new mobile APK. Source synced with baseline guards,
  original index/protected features unchanged. User requests master push and stop
  after readback without deployment wait. Details: docs/store_section_reports_20261216.md;
  evidence: outputs/section_durations_20261216/.


## Preparation stage order publication — 2026-12-16

- User authorized scoped master push without deployment wait. Metric cards follow
  preparation, scanning, review, partial completion, completion and exported stages.
  Partially completed means one export-ready section with another unfinished;
  Review required retains priority. Both export and Finish branch stay locked until
  every nonempty section is fully uploaded, verified and approved for export.
- All 56 Store tests passed with one existing skip, focused analysis clean.
  Tested 390/1460px ordering/filtering and partial-completion finish/export gates;
  reviewed monitor and scan-review backdrop goldens. No backend/business writes,
  new requests/polling, mobile version change or APK. Keep protected features,
  workflows and original shared index unchanged. No deployment wait.
  Details: docs/preparation_stage_order_20261216.md.


## Unreadable marker without Qty — 2026-12-16

- User reverted the quantity dialog after manual Barcode not readable. Record
  the existing zero unreadable issue directly, distinct from Not found. Valid
  manual barcodes still use normal preparation. Store review, retained stock,
  existing positive unreadable history/receipts and scan finish guards remain.
- Scoped mobile/Flutter web entry source passes all 156 mobile tests and full lib
  analysis. No backend migration or live business writes. User authorized master
  publication and Release APK 1.0.13+14 using the unchanged signing identity,
  without waiting for deployment. Details: docs/unreadable_marker_only_20261216.md.


## Near Expiry Others publication — 2026-12-16

- User authorized publishing Others… and separately requested an APG Scanner
  Release. This commit contains only the web expiry-choice exception, its
  focused tests and documentation. Keep the eight normal months/project dates,
  month/year-only picker, Cancel preservation and supported 1900–9999 values.
- Exact isolated web checkout based on master 561b77f passed 123 tests with two
  existing skips and scoped analysis. Preserve all published unrelated features,
  workflows, backend guards and original shared index. No schema/business writes.
- APG Scanner release is built separately in its repository; never substitute
  mobile_order_picking, publish signing/configuration files or put APKs in Git.
  Details: docs/near_expiry_other_month_20261214.md.


## Scanner compares with actual preparation — 2026-12-15

- User replaces the order-based warning with actual final uploaded preparation.
  Order 2/prepared 1/scanned 1 saves. Both lower/higher totals warn with Review
  again only; no Confirm bypass and no preparation/order Qty hint. Original order
  ceiling remains a separate bound. Early scans stay provisional until full upload.
- Validation-only prepared_counts/version comes from owned claim/heartbeat/limits;
  coalesced directory version changes refresh metadata once, not per scan. Preserve
  local counts and immutable pending payloads. Serialize metadata with saves/delete/
  restart/sync, and retain ownership/cycle/replay guards. Old/offline differences
  still require Store review and retain the existing export locks.
- Installed migration 20261215075802 extends three private bodies and adds two
  revoked private helpers. Exact readback preserved 459 other functions, 264
  policies and 24 business fingerprints; no real business writes. No new
  table/public signature/polling/grants. Full mobile 140,
  Store 46 (one existing skip), final 10 mobile checks and disposable SQL passed;
  scoped analysis clean. No real test prep/scan/export. User subsequently requested
  scoped master publication of these changes and associated reservation fixes.
  No APK/Release or deployment wait. Details and activation evidence:
  docs/verification_prepared_comparison_20261215.md and outputs with that name.

## Shared preparation claim lifecycle hotfix — 2026-12-15

- User reported 23503 on shared_preparation_capacity_claim_id_fkey. The new FK
  incorrectly treated rotating category_claims.claim_id as immutable. Migration
  20261215073021 removes only that FK, preserving all plan evidence and line FK.
  Do not cascade-update old plans into a new claim, delete them or reset branches.
  Existing ownership guards and active-claim joins still fence the old snapshot.
- Disposable reproduction passed old failure, rotation, deletion, immutable old
  snapshot and no reassignment to the next claim. No runtime function changes,
  new requests or APK/Release. Included in the requested scoped master push. See
  docs/shared_claim_lifecycle_fix_20261215.md and local activation evidence in
  outputs/shared_claim_fix_20261215/. Do not reapply an installed migration.

## Nonexclusive positive-batch preparation — 2026-12-15

- User explicitly permits preparing from positive ledger batches even when held
  by another offline device; the other person records Not found if absent. This
  overrides exclusive planned capacity, not the physical quantity/order ceiling.
- Claim-scoped private shared_preparation_capacity stores missing planned capacity
  separately. Download/reopen preserves other devices, real quantities, revisions
  and receipts. Materialize only actual prepared extras during guarded sync.
  Keep positive unreadable outcomes and all barcode/claim/cycle/approval guards.
- Final export ignores unhandled reserved planning, including offline, without
  revoking donor work. Confirmed/submitted work, retained differences and export
  holds stay protected; actual shortages still roll back the whole file. Never
  fabricate real stock or automatically write Not found for another branch.
- Installed migration 20261215070409 adds one empty private RLS table/three revoked
  helpers and changes five functions. Exact post-commit readback, 454 other
  functions, 264 policies and 23 business fingerprints passed unchanged. No
  production preparation/stock/scan/export writes, new public API, scan RPC,
  polling or cron. User subsequently requested scoped master push, without
  Release/APK or deployment wait. See
  docs/shared_preparation_capacity_20261215.md and local outputs with that name
  for final tests and activation receipt. Do not rerun an installed migration.


## Unreadable prepared Qty and missing verification scans — 2026-12-15

- Save positive Barcode unreadable prepared Qty with its note, offline edits and
  exact upload recovery; keep real allocations/retained capacity and Store review.
  Never fabricate a successful barcode. Store corrections preserve this outcome.
- Final verification refuses ordinary positive prepared products with no saved
  scan row. Show names/codes only; exclude unreadable and Not found/zero products.
  Explicit scanned zero remains checked and follows difference review. Preserve
  early scanning, authoritative preparation readiness and approval/export gates.
- User removed Confirm from the existing lower-order warning: Review again only,
  input retained and no write. Comparison remains against original order, not
  preparation. Overcount and final Done confirmation are unchanged.
- Installed migration 20261215054538; seven existing functions changed, one
  revoked private helper added. 451 other functions, 264 policies, existing
  privileges and 23 business fingerprints unchanged. Post-commit readback passed.
  No production business writes, new public API, per-scan RPC or polling.
- Mobile 134 and Store 46 tests passed (one existing Store skip), plus six final
  mobile/two Store checks and disposable SQL regression. Scoped analysis clean.
  User authorized master push and stop after remote verification; no Release/APK.
  Details: docs/unreadable_qty_scan_finish_20261215.md; local evidence in outputs
  with the same task name. Do not reapply the installed migration.

## Store Dashboard logout — requested publication 2026-12-14

- User requested a Store Dashboard Log out action matching Inventory/Branch.
  Added pinned sidebar button with matching Inventory styling; shared existing
  AuthBloc/SignOut handles authentication. White confirmation, Cancel, disabled
  repeat actions/loading, success-only login navigation; failure stays in Store
  with a red/white five-second nonstacking message and explicit retry.
- No changes to protected Inventory/Branch files, scanner-only shell, auth SDK,
  permissions, saved picking/scanning state, server or background subscriptions.
  Four fake-only widget checks and focused analysis passed. No real sign-out.
  User requested scoped master publication after local validation. No Release/APK,
  server changes, real sign-out or deployment wait. Preserve latest remote work.

## Near Expiry final confirmation and separate reports — publication 2026-12-14

- User authorized the pending Near Expiry web follow-up only. Keep the second
  confirmation, unresolved project/same-unit duplicates separate in Inventory
  and Excel, and explicit guarded merge/Undo semantics. Both pages default to
  the current UAE month on entry. No APK, unrelated feature or schema rollout.
- Exact isolated checkout passed 103 tests (two existing skips), scoped analysis
  and reviewed desktop/narrow goldens. Operational November/December cleanup
  is separate from source publication; preserve private receipts/fences/backups.
  Details: docs/near_expiry_confirmation_duplicates_20261211.md.




## Requested Release 1.0.11+12 and scoped publication — 2026-12-14

- User explicitly requested master push and a new APK, then added Wrong product
  dialog on rejected verification scans in both clients. Include that final
  change along with manual preparation barcode fallback and Store Order Qty.
- APK exports/mobile_order_picking_1.0.11+12_20261214.apk, 70,660,159 bytes,
  SHA256 1dff1ac2fdcc0996be4768086463a64ffd6992b25abe02a9b5f5b1e5edf383be. Signature matches 1.0.10+11; package/version12,
  ZIP/3 ABIs, ML Kit constructors, five icon pixels and AOT features passed.
- All final 131 mobile and 45 Store tests and focused analysis passed. Preserve
  offline/ownership/cycle/receipts, scanner-only routing, blind count ceilings and
  review/export gates. Rejected scans add no count/RPC; dialog fencing/focus tested.
- Version installed export .810/.822 history without reactivation or business
  writes. Keep protected features/workflows, APKs, outputs and unrelated changes
  out of this scoped publication. No physical camera test or app-store upload.
  Details: docs/mobile_release_1_0_11_20261214.md; output folder with that name.

## Manual preparation barcode fallback — local 2026-12-14

- Preparation camera Barcode Unreadable now opens empty manual barcode entry.
  Only complete registered primary/alternate barcodes match; SKU-only input does
  not bypass it. Matched result reuses normal quantity/edit/upload flow. Wrong
  input remains editable; red/white notice expires after five seconds.
- Barcode not readable in that dialog reuses the original issue confirmation,
  barcode_unreadable outcome and retained reservation path. No Cannot read
  barcode option. Cancel keeps input/focus; closing manual entry writes nothing.
  Camera detections are ignored behind dialogs; duplicate completion guarded.
- No new requests, schema/dependency/business changes or manual-entry audit claim.
  All 131 mobile tests and focused analysis passed, including 320x568 enlarged
  text/keyboard, alternate matching, rejected partial/SKU, focus and issues.
  Source/tests local in both workspaces. No Git push, publication or APK/Release.
  Details: docs/manual_barcode_preparation_20261214.md.

## Store scan review order reference — local 2026-12-14

- User requested Order Qty alongside Prepared Qty and Scanned Qty for Store
  difference review. Use existing review items.expected_qty; missing legacy
  values say Not available, never infer from preparation/counts or invent zero.
  Keep scanner UI blind and retain current physical review/approval/export gates.
- Presentation only, with wrapping labels/large values and authoritative live
  71 branch display metadata. Raw branch scope and exact pending receipts remain.
  No additional network request, polling, SQL change or business write.
- All 45 Store picking/verification tests and focused analysis passed. Reviewed
  both updated goldens, narrow layout, order 4/prepared 2/scanned 1, zero/missing/
  fractional references, issue review and recovery. No Git push/publication/APK.
  Details: docs/verification_order_reference_20261214.md.

## Positive-stock export expiry repair — installed 2026-12-14, not pushed

- Duplicate SKU/batch rows let zero-stock dates override positive stock. MOOV
  A0977 should use 2029-05-01 (47 units), not its zero-row 2029-01-01. Two other
  exported products had the same defect. Installed
  20261214082229_export_positive_stock_expiry.sql.
- Stock chooses positive-only dates with signed totals preserved. Export/raw
  readers group by expiry, never merge dates into one output, conservatively cap
  by signed batch totals and deduct other commitments. Choose one usable bucket
  per SKU/batch; keep unknown expiry compatible. Reclaim validity ignores expired
  zero-date duplicates. Existing donor guards, locks, receipts and review remain.
- Disposable regression passed zero/negative/multiple positive expiry cases,
  unknown expiry, readers, idempotency, unchanged evidence and shortage rollback.
  Activation preserved 454 other functions, 264 policies, grants and 23 business
  fingerprints. Four functions changed, no new helper/public API. No real export.
- Old files/plans are not rewritten; next user Export takes the corrected date.
  Keep local/uncommitted as user canceled Git for these server-only repairs.
  No Release/APK, Git push or web publication. Details:
  docs/export_positive_expiry_20261214.md; outputs/export_positive_expiry_20261214/.

## Overbooked export release repair — installed 2026-12-14, not pushed

- User reported Bateen 02 / 16-01-01920: batch 2746 actual 10, recipient 1,
  untouched SAMA 16 and SOFITEL 2. The release loop used clamped availability 0,
  releasing only one unit per donor instead of removing the negative balance.
- Installed 20261214081040_export_priority_overbooked_release.sql: private raw
  stock clone preserves all stock/claim/cycle filters but exposes the negative
  balance only to reclaim. Normal stock/UI remain clamped. Release calculation
  now accounts for the excess: 1 - (-8) = 9. Eligibility, locks, prepared/offline
  protection, audit/refill, timeout/approval gates and idempotency are unchanged.
- Exact disposable 10/1/16+2 regression reproduced old failure, then released 9
  from donor 16, leaving 7 and 2, and exported 1 in 206.5 ms round trip. Repeat
  idempotency, larger-release rollback and private ACL passed. Activation preserved
  456 other functions, 264 policies, all grants/owners/security modes and 23
  business fingerprints. No real export was performed by the agent. Post-commit
  read showed available Qty 1 for the live product.
- User subsequently canceled Git publication as unnecessary for a server fix.
  Keep this repair local/uncommitted; master remains 069cf8d. No Git push,
  Release/APK, report refresh, manual reservation adjustment or review approval.
  Details: docs/export_overbooked_20261214.md; outputs/export_overbooked_20261214/.

## Requested picking master publication — 2026-12-14

- User authorized publishing these completed picking/scanning updates to master.
  Scope includes scanner-only access, lower-count warning, preparation-issue review,
  final export batch repair/priority and previously delivered disconnected mobile
  recovery. No new Release/APK. All 129 mobile and 64 Store/profile tests plus
  scoped analysis passed in the exact clean checkout. Server/timeout/performance
  evidence is documented under docs/export_priority_20261214.md.
- Keep Recall/Online Overview/workflow byte-identical to the remote baseline;
  RoleGate adds only scanner routing. Preserve the shared development index and
  installed migrations. No real order/export/scan/approval write for publication.
  See docs/picking_publication_20261214.md; local receipts under outputs.

## Export priority over untouched reservations — installed 2026-12-14

- User explicitly prioritizes the exporting prepared branch over other branches'
  unused Supabase reservations during the mixed legacy/app rollout. They clarified
  that the displaced OTHER branch gets another real batch if available, otherwise
  stays without an allocation. The exported file must still contain real available
  batches; never manufacture a blank-batch row to conceal stock shortage.
- Installed 20261214073120_export_priority_unstarted_reservations.sql. Eligible
  donors are current-cycle reserved/prefetched system-owned lines with no handling,
  scan, result, correction, retained capacity or export plan/hold. Active claims,
  offline pins, working verification and positive saved counts protect the donor.
  Confirmed/submitted/prepared work is never displaced. Candidate donor category
  locks are tried BEFORE ledger/SKU locks; busy categories are skipped/revalidated.
- Preserve the prepared branch's covered batch first, releasing only what is
  needed. After its final plan consumes stock, refill donors via normal FEFO.
  Uncovered donor qty becomes lower/zero reserved capacity, expected order intact,
  without Not found or fake allocations. Revisions/events record the change; fresh
  downloads see it. All moves/plans/refill/audit roll back with a failed file.
- Monitor refresh is deferred within export and coalesced once per affected branch;
  the previous setting is restored on all exits. Existing 20-second server and
  5-second lock limits return friendly PT409 errors on timeout/busy stock without
  partial transfer writes. Repeated exports do not repeat donations or grow holds.
- One function changed, two revoked private helpers added. 454 other definitions,
  264 policies, existing grants/owners/security modes and 23 business-table
  fingerprints stayed identical during activation. No real export or SAMA/Ayla/
  other branch transfer occurred. The MOLICARE/SAMA move happens only on a real
  approved Export; do not bypass scanning/Store review to force the example.
- Disposable tests passed alternative/zero-capacity donors, online/offline/busy
  protection, late rollback, repeat idempotency and prepared-branch concurrency.
  A 279-positive-product fixture (118 General/161 Medicine), with all 279 SKUs
  needing priority, exported Both in 3.408 s, repeated in 1.474 s; a busy SKU
  failed cleanly in 5.707 s. Injected cancellation AFTER a donor change rolled
  everything back. These are fixture timings, not a production latency guarantee.
  Details: docs/export_priority_20261214.md; outputs/export_priority_20261214/.

## Authorized fresh ledger and prepared-branch diagnosis — 2026-12-14

- User requested a fresh real STORE report and inspection of the two prepared
  branches. Downloaded/validated/published 10,976 APG/68/STORE rows for 2026-12-14
  through the normal API: request 6dc3ad22-1698-433b-a1cd-fc627585dac2, publication
  generation 9, SHA256 27d52bba9474e5b3e7cfc4e2b0a1a09bbb8bee9bff2d0d315e3e5bf44f2ec725.
  Success notification sent. No process/download was active at initial recovery.
- Completed preparation: AIN-(Br02)-Bateen 02 (General 118, Medicine 161) and COOP
  (General 35, Medicine 159). Read-only repeatable-read diagnosis against latest
  stock/current other reservations found Bateen 25 affected positive products
  (21 Medicine/4 General), including 17 without full available coverage; COOP 10
  Medicine/0 General, including five without full available coverage. These are
  per-branch live-snapshot figures, not final simultaneous exports or a guarantee
  after other jobs/people change stock. No affected batch number was absent;
  two Bateen batch rows had zero actual stock, other deficits reflect other holds.
- Background generation-9 work was still progressing: 13 sections done/53 queued,
  no errors at final check. The normal worker was not modified or manually forced.
  No review approval, scan finish/reset, real export or export-plan/hold/receipt
  write occurred; all three export tables still empty. Do not bypass review gates
  to test a real file. No Release/APK, Git push or web publication.
- Workbook, API/SMTP receipt, read-only script and complete CSV/JSON diagnosis:
  outputs/stk_ledger_batch/refresh_review_20261214/. Never rerun publication by
  guessing a new request if recovering its saved pending-publication receipt.

## Automatic deficit-only export batches — installed 2026-12-14

- User explicitly requires a ready Excel without batch suggestions or Store batch
  confirmation. Preserve covered batches; retain a partially covered batch's valid
  amount and replace only its deficit from latest verified APG/68/STORE stock in
  FEFO order. Do not reshuffle valid batches merely because earlier stock appears.
  Keep the exact six-column template and prepared totals. A real shortage aborts
  the whole file/transaction with an English product/Qty error; never invent stock.
- Installed 20261214062544_export_invalid_batches_refresh.sql. Current-cycle Store
  and legacy mobile export RPCs now create final plans automatically after their
  unchanged preparation, verification and Store difference/issue approval gates.
  No additional approval for batch substitution. Historical export stays read-only;
  reconciled current lines cannot produce another refreshed transfer file.
- Category -> ledger SHARE -> sorted existing SKU locks serialize report refresh,
  concurrent exports and normal allocators. Publication hash/count/cycle must match.
  Private export_batch_plans/holds/receipts preserve the report provenance and final
  file. Stock substitutes only the moved original effective commitment and counts
  additional export holds, preventing double charging or concurrent overbooking.
  Later quantity increases count their delta; retained branch capacity remains
  conservative until verified cycle retirement. Physical allocations/results,
  verification hashes, original operation receipts and preparation Qty stay intact.
- Repeated exports reuse plans and do not grow duplicate holds/receipts. Extra holds
  remain branch scoped through the active cycle. Both is one transaction and one
  unchanged workbook. No per-scan RPC, Submit/import allocation work, polling or
  new cron. Private tables have RLS/no client grants; scanner-only export denied.
- Three existing functions changed; 448 other definitions, 264 policies, existing
  function grants/owners/security modes and 20 business-table fingerprints stayed
  identical during activation. New tables were empty; zero real export/order/scan/
  stock writes. API schema reload notified for the now-VOLATILE export endpoints.
- Disposable tests passed valid/partial/missing/expired batches, exact combined
  stock across two branches, repeat/legacy/Both exports, shortage rollback/recovery,
  races, stock visibility, unchanged evidence and scanner/API/RLS boundaries.
  Actual isolated refreshed rows passed the exact six-column workbook check.
  Five-product export round trip was 181.47 ms in the fixture, not a full-size SLA.
  Backend active; no report fetch, Git push, web publication or APK/Release build.
  See docs/export_batch_refresh_20261214.md; outputs/export_batch_refresh_20261214/.

## Missing/unreadable preparation review — installed 2026-12-14

- User requires Store data entry to clearly review preparer Not found and Barcode
  unreadable outcomes, prioritizing missing products. These are review issues even
  when prepared Qty and scanner Qty both equal zero; numeric equality alone must
  not auto-approve them. Keep these preparation outcomes hidden from the scanner.
- Installed 20261214061203_verification_preparation_issues_review.sql. The private
  verification implementation marks matching flagged snapshots pending. Export,
  monitor and review read also fence preexisting automatic matches with flags,
  without rewriting scan/history rows. Valid explicit Store approval still opens
  export; zero quantities remain excluded. Source corrections invalidate approval.
- Store review defaults include flagged zero/zero items, sorted Not found first,
  unreadable second, then count differences. Show explicit preparer outcome,
  availability/barcode instructions and counts. A numeric match must never mask
  an outstanding preparation issue with a green success message. Review Qty keeps
  its guarded correction flow; the existing note/confirmation approves the section.
- Four functions changed; 446 other definitions, all existing grants/owners/configs,
  264 policies and 19 business-table fingerprints stayed identical. One private
  revoked immutable JSON flag helper was added. No scan-time RPC, polling, batch
  release, real order/scan/account write or historical backfill. Original receipts,
  blind scanner role scope, quantity ceilings and independent people stay intact.
- All 64 Store/profile tests, final eight review checks, scoped analysis, disposable
  end-to-end SQL issue/replay/export tests and scanner role/API/RLS checks passed.
  Server flag check for 4,000 items used 0.682 ms planning and 0.016 ms execution
  (synthetic constant input, excludes network/full finish). Goldens inspected.
  Target-project MCP database/advisor access denied; existing direct PG connection
  used with atomic fingerprints and post-commit readback. Backend active; client
  source local only, no Git push, web publication or APK/Release build. Details:
  docs/verification_preparation_issues_20261214.md; outputs/verification_issues_review_20261214/.

## Verification lower-count confirmation — local 2026-12-14

- User now explicitly permits showing the original order Qty only in a lower-count
  warning on mobile and web. This supersedes the earlier blanket prohibition for
  this dialog only. Never use preparer Qty for this check; keep preparation Qty
  hidden and overcount errors generic, with no correct-Qty hint.
- Compare the cumulative saved total plus the new scan, or the replacement total,
  with the downloaded original count limit. Below it: show product, Order quantity
  and Your counted total, then Confirm or Review again. Confirm saves the exact
  lower total; Review again/back saves nothing and keeps product/barcode/Qty/focus.
  Equal totals save directly. Repeated scans still cannot exceed the original cap.
- Hold the existing save lock while confirming and recheck claim/cycle/fencing
  before persistence. Duplicate dialog answers are ignored. Warning content scrolls
  for small screens/enlarged text. No per-scan RPC, polling or server change.
- All 129 mobile and 61 Store/profile tests passed, followed by both focused web
  checks including the added narrow-screen test; scoped analysis passed. Existing
  offline, cap, handoff, receipts, role and export gates remain covered. No live
  camera test, business writes, APK/Release, Git push or web publication.
  See docs/verification_short_count_20261214.md and outputs with that name.

## Store scanner permission — installed 2026-12-14

- User requested `store_scanner`, showing only Verification Scanning. Web routes
  it to a standalone shell with Sign out, no full StoreShell/background queries
  or Recall wrapper. Mobile accepts the role and opens verification identity
  directly; never restore old preparation caches or expose preparation choices
  for a known scanner-only account. Cached role is account-scoped presentation
  metadata from the verified own-profile RPC, never authorization/JWT user data.
- Installed 20261214044159_store_scanner_role_access.sql. Authoritative API guard
  allows only own profile, branch display metadata and the two verification RPCs.
  Preserve revoked private implementations, scoped internal reads and exception
  cleanup; standalone preparation/review/export calls must remain denied. Keep
  count ceilings, blind UI, ownership, independent people and durable receipts.
- Realtime is separately constrained to current verification metadata/channels.
  Thirteen published tables gained RLS with legacy compatibility policies; all
  220 old policies, 440 unrelated function hashes and 19 business fingerprints
  stayed identical. Existing Store/branch permissions were tested unchanged.
  The API hook must never overwrite an unrelated pre-request hook. No real user
  assignment, account creation, order, stock or scan writes occurred.
- Login now reads get_my_app_profile instead of a direct app_users query. For this
  role use app_users.role='store_scanner', is_active=true, branch optional. Do not
  assign it to an old web/APK client before the corresponding client is published.
  New clients remain local: no Git push, web publication or APK/Release this task.
- All 126 mobile and 60 Store/profile tests passed, plus isolated SQL API/RLS/
  Realtime/parallel completion tests and scoped analysis. HTTP read checks passed.
  See docs/store_scanner_role_20261214.md and outputs with that name. Database MCP
  was denied; existing direct PG connection and explicit validation were used.

## Disconnected preparation archive and Release 1.0.10+11 — 2026-12-11

- User requested old disconnected work retained for review, then a fresh session
  without Bad state, and explicitly requested a new APK. Old blocked preparation
  must no longer reopen forever. Preserve account/cycle/claim/server fences.
- Save the complete old workspace, including frozen pending/open/leave payloads,
  in immutable account/claim-scoped local archives before detaching its active
  pointer. Storage inconsistency/failure must fail closed. Idempotent old archive
  retries cannot erase a newer claim's active pointer or overwrite its workspace.
  New explicit online claims download fresh server rows; never copy archived local
  Qty or replay archived upload requests into them. Network-only failure still
  permits original-device offline resume, not an offline fresh claim.
- BLoC returns to section choice, clears old displayed quantities, fences dialogs
  and displays a friendly temporary notice. Branch/section header archive icon
  opens Saved work for review, read-only on the original device/account. It is not
  a remote Store upload. Keep the original snapshot and immutable receipts intact.
- Ayla read-only live check found zero active preparation/scanner claims. No DB
  migration or business write needed. Store disconnect button is clearer locally;
  existing expiry, generation, handoff note/confirmation remain. No web publication
  or Git push was requested by this repair; that button source is local only.
- APK exports/mobile_order_picking_1.0.10+11_20261211.apk, 70,627,391 bytes,
  SHA256 82396681ecf9cd311c0ab2da0e1d746801aa156ae2069372f8acbc2ec74a8f74.
  Signature matches 1.0.9+10; actual APK version/permissions/3 ABIs/ZIP, ML Kit
  constructors, launcher pixels and recovery AOT checks passed. No physical device
  test. All 118 mobile tests, 6 focused recovery checks and analysis passed.
  See docs/mobile_disconnect_recovery_20261211.md and outputs with that name.


## Verification order count ceiling — installed 2026-12-14

- User requested mobile/web scanner totals never exceed the original order,
  including repeated scans, with a generic dialog hiding the correct Qty and no
  Release. This supersedes the old rule excluding all order quantities from the
  downloaded workspace: a separate validation-only count_limits map is now cached
  for offline checks. Never display those limits or preparation Qty in scanner UI.
- Shared record validates the cumulative persisted total or replacement before
  saving, retaining existing save concurrency/claim/cycle guards. Legacy cached
  sessions load limits once under the same owned claim; unavailable limits fail
  closed. Never reacquire a claim or overwrite unsynced counts for this upgrade.
- Both clients use a white generic error dialog with a blue/white OK button.
  Rejected input and old counts remain; mobile persists before closing its Qty
  dialog. Server revalidates leave/finish from original order totals, preserving
  mismatch approvals/export gates, independent people, stock and exact receipts.
  PT422 unfreezes only a definitively rejected intent; transport uncertainty still
  retains the original payload/UUID. No automatic clipping or quantity hints.
- Installed 20261214041535_verification_order_count_limits.sql. Two existing
  functions changed, one private revoked helper added, 440 other function hashes
  and 16 business-table fingerprints unchanged. Read-back matched current source.
  No real test order/scan, batch release or history update. MCP SQL/advisors denied
  access; existing direct PG connection and explicit privilege checks were used.
- All 123 mobile tests, all 39 Store tests and final 10 affected Store checks passed,
  plus disposable SQL guards/replay/export checks and focused analysis. A 4,000-item
  fixture kept zero scan/save RPCs and persisted restart. No physical camera test.
  Client changes local only: no Release/APK, Git push or web publication. Details:
  docs/verification_count_limits_20261214.md; evidence under outputs with that name.

## Submit legacy-trigger repair — installed 2026-12-11

- The atomic Submit rollout exposed inherited empty-search-path failures in three
  legacy invoker functions. Installed `20261211173749_submit_legacy_trigger_search_path.sql`:
  pin sync_order_edit_to_daily_order, check_max_limit and
  sync_product_movement_for_branch to pg_catalog, public, pg_temp. Keep public
  non-writable by client roles. Definer RPCs retain empty paths/explicit references.
- Exactly three configurations changed; bodies/owners/grants, all triggers and
  4,055 other function definitions stayed unchanged. Activation wrote zero
  business rows and matched historical hashes. No real Submit/Reset/test order.
- SQL tests must retain actual legacy unqualified references, not replace them
  with fully qualified fakes. Expanded runner clones ten live function bodies
  into disposable schemas and passes 18 groups, including three pre-repair
  failures, movement/Max/monitor/completion/queue/cache, rollback, shadowing,
  concurrent Submit and 4,001 edits. All 14 client tests pass, including recovery
  after 42P01 with the original pending UUID/payload. No runtime UI change needed.
- See docs/order_submit_trigger_repair_20261211.md and local evidence under
  outputs/order_submit_error_20261211/. Never replay old drafts or test real orders.

## Authorized atomic Submit rollout — 2026-12-11

- User authorized backend activation plus compatible web publication, with no old
  order changes or real test orders. Installed
  `20261211134413_order_draft_atomic_submission.sql`. Review uses all saved server
  drafts including zero/Apply Max; Reset persists before removal. Submit applies
  all reviewed edits, original triggers, receipt and draft finalization atomically.
- Preserve current-cycle/active-branch checks, review token fencing, durable exact
  request recovery, and the legacy omission guard. Never backfill/replay historical
  drafts. Activation proved zero existing business-table writes and unchanged
  historical hashes/all existing functions. Only read-only live validation was used.
- Isolated master-based checkout passed 24 Flutter tests (8 in browser), 13
  disposable SQL scenario groups, focused analysis and web Release build. Keep
  Recall/Online guards, workflow, unrelated work and original shared index intact.
  No APK or real Submit test. Details: docs/order_draft_submission_integrity_20261211.md;
  local evidence: outputs/order_submit_rollout_20261211/.


## Store verification branch search and 71 labels — 2026-12-11

- User requested branch search and 71 name prefixes in Store Verification
  Scanning, then a master push. Search branches filters the downloaded directory
  locally by raw/display name or 71, case/whitespace insensitive; clear/empty and
  matching/total states remain explicit. Preserve identity-first and completed-last
  ordering, exclusive section claims and existing live refresh.
- Use StoreBranchIdentityRegistry's authoritative group metadata for labels and
  the active scanner header, with no doubled prefix. Listen to registry updates.
  Keep the original raw name in database/claim arguments, keys and receipts.
  Add no search RPC, product prefetch, polling or migration. No APK requested.
- Regression verifies local filtering without requests, clear/empty/71 behavior,
  group metadata updates, ordering and raw claim identity. Updated directory
  goldens inspected. Details: docs/verification_branch_search_20261211.md;
  evidence: outputs/verification_branch_search_20261211/.


## Requested login publication and Release 1.0.9+10 — 2026-12-11

- User requested pushing the remaining login design and another Release. Built
  1.0.9+10 from the clean checkout based on master 68dd89d. Scope is the mobile
  login design/version/readme, tests/golden and documentation only; do not include
  unrelated Near Expiry work or claim another desktop redesign occurred.
- APK exports/mobile_order_picking_1.0.9+10_20261211.apk, 70,430,667 bytes, SHA256
  a969bcad7d80eff702cf9e4cf526f4b81a0d15c2863463f9eb7be20cf29538ed.
  Signature matches 1.0.8+9. Version/package, permissions/three ABIs, ZIP, three
  ML Kit public constructors, five launcher icon pixel and AOT features passed.
- All 112 mobile tests and scoped analysis passed in the publication checkout.
  No live sign-in, physical camera, server/report/order write or app-store upload.
  Keep current authentication payload and credential handling unchanged. Preserve
  publication guards, unrelated work and the original shared development index.
  See docs/mobile_release_1_0_9_20261211.md and evidence under
  outputs/mobile_release_1_0_9_20261211/. Future APKs require a request.


## Mobile login design — local 2026-12-11

- User supplied a separate login reference after Release 1.0.8+9. Updated only
  LoginPage presentation: native blue waves, centered scanner mark/title, raised
  white form, clear Email/Password and blue Login. Add Show/Hide password and
  keyboard Next/Done with unchanged trimmed-email/raw-password LoginSubmitted.
  Keep field contents/focus through keyboard changes, disable controls while
  authenticating, retain readable auth errors and do not persist credentials.
- All 112 mobile tests and focused analysis passed; inspected login golden.
  Fake-only checks covered submit payload, password visibility, busy/error states
  and 320x568 enlarged text/keyboard. No live sign-in or server change.
- Source change only; no APK or Git publication for this follow-up. Delivered
  1.0.8+9 does not include the later login redesign. See
  docs/design/mobile_login_refresh_20261211.md.


## Requested Release 1.0.8+9 and master publication — 2026-12-11

- User explicitly requested publishing these picking updates to master and a new
  Release APK, superseding the earlier no-build instruction for this update.
  Built from the clean picking-update-20261211 checkout on master b4ffdc7.
- APK: exports/mobile_order_picking_1.0.8+9_20261211.apk, 70,397,515 bytes, SHA256
  a641f5aa37fb5655eccad5e996cc727b0a0046e9613589f4683e314eed8509b8.
  Existing signing identity matches 1.0.7+8. Actual APK version/package, three
  ABIs, permissions, ZIP, three ML Kit constructors, five launcher icon pixel
  comparisons and AOT feature checks passed. No physical handset/camera test.
- All 110 mobile and 37 Store tests plus scoped analysis passed in the exact
  publication checkout. Clean Android and Web Release builds succeeded. Preserve
  current-cycle, parallel scan/finish gates, receipt/ownership and retained budget
  fixes, shared static visual helpers and desktop Save label.
- Publication scope excludes unrelated work, protected Recall/Online changes,
  workflows, credentials, outputs, reports/demo data and APKs. Preserve pre-push
  guards and the shared development index. No DB/report/order write in this task.
  See docs/mobile_release_1_0_8_20261211.md and
  docs/picking_publication_20261211.md. Future unrelated APKs require a request.


## Desktop verification and mobile preparation refresh — 2026-12-11

- User supplied desktop identity/directory/scanner references and a mobile Order
  Preparation reference. Updated these surfaces with a consistent light pharmacy
  palette, native wave artwork, clearer typography, compact header metadata and
  raised branch/scan panels. Preserve name-first entry, two desktop branch cards
  per row where space permits and fully-scanned branches last in verification.
- Desktop quantity action must say Save for both new and edited counts. Finish
  remains separate in the header. Preserve exact barcode matching, clear/delete,
  green five-second success notices, focus recovery, blind quantities, BOX only,
  saved receipts and finish-after-full-preparation-upload gate.
- Shared static visual helpers moved to picking_verification/workspace_visuals.dart;
  the mobile verification path reexports them. No new asset/network/dependency or
  server work. Mobile preparation connection badges retain live state, rather
  than hard-coding the reference image's Reconnecting message.
- 110 mobile and 37 Store tests passed; focused analysis clean. Desktop zoom/
  narrow layout and mobile large text/keyboard/focus tests passed. Updated
  fixture-based visual goldens inspected; no physical device/camera test.
  See docs/design/store_verification_refresh_20261211.md.
- Source only: no backend changes/order writes, Release/APK, push or publication.

## Mobile workspace/verification visual refresh — 2026-12-11

- User supplied three design references for work selection, verifier identity and
  active mobile scanning. Applied frontend-skill with pale pharmacy-blue/teal
  surfaces, navy type, static native pharmacy/wave artwork, raised action cards
  and explicit scan controls. Keep all UI English and colored filled buttons
  white foreground; dialog preferences remain unchanged.
- Identity remains before branches. Short screens/keyboard keep Continue pinned;
  preserve the form's widget ancestry so keyboard transitions do not drop focus.
  Active summary/status/counts scroll above a safe-area action footer. Saved rows
  remain lazy via SliverList, with no repeating animation, blur or asset/network
  dependency. Reduced-motion settings suppress entry motion.
- All 109 mobile tests passed; final palette targeted checks and scoped analysis
  passed. New responsive checks cover 320x568, 1.4 text scale, keyboard/focus and
  gated finish. Updated four visual goldens were inspected. No physical device
  camera test. See docs/design/mobile_verification_refresh_20261211.md.
- This changes mobile presentation only. Keep blind data, local persistence,
  claims, receipt recovery, preparation-complete finish gating and confirmations.
  No backend writes, APK/Release build, Git push or web publication this task.

## Verified-ledger cycle reset and connection repair — 2026-12-11

- User required old-cycle reservations to stop consuming the next verified
  `stk_ledger_batch` report. This supersedes older instructions retaining old
  physical commitments/offline pins against a later cycle's fresh snapshot.
  Installed `20261211061849_mobile_verified_ledger_cycle_reset.sql`: earlier-cycle
  allocations/retained budgets have zero effective consumption after verified
  later-cycle publication. Preserve history/receipts; no retirement at midnight,
  elapsed time, failed upload or same-cycle replacement. Retired-cycle edits are
  fenced; exact immutable operation receipts still replay.
- Existing bounded worker may only grow current reserved downloaded capacity,
  preserving batches, owned revisions and frozen offline uploads. Confirmed and
  uploaded physical results remain untouched. Opening/resuming/explicit Refresh
  merges monotonic budget growth locally while preserving saved counts and dirty
  rows; never rewrite frozen sync/edit/leave payloads or add per-scan network work.
- Installed `20261211062825_mobile_realtime_role_channels.sql`. Preparation,
  verification and monitor use separate date topics so same-client subscriptions
  cannot close each other. Observer Presence access remains read-only and limited
  to active Store/Inventory users. Preparation retries failed joins with bounded
  backoff and fresh auth, cancels timers on exit and retries on foreground return.
  HTTP reachability and Realtime state are separate; do not infer internet loss
  from a closed channel. UI says Reserved for device with a lock icon; raw server
  ownership and guarded Store handoff remain unchanged.
- Activation preserved seven business-table hashes and 430 other function
  definitions. Existing worker completed all 58 current sections / 3,782 items,
  with no errors, duplicates, allocation-total mismatch or overallocated batch.
  Historical effective consumption is zero; Ayla / BOBBI now has 1 of required 1.
  All 105 mobile and 36 Store tests passed, plus disposable SQL and actual SDK
  loopback retry/topic tests; focused analysis clean. No physical-device test.
- Latest user instruction: fix first, do not send/build an APK now. Backend fixes
  are active, UI/source local. Existing Release 1.0.7+8 does not include these
  repairs. No Git push/web publication this task. Details/evidence:
  docs/mobile_cycle_and_connection_repair_20261211.md and
  outputs/cycle_reservation_reset_20261211/.

## Mobile Release 1.0.7+8 — explicitly requested 2026-12-11

- User requested a new Release APK with all current mobile changes for testing.
  Built `exports/mobile_order_picking_1.0.7+8_20261211.apk`, 70,299,207 bytes,
  SHA256 `cba6a0761bf4e1d0cc2d1990ae14f8ee12663d363af001baa4b05c832adccc0a`.
- Includes current-cycle startup/rollover and parallel blind scanning after batch
  readiness, with Finish & upload confirmation and Scanning is done gating after
  full preparation upload, plus earlier retained Qty/zero/offline/identity fixes.
- All 99 mobile tests passed. Actual APK version/code8/package, ZIP integrity,
  permissions/three ABIs, three ML Kit public no-arg constructors, all five custom
  icon pixels and new AOT messages in all ABIs verified. Signing matches 1.0.6+7;
  existing signing keys/configuration were preserved.
- Evidence in outputs/mobile_release_1_0_7_20261211/; documentation:
  docs/mobile_release_1_0_7_20261211.md. No physical camera test, backend writes,
  web build/publication, Git push or app-store publication. Future APKs still
  require an explicit request.

## Parallel blind scanning after batch reservation — installed 2026-12-11

- User now permits scanning before preparation upload, independently per section
  once batches are ready. This supersedes the older full-upload start gate and
  mutual exclusion between a preparer and an independent verifier. Keep same-human
  rejection in both claim orders, exclusive claims within each role, blind Qty,
  offline counts, immutable receipts and handoff fencing.
- Installed `20261211093841_mobile_parallel_verification.sql`. Three private read
  helpers and seven modified functions; 428 unrelated function hashes unchanged.
  Preparation changes preserve a working verifier; final comparison uses the
  authoritative fully uploaded snapshot. Finished approvals still invalidate on
  corrections. Early finish is refused by the server, not only disabled in UI.
- Mobile final upload requires Finish & upload confirmation. Mobile and desktop
  Scanning is done unlock only after the full preparation upload and no active
  preparation offline pin. Waiting message permits continued counting. Metadata
  Realtime includes reservation readiness; no per-scan RPC, new polling or cron.
- A definitive PT425 early-finish rejection clears only that rejected pending
  intent, keeping counts editable; uncertain transport errors preserve the exact
  frozen request. Partial save/release and later verifier continuation work before
  preparation completion. Current-cycle rollover policy above remains intact.
- Activation preserved 13,506 lines, 9,732 allocations, 17 preparation claims,
  two verifications, eight verification receipts and 100 picking receipts. One
  CRLF transport failure rolled back fully before successful LF-normalized retry.
  No real branch test writes; source/worker/Submit/import/Transfer/ERP guards intact.
- Disposable SQL concurrency checks, 99 mobile tests and 36 Store tests passed, with analysis and
  read-only live checks in outputs/parallel_verification_20261211/. Live directory
  had 28 branches / 56 ready sections before any current-cycle preparation upload;
  median five-read round trip 191 ms, database execution ~22 ms. No new advisor
  findings. See docs/mobile_parallel_verification_20261211.md.
- UI source remains local. No Release build, APK, Git push or web publication.

## Mobile current-cycle-only startup — 2026-12-11

- User requires old mobile orders to disappear when the UAE 9 PM work cycle
  ends; no earlier-cycle continuation UI. This supersedes older mobile date
  picker/previous-cycle resume instructions. Server history remains unchanged.
- Startup detaches the expired active preparation pointer before resume or any
  frozen request recovery. Keep private original evidence but never edit/replay
  it into the new cycle. Acquisition, Qty, upload and renewal enforce the current
  closing-day date; same-cycle offline resume and ownership checks remain intact.
- Foreground resume and one 9 PM timer reset the visible workspace before I/O;
  fence old dialogs/responses. Late uploads may only remove their own active
  pointer. Remove the mobile historical-date selector. Do not release server
  batch allocations as a side effect of opening or expiring the mobile UI.
- Mobile verification opts into shared activeCycleDate; expired counts/frozen
  requests are archived privately and removed from active scanning without old
  RPC replay. Store's default shared-controller behavior stays unchanged.
- Full mobile suite: 94 passed; Store monitor/shared verification: 34 passed.
  Evidence and analysis logs: outputs/mobile_startup_cycle_20261211/; details:
  docs/mobile_work_cycle_rollover_20261211.md. No backend activation, Release,
  Git push or publication; a future APK still requires an explicit request.


## Picking and verification publication — authorized 2026-12-10

- User explicitly requested uploading the completed picking/scanning changes to
  Git master. This release includes mobile_order_picking 1.0.6+7 source/assets,
  shared picking_verification, Store Preparation monitor and Verification Scanning,
  their original ERP template, tests, installed migration history and feature docs.
- Preserve scan-first preparation, blank first Qty, editable rescanned totals,
  zero as Not found, green five-second save feedback, durable offline budgets and
  account/device/claim fencing. Reductions/scan issues retain the same branch's
  batches; exact frozen opening/upload/approval receipts must survive lost replies.
- Blind verification currently starts after the section is fully uploaded. The
  proposed independent/pre-upload parallel scanner was discussed only and is NOT
  implemented by this publication. Keep required quantities hidden, independent
  verifier names, exclusive verification claims, comparison/Store review and server
  export gates. Mobile Transfer Excel is removed; Store exports preserve the exact
  ERP template, positive Qty only and approved verification for every section.
- Work cycles remain server-derived 9 PM to 9 PM UAE with closing-day order keys.
  Background reservations, report publication and existing pin/Transfer guards
  are already installed. Publishing their migration files must not rerun them or
  change real orders/allocations, Submit hooks, worker schedules or report imports.
- Built from clean origin/master 410bb018f5749f872d93fd4d4b3b34d8d72372ce.
  Preserve all remote protected feature files byte-for-byte. Unrelated local work,
  Recall, Online Overview previews, workflow changes, automation scheduler, secrets,
  demos, raw reports, APKs and outputs are excluded. No force push or hook bypass.
- Validation: 85 mobile tests; 33 Store tests plus the optional isolated export
  fixture check; focused analysis and Flutter JavaScript Release build. Synthetic
  test outputs are not committed. No new APK is required by this Git-only request.


## STK Ledger and Near Expiry reopening — approved web release 2026-12-08

- User requested publishing both reviewed updates. Use the clean
  `stock-ledger-expiry-reopen-20261208` worktree; exclude unrelated local work
  and all mobile/APK changes. Existing deployment configuration stays unchanged.
- STK Ledger imports protect existing System Qty (including zero) and submitted
  items; mobile Actual Qty alone does not trigger an overwrite warning. Preserve
  Actual values, the blue Edit exception and both overwrite confirmations.
- Near Expiry **Branch status > Reopen month** is active Inventory-only and
  current UAE month only. Installed migration `20261208095515` preserves source
  projects/quantities/tombstones and original guards. Retain expected revision
  and confirmation timestamp, shared month lock, audit reason and immutable
  operation receipts. An old retry must not unlock a later confirmation.
- Persist Inventory reopen intents in their separate account/branch namespace;
  recover only the original request. Report loads never recover writes. Reopened
  results leave the confirmed report until branch reconfirmation. No real branch
  was reopened during verification. Details:
  `docs/stock_ledger_and_expiry_reopen_rollout.md`.

## Ordinary zone Overview — scoped release (2026-11-24)

- Ordinary zone managers receive Overview only, using the same design with the
  Needs Distribution card hidden. Main retains its global four-page workspace.
- Scope all stock, demand, yearly/monthly/daily sales, details, images and exports
  to current effective authorized branches plus STORE stock. Derive permissions
  server-side from active accounts, authoritative assignments and live handovers.
  Never accept a client scope or fall back to global Overview data.
- Preserve original stock/sales tables, existing RLS, global/Main functions and
  existing jobs. Only the isolated zone_overview_private cache is writable by its
  maintenance. Its backend, read-only gallery and independent job are installed.
- The user requested View month details hidden for every role. Keep its shared
  action disabled; month selection, chart values and exports remain available.
- Architecture and verification: docs/zone_scoped_overview.md.

## Bulk loading

- Use 5,000 rows as the default batch size for bulk data loading in new or
  modified features. Keep server RPC limits aligned with the client request.
- Stock Management's Overview, MRN Overview and Near Expiry must use
  `StockManagementLoadConfig.batchSize` from
  `lib/core/config/stock_management_load_config.dart` rather than separate sizes.
- Metadata-only requests, explicit small-page requests, writes and export-worker
  processing chunks are separate from bulk loading and retain suitable limits.
- Preserve completeness, duplicate and snapshot checks when changing batch sizes.

## Branch 71 names

For every new or modified feature in this repository, display branches whose
authoritative `branches.branch_group` is `71` with `71 ` before their name.
This is a persistent project requirement across conversations.

- Use `StoreBranchIdentityRegistry.displayName(rawBranchName)` from
  `lib/core/utils/store_branch_identity_registry.dart` for all branch labels:
  cards, tables, selectors, dialogs, tooltips, report titles, printouts, PDF,
  Excel, CSV, and other exported branch cells.
- For generic exported rows, use the registry's `exportValue` helper for branch
  fields. Decorate names before sending display rows to an export worker.
- Use `branches.branch_group` through the shared registry to identify the group;
  do not guess membership from a branch name or prefix every branch.
- Add the prefix once. Preserve the branch's name and leave other groups' labels
  as they are.
- Keep raw names for database writes, filters, identifiers, matching imports,
  grouping, and KPI calculations. Formatting is applied at presentation/export
  boundaries, so counts and product matching keep their original identities.
- Ensure labels refresh when registry metadata loads after the screen opens.
  Branch search should accept the displayed name, including `71`.
- When publishing a feature to master, include or verify its registry helper
  dependency. Do not strip this required formatting to make a build pass.
- Verify representative group 71 and other-group branches in affected UI and
  exports, including asynchronous worker exports when used.
