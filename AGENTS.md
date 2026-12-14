# Project instructions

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
