# Selectable preparation monitor data — 2026-12-15

The user requested selection/copy of displayed web data, excluding buttons.

SelectionArea covers Preparation monitor and its branch workspace, quantity
correction, scan review, correction history and device handoff dialogs. Existing
Text widgets retain their styling and participate in a shared selection scope,
including table product names/codes, quantities, preparers and status text.
SelectionContainer.disabled excludes buttons, tabs, popup/dropdown controls,
checkboxes, switches and editable fields from that scope. Editable fields retain
their own normal text editing/selection.

Mouse drag and Ctrl+A/C tests copy data without action labels, invoke no writes
or extra reads, and still open/cancel quantity editing at desktop and narrow
widths. Narrow tabs now constrain their labels and correction actions wrap only
when needed; wide layouts preserve existing goldens.

Validation: three new selection checks; complete picking_monitor suite; focused
analysis. Existing golden files unchanged. Chrome test was attempted but remained
at loading without reporting test results and was stopped; no browser pass is
claimed. No real corrections, approvals, handoff, stock, export or account writes.

Local source only, synchronized to the user's IDE checkout after baseline checks.
No Git staging/push, web publication, Release or APK.
