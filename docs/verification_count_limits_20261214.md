# Verification order quantity ceiling

Mobile and Store Verification Scanning now refuse an item total above its original
order quantity. Repeated scans add to the current persisted total; editing a saved
row replaces the total. The preparer's actual quantity does not define this limit.
Within-order differences still need the existing Store review and approval.

Both clients display a white dialog saying **The entered quantity is invalid.
Please check and try again.** No correct quantity or remaining allowance appears.
Rejected input stays available for correction, and previous saved counts remain
unchanged. Mobile saves now persist before closing the input dialog. Desktop keeps
its barcode/quantity entry after rejection and restores quantity focus. Successful
saves retain existing feedback and next-scan focus behavior.

The shared controller validates before the local write, under its existing save
lock. It uses a separate `count_limits` map downloaded with an owned verification
claim; BlindProduct/catalog widgets never receive a quantity field. This map is
validation data on the device, not encrypted secrecy against device inspection.
Preparation quantities remain absent. Normal offline scans need no server calls.
An existing downloaded session without this map must connect once to load it using
the exact original owned claim. This upgrade preserves local counts and does not
reacquire the section or replace an uncertain upload payload. Missing limits fail
closed rather than accepting an unlimited count.

Installed `20261214041535_verification_order_count_limits.sql` on 14 December.
The server recomputes limits from scoped daily-order movement totals and checks
the entire submitted count array on both leave and finish. Duplicate item arrays
retain the original refusal. Ownership, barcode, independent-person, work-cycle,
preparation-complete and export/approval guards remain. Original durable receipts
replay before new validation. A definitive PT422 refusal commits no receipt and
the new clients unfreeze only that rejected pending intent, preserving counts for
editing. Transport uncertainty preserves the exact original pending request.

Activation changed two existing functions and added one revoked private read
helper. All 440 other public/picking function definitions and all 16 captured
business-table fingerprints matched before and after; no real scan, order,
reservation or historical data was written. An independent post-commit read
matched limits to current source lines for 59 Medicine and 53 General products.
MCP SQL/advisor access was denied by the connector; activation/read-back used the
existing guarded database connection. Function privileges were checked directly;
no advisor success is claimed.

Validation completed:

- All 123 mobile tests passed, including repeated additions, exact boundary,
  replacement/reduction/zero, offline restart, double Save, huge input, old-session
  upgrade, generic dialog, unchanged saved quantities and uncertain-request recovery.
- All 39 Store monitor/scanner tests passed; the final affected set of 10 tests
  passed again after final input-error handling changes. Desktop repeated scans
  and Enter/Save preserve the form after an error and focus after a valid save.
- Disposable PostgreSQL fixtures passed ownership-scoped limits, direct finish/
  leave overcounts, duplicate splitting, refusal rollback, immutable receipt
  replay, order-vs-preparation distinction, mismatch export gating and anon denial.
  No real orders were used in those tests.
- Focused mobile/shared/Store analysis passed. The 4,000-product performance
  fixture retained zero per-scan RPCs and five counts across restart. It measures
  Flutter tests on this computer, not physical-camera performance.

Evidence: `outputs/verification_count_limit_20261214/` contains activation/read-back
receipts, function backups, client test and analysis logs, and performance evidence.
Client presentation changes remain in source. No APK/Release build, Git push,
web publication or app-store publication was performed.

## Requested master publication — 14 December

The user subsequently authorized pushing this update to master and stopping once
the remote commit is confirmed, without waiting for deployment. The isolated
publication checkout passed 25 affected mobile tests, 10 Store tests and scoped
analysis. Publication includes only this quantity-ceiling implementation, its
tests, installed migration history and documentation. No APK or local Release
build, report/demo data, protected features or workflow changes are included.
Push confirmation is recorded separately under outputs/verification_count_limit_20261214/publish/.
