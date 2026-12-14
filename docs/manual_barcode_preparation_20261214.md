# Preparation manual barcode fallback — 2026-12-14

The preparation camera's Barcode Unreadable button now opens an empty Enter product barcode dialog. Verify barcode (or keyboard Done) checks the complete normalized value against the item's downloaded primary/alternate registered barcodes, excluding SKU-only fallback. On a match, the camera returns the existing matched result and the normal quantity dialog opens. Initial quantity stays blank; previously prepared totals retain their existing edit behavior.

Incorrect, partial, empty or SKU-only input makes no preparation change and stays editable. A red/white message clears after five seconds without stacking. The separate Barcode not readable button uses the original confirmation and original barcode_unreadable outcome; no Cannot read barcode option was added. Canceling the issue confirmation retains the entered barcode and restores focus. Canceling manual entry returns to the camera without writing. Camera callbacks are fenced throughout manual entry/confirmation and duplicate completion is guarded.

Validation uses cached item metadata without new requests, report/allocation changes, schema changes or dependencies. Existing issue persistence, reservation retention, ordering, Store review and upload paths are reused. Scanner/claim/cycle ownership checks in PickListPage remain unchanged. The dialog is white, filled actions have white text, and its content scrolls for small screens/keyboard.

All 131 mobile tests, focused flow checks and analysis passed, including wrong/partial/SKU entries, alternate barcode success, blank quantity, ignored background camera events, cancellation/focus preservation, unchanged issue confirmation with existing batch budget, and 320x568 at 1.4 text scale with keyboard. Full mobile regression evidence: outputs/manual_barcode_mobile_regression.log; focused logs: outputs/manual_barcode_test.log and manual_barcode_analysis.log. No physical handset/camera test.

Source and tests copied to the original workspace; no Git commit/push, APK/Release or web publication. No real business write was made by the agent.
