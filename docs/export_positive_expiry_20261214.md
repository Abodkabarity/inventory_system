# Positive-stock export expiry repair — 2026-12-14

The same SKU/batch appeared more than once in the verified report. Export summed its quantity but selected the earliest expiry even when that row had zero stock. MOOV A0977 consequently inherited January 2029 from a zero row instead of May 2029 from its 47-unit positive row. Two other exported products had the same defect.

Installed `20261214082229_export_positive_stock_expiry.sql` atomically. Ordinary stock ignores nonpositive rows when choosing its representative date, retaining signed totals. Export groups by actual expiry, selects a single positive expiry bucket per batch that covers the recipient when possible, and otherwise selects the largest usable bucket. It never sums different dates into one dated output; negative adjustments still conservatively cap the batch's total capacity. Existing commitments are deducted. The raw donor reader uses the same buckets; reclaim eligibility ignores expired zero-row dates.

Preserved the existing donor eligibility, physical/offline protection, locks, retained budgets, validation/review gates, receipt handling, workbook columns and existing valid batch preferences. Stored plans/old files are not backfilled: a new Export recalculates their dates against the current verified report. Same batch number may remain when its actual stock is sufficient.

Disposable SQL regression passed: expired zero duplicates, earlier zero duplicates, multiple positive expiry buckets with insufficient early capacity, unknown positive expiry, signed negative quantities, regular/raw readers, unchanged preparation evidence, repeat idempotency and shortage rollback. Activation changed four functions only; 454 other functions, 264 policies, all existing grants/owners/security modes and 23 business table fingerprints stayed unchanged. No real export/order/scan/stock write was performed by the agent. Post-commit definitions and exact migration readback passed.

Evidence: `outputs/export_positive_expiry_20261214/`, including the SQL result, activation receipt, rollback definitions and read-only live check. No Git commit/push, web publication or APK/Release build.
