# Preparation and verification section reports

Preparation monitor now displays Prep and Scan elapsed minutes within each
Medicine/General section. These are wall-clock durations, including pauses,
offline work and upload wait, not measured active employee time. Preparation and
verification can overlap and are measured independently. Completed times freeze;
ongoing values use the existing monitor snapshot's timestamp, without new polling.

Preparation starts at the earliest recorded section acquire event within that
branch/order date/category and ends at the authoritative full-section upload
completion. Store review/approval does not extend preparation time. Verification
starts are now recorded privately on a new claim. Leave/resume with saved counts
preserves the beginning; empty cancellation/reset clears it. Heartbeats and review
do not reset it. Verification completion uses its existing completed_at. Historical
and already-working sessions without an actual recorded start show Not recorded;
they are never backfilled from a heartbeat, finish or approval time.

Two separate Excel downloads use the selected displayed work-cycle date:

- Export time report: one row per nonempty branch section, product/upload counts,
  preparers, preparation start/end/minutes/status, verifier, synced scan products,
  verification start/end/minutes/status. It uses the existing loaded snapshot and
  performs no network request. Counts saved only on an offline device are not
  reported as synced.
- Export issues report: uploaded Not found, Partially prepared and Barcode
  unreadable products for submitted active branches in that date. Each row gives
  branch, section, SKU/name, issue, ordered/prepared/short quantity, preparer and
  order date, with an explicit source-changed flag. One guarded read on click
  fetches all branches; it never invokes transfer export or prefetches per branch.

The reports retain Employee IDs/SKUs as exact text and quantities/minutes as numeric
cells. Formula-like names remain literal. Both have grouped contrasting headers,
thin cell borders, alternating rows, automatic filters and frozen headings.
Status cells distinguish completed/ongoing/missing/short/unreadable/unknown states.
The search/report toolbar has a quiet white surface, wider search, consistent
48-pixel buttons, restrained purple actions and a stacked narrow layout. This is
an operational workspace; no decorative hero or new animation/polling was added.
Visual thesis: calm, legible existing Store branding. Content: search, two report
actions, then per-section context. Interaction: explicit download/loading states,
disabled repeated actions, existing focus/hover feedback.

## Backend

Installed 20261216095449_store_section_work_times and
20261216095809_store_preparation_issues_report. Do not reapply them.
The only changed existing function is store_pick_monitor(date). A nullable private
verification column and revoked trigger helper record starts; a date/scope partial
index supports acquire lookups. The monitor enriches existing guarded data and
preserves the branch-finish hash. The single new Store issues RPC reuses the
existing authorization/scope; anonymous and scanner-only access are denied.
No extra per-scan request, worker, cron or business-history rewrite was introduced.

Activation preserved 467 other functions, all 259 current policies, existing
monitor ownership/grants/security settings and 19 business-table fingerprints.
No stock/order/preparation/verification counts/approval/export writes occurred.
Post-commit exact readback passed. Readback round trips were 225.59 ms for the
28-branch monitor and 226.04 ms for 41 issue rows; these are observed samples,
not a production latency guarantee.

## Verification

All 60 Store tests passed with one existing skip; scoped analysis is clean.
Disposable SQL fixtures verified timing lifecycle, historical NULL, handoff/reset,
preparation timing, issue outcomes/date/branch scope, IDs, private access and
unchanged finish eligibility. Fixture DDL/data rolled back. openpyxl independently
validated both sample workbooks, numeric minutes, exact IDs, UAE timestamps,
literal text, borders/colors/filters/frozen panes and an empty issue report.
Reviewed the desktop toolbar/monitor and scan-review backdrop goldens, with
390/1460px tests. Web Release compilation passed; no new mobile APK was requested.

Evidence: outputs/section_durations_20261216/. The user authorized scoped Git
master publication together with the pending stage order, without deployment wait.
