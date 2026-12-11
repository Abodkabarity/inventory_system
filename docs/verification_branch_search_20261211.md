# Verification Scanning branch search and 71 labels

User requested an easy branch search on the Store Verification Scanning directory
and the previously agreed 71 prefix for branches in that authoritative group,
followed by publication to master.

The name-first directory now has a visible Search branches field. It filters
loaded branches immediately without Enter or any server request, ignoring case,
leading/trailing/repeated whitespace. It matches raw and displayed names, including
71, shows the matching/total count, offers Clear and explains an empty result.
Existing incomplete-first/completed-last ordering and live refresh are preserved.

Use the existing StoreBranchIdentityRegistry metadata already loaded by the app:
only group 71 gets the prefix, and an existing `71 ` prefix is not repeated. The
directory and active section header use the display name. Claims, database keys
and barcode/product logic still use the original branch name. Listen to metadata
changes so labels and active search results update without loading products or
adding polling/queries.

Regression checks cover local case/71 search, empty results/clear, live group-label
changes, stable completed ordering and raw branch claim arguments. Visual fixtures
were updated and inspected. No migration, real order/device write or APK build.
Validation/publication evidence: outputs/verification_branch_search_20261211/.

All 38 Store monitor/verification tests passed in the exact publication checkout,
including synthetic ERP export checks. Focused analysis reported no issues.
Only the page, regression tests, two directory goldens and documentation are in
this publication; unrelated working-copy features and protected files are excluded.
