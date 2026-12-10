# Background batch reservations — installed 9 December 2026

The user authorized server activation after a fully verified `stk_ledger_batch`
upload, with later submitted orders receiving remaining stock. Submit must retain
its original movement/completion/monitor behavior and must not allocate stock.
No Release APK, Git push or website publication is authorized by this request.

## Installed changes

- `20261209110255_mobile_picking_background_activation.sql`: private publication
  marker, append-only signals, durable paged jobs, worker and enqueue-only Submit
  trigger. Removes synchronous allocation from fresh offline downloads.
- `20261209111244_mobile_background_nonblocking_source.sql`: independent
  Medicine/General queue keys and optimistic source fencing, without holding
  movement/daily-order row locks while allocating a page.
- `20261209112709_mobile_background_unpinned_claim_progress.sql`: a picker who
  enters before background completion does not block their own pending download;
  only an actual offline pin freezes that section's budgets.
- Cron `mobile-picking-reservations` (job 636): every 5 seconds, one worker,
  at most 100 products per invocation, 6-second cooperative page budget,
  12-second statement timeout and 400 ms lock timeout. Idle/no-publication checks
  do not scan SKU stock. This adds a reservation job, not an ERP download schedule.

The standalone uploader **must use the updated script**:
`automation/stk_ledger_batch.py`, identical to
`automation dashboard/stk_ledger_batch.py`. If a separately deployed automation
folder is used, copy the updated file beside its existing `main.py`. Server
activation cannot update a script running outside this repository. Imports made
by old scripts/direct chunk writes intentionally do not trigger reservations.

## Publication and Submit

The uploader retains its shared 4,000-row staging batches, exact source-cell
comparisons, counts, numeric totals, date scope and same-date import lock. After
all final checks, it calls private `publish_reservation_ledger(date,hash,rows)`
inside the **same transaction**. This validates the complete source ordinals/hash
and changes only metadata. Failure rolls back both report and publication marker.
An identical repeat can publish an unmarked verified report, but repeating an
already published unchanged report does not create a new generation or allocate
again. An older historical report cannot replace the latest publication marker.

Only a complete publication queues all active submitted branches in the current
server-derived 9 PM UAE work cycle. Later Submit appends one small signal; it
does not read stock or wait for the worker's job row. Original Submit triggers
remain present; the old `zzzz_mobile_pick_submit_reserve` remains absent.

Worker pages hold the existing ledger SHARE lock for coherent allocation reads.
A replacement import can briefly wait for the current bounded page; it never
waits for an entire branch/all-branch reservation run. The uploader retains its
15-second lock/60-second statement limits. This is bounded coordination, not a
guarantee of zero contention or zero server load.

## Allocation, retries and offline work

Global worker and SKU advisory locks plus the unique line/batch keys prevent
competing pages from taking the same available units. Stock uses the original
FEFO allocator, counts all existing commitments and preserves blank/leading-zero
batches. Neutral prefetch lines are not scans, physical preparation or completion.
New reports can top up a neutral shortage with remaining units; they never replace
physical/claimed/confirmed/uploaded batches or silently release stock.

Each branch/date/section has its own cursor and readiness. A pinned Medicine
workspace does not stop General. Device budgets/revisions remain immutable while
that section is offline-pinned. An ordinary unpinned section claim still allows
the worker to finish neutral budgets under the category lock. Existing offline
restore/sync and exact operation
receipt replay retain their original guards. Fresh downloads consume finished
background budgets and return a retry/review message while preparation is pending.

A concurrent Submit signal invalidates the worker's page and causes atomic retry
from its prior cursor. A changed source Qty/category or legacy inconsistency needs
review; it does not rewrite existing expected Qty/physical commitments. SKU/section
contention retries after 5 seconds. Unexpected errors/timeouts retain the prior
page, store a bounded error and stop after five attempts. A later publication or
submission can explicitly enqueue fresh work. No infinite tight retry loop.

Tables use RLS with no client policies/grants; worker/publication/helpers are
revoked from public, anon and authenticated. No new client HTTP endpoint, public
stock access or additional service-role grant. Existing active-account/claim,
explicit-return, completion and Transfer reconciliation rules remain unchanged.

## Verification and operational state

Run from the repository root:

```powershell
python -m unittest discover -s automation -p test_stk_ledger_batch.py -q
python -u mobile_order_picking/test/background_reservations_db_test.py
python local_development/mobile_picking/verify_background_activation.py
```

The integration test creates disposable schemas only. It covers five-product
FEFO/blank batches, second-branch remainder, duplicate workers/republication,
incomplete/mixed publication rejection, transaction rollback, source change,
independent categories, preserved offline budgets, bounded failures/cursors,
410-product Submit and concurrent source-writing Submit while the worker is
paused mid-page. It also replaces a complete ledger transaction concurrently
with a worker. No production branch is submitted, scanned or uploaded by tests.

Final successful sample: 410-product Submit 0.230 s, 100-product page 0.609 s,
source-writing Submit during a paused worker 0.330 s and concurrent complete
ledger replacement 1.530 s. Early unpinned section entry and pinned Medicine with
independent General processing both passed. These are fixture
measurements on the existing database, not whole-server load-test guarantees.
Eleven uploader tests pass, including marker-last/rollback and identical copies.

