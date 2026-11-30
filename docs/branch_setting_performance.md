# Branch Setting performance

Reviewed Branch Setting release, 30 November 2026. The user authorized publication
of this feature to master. No database changes or holiday scheduling are included.

The page previously put one complete `DataTable` inside nested scroll views.
Each search character rebuilt all rows and reran option sorting and display-name
processing. The replacement keeps all branches available but mounts only the
visible rows and a two-row cache on each side. Fixed column widths and a 96 px
row extent avoid intrinsic table measurement. Column headings stay visible;
independent horizontal and vertical scrollbars remain at the viewport edges.

Search text, filter options and branch counts are prepared when branch data or
authoritative group metadata changes. Search/filter notifications rebuild the
controls and results without rebuilding the header or summary cards. Searching
is immediate and local, and includes the group 71 display name. Filters retain
their original scope and weekday matching. No branch records are paginated away.

The account-keyed Inventory shell retains Branch Setting after its first visit,
alongside the existing Overview retention. The page keeps search, filters and
both scroll offsets when revisited. Becoming visible requests a fresh read while
retaining the previous table. Loading and refresh errors do not erase those rows.
Pending duplicate reads are suppressed; starting a save fences older read
responses and errors. Saving retains the existing repository write and full
post-save read. Raw identities, order-day values and all limits remain unchanged.

At the user's request, the original cyan-to-blue header and its three compact
translucent Total / Active / Inactive cards are retained. Duplicate summary
cards below the header are removed. All six filters share one row (scrolling
horizontally on narrow screens), and search sits immediately above the column
headings inside the table. The initial release preserved the editor behavior;
a transparent Material around its activation tile fixed Flutter's hidden-ink diagnostic.

Export downloads one Excel sheet with every setting for all branches matching
the current search and filters, including rows outside the viewport. The button
is disabled for empty results, pending reads/saves and an ongoing export. Export
captures its scope before starting and never queries or writes branch data.
The table and workbook include `Orders / Week`: the number of unique configured
weekdays, normalizing full names and three-letter aliases. This describes the
schedule, not historical submitted orders; inactive branches retain their
configured schedule count. Excel preserves group 71 display labels, typed
numbers, real dates, blank missing dates, filters and frozen headings/branch.

## Verification

`tool/test_branch_settings.ps1` runs the Excel checks, real Chrome widget checks and the
existing Overview retention suite. It temporarily serves the pinned Flutter
CanvasKit files and Roboto font, then removes only the files it created.

The browser suite covers 500 branches with fewer than 15 rows mounted initially,
scrolling to the last branch, all six filters, immediate search, asynchronous
group 71 labels, preserved rows during refresh/failure, return navigation,
account-keyed page reset, raw identities through Edit, and a save overtaking an
older read. Layout checks use 1450×900, 700×650 and 390×700 viewports. Optional
`-CapturePreviews` writes encoded test previews into the temporary runner log.

This verifies bounded rendering and behavior, not a production FPS or latency
benchmark. Server permissions are unchanged. The follow-up includes
`branch_group` in the existing settings reads.

## Branch editor and Company follow-up (publication approved 30 November 2026)

Zone, Area, Branch Type, Zone Manager and Zone Manager Email in the editor use
searchable suggestions from the existing loaded `branches` records. Each offers
Other, which switches that same fixed-height field to manual entry, with an arrow to
return to its searchable list without losing the draft. Unsaved or cancelled values never enter the
shared suggestions; the existing successful save and subsequent authoritative
branches read make a new value available on later visits and other devices.
No separate lookup table, new query, optimistic global option or schema change
is needed.

Choosing a Zone fills its single known manager and email. Conflicting manager
or email associations remain unselected for an explicit choice. Selecting a
manager resolves its email within the chosen zone, or uses a unique saved
association if that manager has no records in the zone. Changing Zone clears
stale manager/email inputs; fields reset cleanly from Other to known values.
Existing values and unsaved manual inputs remain visible if suggestions refresh.
Only the edited branch is saved; selecting a Zone does not update other branches.

The editor uses one 54 px field geometry, 14 px values, consistent floating
labels, pale backgrounds and outline colors for text, numbers and selections.
Fields wrap into fewer columns on smaller screens. Activation and the save /
cancel actions stay in a bordered fixed footer outside the scrolling form;
the rounded white modal clips its contents to keep the lower corners intact.
Desktop and phone browser checks cover equal heights, Other mode and return,
full footer visibility, original saved values and screenshots of both layouts.

Company is a fixed APG / 71 selector backed by the existing nullable
`branches.branch_group` field. Both normal and legacy reads include that field;
updates/inserts retain the raw branch identity. Unassigned groups stay
unassigned unless explicitly selected. The saved group is also exported as a
text Company column, and freshly loaded groups take precedence over cached
labels so a Company change updates the 71 prefix immediately. Successful group
or name changes refresh shared display metadata in the background. No schema
change or production branch-data edit was performed while preparing this follow-up.

Verification for this follow-up: all 23 tests passed (5 model/Excel, 16 Chrome,
2 Overview retention). Scoped analysis of the editor, helpers and tests is clean.
The shared data source and Bloc have no new diagnostics; their 26 informational
messages match the published baseline. Publication uses a clean worktree and
retains all protected Online Overview files byte-for-byte.
The standard JavaScript web Release build passed with the deployment base path;
local validation used non-production placeholder configuration. No built bundle
or environment file is included in Git.
