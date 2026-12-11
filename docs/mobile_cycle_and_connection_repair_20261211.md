# Verified-ledger cycle reset and mobile connection repair

The user reported a zero reservation for BOBBI BABY SHIELD (`16-02-13355`), then
asked to stop previous-cycle reservations consuming the new verified stock report.
They also reported Reconnecting and Reserved offline while internet was available.
The final instruction was to complete repairs without building or sending an APK.

## Reservation policy and activation

Installed atomically with matching migration-history entries:

- `20261211061849_mobile_verified_ledger_cycle_reset.sql`
- `20261211062825_mobile_realtime_role_channels.sql`

A verified publication from a later UAE 9 PM work cycle ends effective stock
consumption by all earlier-cycle allocations and retained budgets, including old
offline pins. Existing rows, counts, audit and immutable operation receipts remain
history. No release happens merely at midnight, from elapsed time, or from a
failed/unverified/same-cycle report. New attempts to edit a retired cycle are
rejected; exact existing operation receipts retain their replay behavior.

The existing bounded worker repairs current-cycle reserved capacities by adding
available FEFO stock. It cannot reduce an existing batch, change confirmed/uploaded
physical results, or reserve twice. Capacity-only growth on a downloaded owned
line preserves its revision, so a frozen offline upload made before the growth
still replays correctly. Category/ledger/SKU locking and receipt authorization
remain in place. No new cron, Submit allocation or per-scan RPC was introduced.

Activation verified identical hashes for all seven business tables before and
after DDL. Eight intended functions changed, one private helper was added, and
430 other existing function definitions stayed identical. Background allocation
then processed the existing real current-cycle queue, as authorized by this repair.

Final read-only audit:

- 58 sections completed, 3,782 processed items, zero reviews/failures.
- 6,769 historical allocation rows remain, with effective old consumption zero.
- No duplicate line/batch allocation, line total mismatch or batch overallocation.
- Ayla Branch / General / BOBBI now has Qty 1 of required 1, with the valid blank
  batch retained; its owned revision remains 2.
- Five representative stock reads took 170–207 ms including network round trip.

## Mobile and shared connection changes

Preparation and verification previously used the same Supabase channel topic on
the same client. Joining verification can close an existing same-topic preparation
channel. Each surface now has its own topic (`mobile-pick-live`,
`mobile-verify-live`, `mobile-monitor-live`) scoped by work date. The added observer
authorization allows only active Store/Inventory users to read Presence on exact
verification/monitor topics; it grants no observer writes or arbitrary topic access.

Preparation authenticates each channel join, replaces failed subscriptions with
bounded 5/15/30/60-second backoff, cancels retries when leaving, and restarts a failed
watch on foreground return. Directory HTTP reachability is tracked separately
from Realtime, so a failed live subscription no longer claims that internet is
offline. `Reserved for device` with a lock icon explains ownership separately from
connection state. The raw server state and guarded Store handoff remain intact.

Opening/resuming/explicitly refreshing a downloaded workspace can read repaired
server budgets. The local merge accepts only monotonic budget growth on the same
reserved line, preserves saved local counts and dirty revisions, and skips frozen
sync/edit/leave payloads. Saves and exit cannot race this merge. Normal per-item
scan/count work remains local and survives disconnection.

## Validation and delivery boundary

- All 105 mobile tests and 36 Store monitor/verification tests passed.
- Actual Supabase SDK loopback WebSocket test reproduced separate subscriptions
  and recovered a rejected join without verification closing preparation.
- Disposable PostgreSQL tests covered cycle cutoff, same-cycle/failed-upload
  protection, pinned zero-budget growth, frozen count replay, retained stock,
  duplicate prevention and narrow read-only observer authorization.
- Focused mobile/shared/Store analysis reported no issues. Updated device-reserved
  golden was inspected. No physical handset/camera or production app UI test was
  performed, so these results are not a physical-device frame-rate measurement.

Evidence is in `outputs/cycle_reservation_reset_20261211/`, including
`activation_receipt.json`, `final_read_audit.json`, worker pages and test logs.
The failed disposable fixture's two exact test schemas were cleaned up.

Backend repairs are active. Mobile/shared/Store source repairs are local; the
previously delivered `1.0.7+8` APK does not contain them. No new APK was built,
and no Git push or web publication was performed during this repair.
