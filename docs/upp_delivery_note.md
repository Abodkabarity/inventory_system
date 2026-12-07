# UPP Delivery Note

Inventory → UPP Analysis → UPP Delivery Note reads the existing
`public.delivery_note_upp` table. The new page uses the shared dashboard theme
with a copper palette, curved header, four pastel metric cards, gentle hover
motion and reduced-motion support. Dark Export buttons use white text/icons;
white and transparent actions use black text/icons.

The register displays DVN No, DVN Date, Item Code, Item Name, Qty, Warehouse,
Reference, Customer, Customer Ref, Unit Type, Batch No and Expiry Date. Search
matches item code/name, DVN, reference, customer and batch; warehouse search also
accepts the authoritative displayed `71 ` prefix. Warehouse/customer selectors,
month and delivery-date-range filters combine with Excel-style column filters
and sorting. Clear filters resets all of them. The current filtered/sorted rows
are exported as `UPP_Delivery_Note.csv`, preserving exact codes, dates and Qty.

All technical source columns are retained internally to identify source rows.
The unique cursor is `(company_id, customer_id, source_month, source_row)`;
source-row numbering can restart for each monthly report. No deduplication by
DVN or item code is performed. Different batches/lines remain separate.

Metric definitions:

- Delivery notes: distinct company/customer/DVN/date combinations.
- Products: distinct nonempty Item Codes.
- Delivery Qty: exact signed decimal sum of Qty, without double rounding.
- Report rows: actual matching source lines.

Metrics and export use the same filtered rows. Source warehouse names remain raw
for matching/grouping; labels, search and CSV warehouse cells use
`StoreBranchIdentityRegistry`. Labels refresh when branch metadata arrives.

## Backend

`get_upp_delivery_notes` is an authenticated public security-invoker wrapper for
the private fixed-search-path `upp_delivery_private.read_notes` gateway. Every
request rechecks the current user's active Inventory authorization. Anonymous
callers have no EXECUTE grant; other application roles and missing auth.uid()
are rejected. The original source-table RLS, privileges and ingestion jobs stay
unchanged. There are no page writes, import actions or maintenance jobs.

Reads use `DataBatchConfig.batchSize` (4,000) and the original composite primary
key. A server checksum covers every source field. Each batch pins/checks the
checksum and returns the full authoritative count. A short shared table lock
keeps that request's count, checksum and returned rows consistent. Changed data
raises `PT409`; the client rejects duplicates, out-of-order cursors and incomplete
results. A failed refresh keeps the prior complete register with an error/Retry.
The API's existing 8-second timeout is unchanged.

## Verification

- `flutter test --no-pub test/upp_delivery_note_test.dart`
- `python tools/verify_upp_delivery_note.py`
- Targeted Dart analysis, web debug build and Supabase security advisor.

On 2026-11-25 the source contained 25,084 lines, 550 delivery notes, 1,619 products
and 94,560.00 Qty. Eight Flutter tests passed, including composite monthly keys,
decimal precision, CSV quoting, complete loading, search/filter/export behavior,
asynchronous group 71 labels, refresh failure and desktop/phone layouts. Live
read-only checks compared every returned value to the table across seven batches,
verified authorization and stale-snapshot rejection, and confirmed the original
checksum was unchanged. The slowest batch took about 1.04 seconds including test
query overhead. The Supabase advisor reported no finding for the new gateway.

The UI is local to this workspace; no frontend publication is authorized here.
