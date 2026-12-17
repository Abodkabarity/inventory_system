# Preserve ERP batch identifiers in import and export

ADNOC999-AD General / 16-02-06334 exported batch 55125 A without the trailing
space present in the source ledger. Stock readers normalize reservation keys
with btrim. Keep those accounting keys stable and restore the exact source
identifier when returning workbook rows, including cached finished downloads.

Migration 20261217114000_exact_erp_export_batch_text adds one revoked private
stable helper and changes only the final public export response. Match the
item, normalized batch and exact expiry, using positive source rows. Preserve
original quantities, order and dates. A historical batch absent from the current
report retains its saved identifier. Multiple positive raw identifiers differing
only in outer spaces fail explicitly instead of inventing a merged identifier.
Internal allocations, holds and preparation history are untouched by activation.

Browser and automation import already store raw batch text. A native Chrome
file-picker/worker regression verifies outer/internal spaces and leading zeros
survive in the canonical upload payload. Store Flutter workbook regression and
independent openpyxl readback verify the exact batch cell and numeric quantities.
Rollback-only SQL covers spaces, zeros, duplicate zero-stock rows, expiry buckets,
ambiguous identifiers and private ACL. Complete ADNOC General export was rehearsed
inside a rolled-back transaction and returned the exact source batch and Qty 1.

Server activation preserves 473 unrelated functions, existing function ACL/owner,
and ten protected business-table fingerprints. No source import, real transfer,
Git publication or APK. Evidence is under outputs/exact_erp_batch_text/.
This verifies the generated file, not ERP acceptance of an actual uploaded file.
