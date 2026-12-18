# Online Master trial
Approved for active Inventory account 94c7aa76-bc23-40e4-8c9a-f2cb9636c821 only.
The navigation, reader and download retain the account restriction. The server
also checks the current active Inventory role on every request.

Online Overview opens the Online Master trial. Existing All branches and Online
only tabs remain available. The Excel button downloads one prepared workbook with
Product Level (40 columns) and Branch Level (26 columns), matching the supplied
column dictionary. Every chunk is generation checked and the final download is
validated with SHA256 before saving.

The prepared study is dated 17 December 2026, with 8,110 Normal Purchase products
and 16 open online branches. PIXEL/APG – PX is excluded. Seven agreed large
branches are hubs. ABC takes the higher online/group rank, preserving special
ranks. Cover uses 90 days of branch online sales and a 21-day target.
A required new product with no positive sales gets 1 Qty when the first MRN is
within six calendar months. Older products need review.
B uses hubs and the product's two best branches, C its two best branches.
Proposed replenishment uses whole Qty and cannot exceed STORE stock.
Sales value uses current Retail and is labelled accordingly. The snapshot is a
dated comparison and is refreshed by preparation, not by the Reload button.

The isolated RPC serves only prepared private data. No client may read the
private tables directly. No ingestion, order, stock or reservation is written.
Private input captures and the workbook are excluded from Git.
