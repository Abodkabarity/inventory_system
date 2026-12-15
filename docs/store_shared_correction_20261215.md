# Store physical-quantity shared-batch correction — 2026-12-15

Jimi Medicine / ALDACTONE 16-01-00252 had uploaded Not found Qty0. Store attempted
Qty1 with Barcode unreadable, but store_pick_correct still required unreserved
stock. Latest verified B36227 actual Qty was positive (14 at diagnosis). The
mobile shared planning change had not extended this separate Store correction
path. No real correction is executed for diagnosis or testing.

Migration 20261215082925 extends Store correction after reusing own retained
capacity and free stock. Only the remaining increase uses a real positive latest
verified report batch in FEFO order, even when others reserve it, matching the
user's explicit nonexclusive preparation rule. Positive expiry buckets must have
positive signed batch totals; expired/nonpositive batches cannot be invented as
alternatives. Original order ceiling, category/ledger/SKU locks, barcode/outcome
rules, exact receipt replay, reductions/retention and review invalidation remain.
No other device, claim, allocation or revision is changed. Latest-stock final
export coverage and approval/whole-file rollback gates remain mandatory.

Also cap the unused shared-plan part of offline_update_payload by the remaining
original order capacity and omit zero-capacity hints. A Store correction may have
already materialized capacity independently; reopening must not count the old
unused proposal a second time. Historical plan evidence stays unchanged.

Disposable full regression reproduced the old positive-stock refusal and passed
Qty0-to-1 unreadable correction, exact replay, unchanged other branches, order
ceiling, zero/expired refusal, issue review/approval and successful real-batch
export. A later real stock shortage still blocked the export without partial
plan writes. Focused copied-shape regression reproduced the doubled reopened
budget, then proved it stays at the order limit with no zero-quantity batch hints.
No live branch quantities or approvals were modified by these tests.

Installed migration 20261215082925, SHA256
`9c7988caeccd3b45a4bcc432a851460ce23a45b02cbf400febd1f5dbe70a118b`.
Activation changed two existing function bodies only, preserving 462 other
functions, all 264 policies, owners/grants/security modes and 24 business-table
fingerprints. Exact post-commit readback passed; zero real business writes.
No new API/table, client request, polling or APK requirement. Evidence is under
outputs/store_shared_correction_20261215/. Do not reapply an installed migration.
Close & refresh, reopen the Store quantity editor and retry the intended value;
the agent does not enter or approve a real quantity on the user's behalf.
No Git push, APK/Release or web publication is performed for this repair.
