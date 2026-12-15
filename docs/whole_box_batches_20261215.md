# Whole BOX batch allocations — 2026-12-15

User requires whole boxes taken independently from each real batch. A 4.5 balance may provide 4, leaving 0.5 untouched. Subunit batches cannot be pooled across batch numbers. No source ledger rounding, quantity clipping, invented stock or automatic physical-history backfill.

## Installed server change

Migration `20261215094539_whole_box_batch_allocations.sql` is active. SHA256: `bc9ded05dc4b7b4f2c62c6f3041957bd9ab026d4b4232d3d92067d5daf7494d9`.

- Available regular/export capacity and each actual new take use the complete nonnegative BOX portion after signed balances and commitments. Existing stock data remains exact. Deficits split into whole takes across batches; real shortage rolls back the entire export.
- Final export repairs old fractional plans on the next user Export, preserving original prepared quantities, physical evidence, order/verification/Store approval gates and six-column workbook format. Repeated exports remain idempotent. Private hold/retained bookkeeping may preserve exact historical fractional differences; these are not fractional physical takes or workbook rows.
- New preparation plans can contain multiple real positive-stock batches. Private `whole_shared_batches` tracks claim-scoped immutable snapshots and consumed complete units, with RLS/no client grants and no foreign key to rotating claim IDs. Old shared-plan evidence/receipts remains intact. Other online/offline devices are unchanged; final export still enforces real availability.
- Only untouched reserved planning fractions are normalized on actual synchronization, with before/after audit and unchanged revision. Saved physical results/history are never rewritten by activation. Request replay precedes validation and all new sync remains transactional.
- Retained backing may use exact component records of the SAME batch to supply a whole take; it never combines different batch fractions. Quantity entry rejects decimals rather than rounding input. Reductions retain their difference for the same branch under existing cycle fencing.
- One grouped section planner call on download/upload, no new scan RPC, polling, scheduler or Submit work.

Activation changed 15 functions, added one revoked private helper/table and preserved 449 unrelated function definitions, 264 policies, all existing grants/owners/security modes and 24 business-table fingerprints. The new private table was empty at activation. No real export, order, stock refresh, scan, review approval or manual allocation was performed.

## Client source

Preparation rejects nonwhole Qty, takes complete units from each downloaded batch and fails before persistence if whole coverage is insufficient. The explicit authoritative `whole_box_v1` payload can replace a legacy fractional plan while retaining dirty counts and exact base revision. Frozen sync/open/leave requests remain fenced and unchanged. The repository persists the policy marker. Sources/tests copied into the original workspace after checking the three original source files matched HEAD. No APK, Release, Git push or web publication.

## Verification

- Full mobile suite: 144 passed. Final cache-upgrade adjustment: all six whole/offline workspace checks passed; focused analysis clean.
- Disposable full SQL fixture: legacy fractional physical allocation -> whole export, 4.5 usable balance, integer multi-batch split, subunit-only shortage with full rollback, repeat export/receipt idempotency, whole stock reader, decimal Store rejection, real owned offline prepare/sync/replay against a legacy fragmented reservation.
- Separate disposable copied-table tests: real per-batch shared limits, skipped subunit batches, split plans, repeat materialization, audited reserved normalization without revision change, exact same-batch retained backing.
- Five-product fixture export round trip: 271.29 ms (not a production latency guarantee).
- Independent post-commit function/migration readback and read-only stock checks passed. SAMA URISOL `16-01-03227` remains prepared Qty 3. OM19325 has 12 complete available units; tiny batches expose 0 usable boxes. Next Export can allocate 3 from OM19325. No real export was executed by the agent.
- Read-only SAMA Medicine preflight: 156 positive submitted products, zero whole-box stock deficits at this snapshot. Future external stock changes are revalidated by Export.

Evidence: `outputs/whole_box_batches_20261215/`. Do not rerun the old draft migration generator; the migration file is the tested/installed source.
