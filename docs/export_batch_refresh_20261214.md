# Automatic final export batch validation

The user explicitly requested a ready Transfer Excel without batch suggestions or
a Store confirmation. On current-cycle export, covered batches remain unchanged.
When a batch can cover part of its assigned quantity, that part stays and only the
deficit moves to available batches, in FEFO order. A new earlier-expiring batch does
not cause a valid existing batch to move. Expired, missing and depleted stock cannot
be used. Blank batch numbers and unknown expiry retain the existing compatibility.

The current approved prepared total is unchanged, including Store corrections.
Not found/zero rows remain excluded. Full preparation, independent completed scanning
and the existing quantity/preparation-issue Store approval gates still apply. Batch
substitution itself has no additional prompt or confirmation.

The report must be the latest complete verified APG / 68 / STORE publication valid
within the same Dubai 9 PM work cycle. Export holds the existing category locks,
ledger SHARE lock and sorted existing SKU advisory locks. It rechecks the approved
source after waiting. The importer retains its existing staging/publication flow;
no allocation is added to Submit or ledger publication. The bounded export lock
window can briefly serialize a concurrent publication, then releases atomically.

Private final plans preserve their previously valid rows on subsequent downloads.
Additional export holds are visible to ordinary stock allocation, background jobs
and other branch exports under the same SKU locks. The effective original budget
is reduced only for the moved portion, so the moved quantity is not charged twice.
Physical allocation rows, preparation results, verification snapshots/hashes and
original operation receipts are unchanged. Later preparation increases count their
delta; existing retained capacity remains conservative. Extra export capacity is
branch scoped until the verified cycle retirement rules release its effective use.

Each immutable export receipt records the report generation, source-file hash,
report/import dates, original approved export fingerprint and final response. A
repeat with the same source/report/plan creates no duplicate receipt or growing
hold. A changed report revalidates the file. A shortage for any product rolls back
the entire file's new plans/holds/receipt, including previously processed products;
the English error names the missing product and quantity. There is no partial file.
Medicine + General is one transaction. No new polling, cron or per-scan RPC exists.

The original six ERP fields, names/order, quantity types and workbook parts remain
unchanged. Internal provenance stays out of the file. Legacy mobile export callers
route through the same validation so there is no public read-only stock-check bypass.
Historical-cycle exports retain the original read-only behavior. Reconciled current
sections are refused for refreshed export, preserving the prior Transfer evidence.

Migration `20261214062544_export_invalid_batches_refresh.sql` was activated on
14 December 2026. Three existing functions changed: stock and the two public export
endpoints. Four revoked private functions and three private RLS-enabled tables were
added. Assertions confirmed 448 unrelated function definitions, all 264 policies,
existing function grants/owners/security modes and 20 protected business-table
fingerprints (including the uploaded ledger) unchanged. New tables were empty.
No real export, order, scan, stock/report refresh or account was performed. Exact
post-commit source/hash readback, normal stock reads, empty-table checks, budget
substitution/growth checks and VOLATILE endpoint metadata passed. PostgREST schema
reload was notified. Target-project MCP remains unavailable; the existing direct
PG connection and atomic checks were used.

Validation used generated disposable schemas only:

- Valid original batches stay unchanged even when earlier stock appears.
- Missing and partially covered batches are replaced only for their deficits.
- Two branches can consume exactly the available combination without charging
  moved original reservations twice. Concurrent exports for 3 available pieces,
  with each branch needing 2, allow one file and refuse the other.
- Repeated and legacy exports return the same plan without duplicate holds or
  receipts. Both preserves the same row contract. Ordinary stock sees the holds.
- Expired stock is excluded; insufficient stock rolls back all changes. A fresh
  verified report restores export when it supplies the missing quantity.
- Preparation allocations/results, retained physical rows and verification/receipt
  evidence stay identical. Scanner-only/private table access remains denied.
- The existing scanner role/API/RLS/Realtime/parallel completion suite passed with
  the migration installed. One parallel-fixture run collided on the intentional
  shared worker/SKU advisory lock domain; the serial rerun passed and cleaned up.
- Actual refreshed SQL rows were encoded and checked against the exact six-column
  ERP template, including unchanged non-data ZIP parts/header, batch values and
  quantity types. The existing larger workbook/export check also passed.
- The five-product refreshed export measured 181.47 ms round trip in the fixture;
  this is a synthetic measurement, not a large-order or network latency guarantee.

Evidence: `outputs/export_batch_refresh_20261214/`, including activation receipt,
post-commit checks, SQL/permission logs, refreshed JSON, the synthetic workbook and
workbook test. All generated fixtures/publications were removed. Backend protection
is active through the existing API without a UI deployment. No Git push, website
publication, APK/Release build, real report fetch or physical-device test was done.