Activation receipts and read-only server checks are in
`local_development/mobile_picking/background_*_20261209.json`. All activations
preserved existing line/allocation fingerprints and unrelated job/helper hashes.
The verifier checks exact migration SQL, successful cron runs, trigger presence,
private RLS/grants, section-scoped readiness and duplicate/allocation mismatches.
It does not claim to fix unrelated historical Supabase advisories.

At activation there was no verified publication marker and no valid current-cycle
ledger. The active worker waits for the next valid upload through the updated
uploader; no report was fabricated or republished to create real reservations.
Existing business reservations remain intact.

## First user-authorized real publication — 9 December 2026

The user then explicitly requested downloading/uploading the current real report
and observing allocation to completion. This was an authorized business import,
not fabricated data or an automated branch Submit/scan test. No backend settings
were changed during measurement and no Release was built.

- APG / STORE report: 11,243 rows, SHA-256
  `8407cff286842293b72d57a48db28e3adb2742be0ddf97b148067272b81932d0`.
- Download 16.994 s, validation 6.210 s, publication 12.811 s; combined 36.054 s.
- All 28 submitted branches / 56 sections finished generation 1. Server time from
  publication marker to final job completion: **623.375 s (10 min 23 s)**.
- All 3,556 authoritative branch/item lines were covered with matching expected
  quantities: 2,917 fully reserved, 68 partially reserved and 571 with zero budget.
  Required Qty 10,410; reserved Qty 9,166; shortage 1,244.
- Zero missing lines, source Qty mismatches, duplicate batch rows, line/allocation
  mismatches or new batch-budget violations. Physical confirmations/uploads stayed
  zero and the prior physical-work fingerprint was unchanged. Reservations alone
  must not make a branch appear physically prepared/completed.
- 127 observed worker runs succeeded; average duration 0.321 s, maximum 7.160 s.
  The 10-minute wall time includes the existing 5-second per-invocation cadence and
  per-section completion passes. This measured wall time is the present throughput;
  it should not be represented as the sub-second fixture page benchmark.

Evidence: `outputs/stk_ledger_batch/measured_20261209_153808/measurement.json`
and sibling `audit.json`, report workbook, source receipt and exact result totals.
Repeatable local observation/audit scripts are
`local_development/mobile_picking/measure_live_ledger_run.py` (performs a real upload;
requires explicit authorization) and `audit_live_ledger_run.py` (read-only).

## Live branch/section readiness — 9 December 2026

Installed `20261209120502_mobile_reservation_readiness_live.sql`. The mobile UI
remains local and unbuilt; no new Release APK, push or website publication.
The user requires English-only labels inside the app and a consistent design.

- `Reserving batches` is amber; `Ready to prepare` is green. Each section has
  independent readiness. The branch summary stays pending while any nonempty,
  unfinished section is pending; mixed states show Medicine and General badges.
  `Needs review` is red for a failed/review/skipped job. Empty sections do not
  block readiness, and completed/in-progress/preparer badges remain separate.
- Readiness mirrors the guarded download: coherent current publication, matching
  job generation, done state and no pending branch/global signal. Existing active
  offline pins retain their downloaded budget across report changes. Ready means
  allocation finished **according to available stock**, not that the order has
  full stock or has been physically prepared/uploaded.
- The directory preserves the original response/active picker/claim/completion
  checks through a private, revoked base helper. It adds only `reservation_state`
  per section. Ledger coherence is checked once per directory read; no SKU reads
  or mutations are added to opening/monitoring the directory.
- A separate public display-only `mobile_pick_reservation_updates` table exposes
  only branch/date/category/revision, with active Store/Inventory SELECT RLS and
  no anonymous/client write access. Private jobs/errors/stock/claim proofs remain
  private. Its worker trigger notifies only semantic status/generation changes,
  not each cursor page or lease heartbeat. It has no Submit/import hook and does
  not lock original category-status rows from those transactions.
- Existing date-scoped Realtime adds one filtered table subscription and reuses
  the 300 ms coalesced directory refresh, including reconnect refresh. No timer
  polling, item-list reload or automatic category claim. Pending/review category
  cards prevent premature entry; the server remains authoritative under races.
- Initial source readiness is observed on Submit's existing event. After report
  publication the worker's next fan-out invalidates prior ready badges; completion
  changes arrive after the status transaction commits. Network delivery latency
  and offline connectivity still apply; this is not a zero-latency guarantee.

Activation preserved all current allocations, lines, queue rows, picking RPCs and
worker/cron settings. The read-only sample returned all 28 branches / 56 ready
sections; directory execution was 46–74 ms. An unrelated self-maintained cron job
639 changed independently during verification; it was not modified by this work.
Receipts: `local_development/mobile_picking/readiness_activation_20261209.json`
and `readiness_server_check_20261209.json`.

Tests cover independent ready/pending sections, unknown legacy metadata, pending
entry prevention, live coalescing without item reload or lost scans, narrow-screen
layout, RLS/client-write denial, stale publication invalidation and offline pins.
The background integration suite also passes with the new notification trigger:
paused-worker concurrent Submit 0.302 s, complete ledger replacement 1.665 s.
No real branch was submitted/scanned/uploaded by these regression tests.
