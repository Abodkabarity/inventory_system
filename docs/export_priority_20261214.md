# Prepared export priority over untouched automatic reservations

During the user's mixed legacy/app rollout, a legacy-prepared branch can still
have unused automatic app reservations. The user explicitly requires a prepared
branch's export to take priority. They clarified that the displaced OTHER branch
gets another real batch if one exists, otherwise remains without batch capacity.
The exporting file itself must continue to use available, real report stock.

For the discussed MOLICARE example, Bateen has two prepared units, the latest
report has two, and SAMA has an untouched automatic reservation of one. On a real
approved export, Bateen may take that unused reservation, retain its two-unit
batch and leave SAMA with another batch or zero reserved capacity. No SAMA
reservation was actually moved during implementation or validation.

Only current-cycle system-owned reserved/prefetched lines qualify. A scanned,
handled, corrected, confirmed, uploaded, retained or previously exported line is
protected. Active category claims, offline pins, a working verifier or a positive
saved verifier count also protect the donor. This prevents a hidden offline count
or actual prepared stock from being reassigned. Existing preparation, scanning,
source-hash and Store difference/issue review gates still apply before export.

Donor category advisory locks are acquired nonblocking before ledger SHARE and
the existing sorted SKU locks. Busy categories are skipped; donor eligibility is
rechecked under those locks and a row lock immediately before any mutation. Only
the required batch quantity is released. Original prepared allocations, results,
verification evidence and operation receipts remain unchanged. The donor keeps
its expected order, while reserved capacity/revision and allocation rows change
with before/after audit events. A zero-capacity donor remains untouched/reserved,
with no fabricated blank-batch allocation or automatic Not found result.

After the prepared branch's final plan consumes stock, the existing FEFO worker
allocator refills displaced donors from remaining stock. It cannot take back the
recipient's newly protected capacity. Repeated exports create no repeated release
events, growing holds or duplicate receipts. A shortage or later failure aborts
the entire file, including all earlier donor updates and audit/plan changes.

Monitor refresh is coalesced once per affected donor branch, rather than running
for every changed product. The caller's previous refresh setting is restored on
success/error. Existing 20-second server/5-second lock limits are retained. Busy
stock and statement cancellation return clear PT409 messages saying no partial
transfer was saved. Network uncertainty remains retry-safe through the persisted
plans/receipt keys and current donor state. No per-scan network work, new cron,
Submit allocation or import allocation was added; the six-column Excel is unchanged.

Installed `20261214073120_export_priority_unstarted_reservations.sql` on
14 December 2026. One existing export function changed and two revoked private
helpers were added. Activation used an atomic repeatable-read comparison proving
454 other function definitions, all 264 policies, existing grants/owners/security
modes and 23 protected business-table fingerprints unchanged. No real order,
preparation, scanner count, export, reservation or report write occurred during
activation. Exact post-commit source/history readback passed; API reload notified.

Disposable SQL checks:

- Demonstrated the old shortage, then a priority export that retains its prepared
  batch; donor gets an alternative, or qty zero with no allocation if none exists.
- Busy category locks, online claims and pinned offline sessions prevent donation.
- A later product shortage and an injected cancellation AFTER donor modification
  roll back all prior updates and audit/plan writes. Retrying is idempotent.
- The prepared-branch regression still prevents stealing already prepared stock
  and concurrent exports cannot overallocate a shared batch.
- A full 279-positive-product fixture, with General 118 and Medicine 161, made
  every SKU require priority. Both exported in 3.408 seconds including connection
  round trip; a repeat took 1.474 seconds. A real locked SKU produced the friendly
  bounded error in 5.707 seconds. These are synthetic fixture timings, not a
  production latency guarantee. The real Bateen order was not exported for timing.

Evidence: `outputs/export_priority_20261214/`. All disposable schemas were cleaned
up. No Release/APK was requested or built. Git publication was subsequently
authorized by the user after the successful checks; publication evidence is kept
separately from server activation and real business data.
