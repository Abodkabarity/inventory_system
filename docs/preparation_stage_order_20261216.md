# Preparation monitor stage order

The user requested work-stage ordering for the monitor metrics and a distinct
Partially completed state when one section has finished both preparation and
verification and is export-ready while another section remains unfinished.

Metric order is All Branches, Not started, Preparing, Partial preparation,
Waiting for scanning, Scanning in progress, Review required, Partially completed,
Completed, Completed & Exported. Review has priority over partial completion so
unresolved issues remain visible. Partial completion has its own teal treatment,
count and filter, distinct from uploaded partial preparation and full completion.
Section cards continue to show the other section's exact work stage.

Completed and Finish branch still require every nonempty section to be fully
uploaded, scanning completed and export allowed. An empty section adds no work.
A stored finish marker cannot make an incomplete branch finished. Individual
section Excel remains separately available; Both and Finish remain blocked for
partially completed branches. Existing finished-last branch sorting is unchanged.

This uses existing monitor fields only. There are no API/schema/request/polling,
permission or stock/preparation/verification/export writes. The user subsequently
authorized this scoped Git master publication without waiting for deployment.
No new Release or APK is included.

All 56 Store picking/verification tests passed, with one existing skip; focused
analysis is clean. New tests cover partial upload versus completed section,
review precedence, mixed scanning/waiting sections, zero-item sections,
individual/Both export gates, stale finish markers and metric order/filtering at
390 and 1460 pixels with a finish-capable fake repository. Updated and visually inspected the monitor desktop and scan review goldens
(the latter includes the reordered monitor in its backdrop). Evidence is under
`outputs/preparation_stage_order_20261216/`.
