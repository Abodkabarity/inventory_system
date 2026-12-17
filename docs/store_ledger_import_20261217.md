# STORE batch stock updates · 17 Dec 2026

## Operation

In Preparation monitor, choose **Import STK Ledger Batch**, choose the original single-sheet ERP .xlsx (APG, STORE, By Batch, today), and press **Import**. No typed date, row count or second confirmation. Check status recovers a lost reply using the original receipt. If a newer report wins, download a fresh report. No automatic retry of a failed export.

The original ERP workbook has no report date or signed independent grid total. The browser supplies the file modification time. The server checks UAE day, work cycle and publication age. A file re-downloaded today with the wrong ERP date filter cannot be reliably distinguished by this metadata. The user must select the full current STORE report in ERP. The parser validates 13 columns, contiguous rows and worksheet dimension, XML checksums, STORE rows, product identity, dates, numeric totals and Actual Qty. It preserves signed fractional source values. The preview counts distinct product/batch/expiry combinations with a batch number. Import is for trusted active Store and Inventory accounts only.

## Runtime

* Two SQL migrations 20261217090051 and 20261217090335 were installed and read back. The first ledger in a UAE work cycle signals pending submissions. New submissions use the current ledger. Later publications during the same cycle leave finished jobs ready. A partially processed job keeps its cursor and reads the latest verified stock for the next page.
* Existing work, offline claims, scanner counts and approvals are preserved. Refreshing the ledger does not add stock to an already downloaded zero-quantity line. The existing transfer planner preserves covered rows and repairs uncovered whole boxes. It reports all stock shortages in PT409 details and rolls back the complete file on failure. Historical files follow the existing historical path.
* The scheduled service-role API and the authenticated Store RPC share one private publisher, revision checks, locking, exact verification, latest-report retention and immutable receipts. The UI reads the update time from the normal monitor snapshot. No polling or per-scan calls.
* Ship the Flutter web changes together with web/index.html, both picking_ledger scripts and their local JSZip 3.10.1 and sax 1.6.1 dependencies and licenses. No Release or Git publication for this task.

## Checks

* Python tests under mobile_order_picking/test include store_import_db_test.py, manual_ledger_import_db_test.py and store_stock_concurrent_db_test.py. All stock writes are synthetic, isolated from real order and stock tables. The concurrency fixture uses two sessions in disposable schemas.
* The final 11,270-row SQL fixture ran in 0.865 seconds inside the importer with an 8-second statement limit. This excludes client upload time. A separate large direct PostgreSQL payload test experienced slow transport. The actual browser-to-production write was intentionally not performed.
* Browser test tool/store_ledger_reader_test.cjs exercised the existing local ERP download with 11,270 rows, 7,234 items and 9,816 product/batch/expiry combinations. Totals matched the live ledger. Corrupt content, header, branch, dimension and quantity checks passed.
* Flutter tests under test/picking_monitor, scoped analysis, and a web debug build. Local proof and deployment receipts are under outputs/store_import. No export, stock replacement or session release was performed on business data.
