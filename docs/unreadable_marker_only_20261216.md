# Preparation unreadable marker without quantity

The user reverted the positive-quantity Barcode unreadable preparation flow.
After the camera's manual barcode entry, Barcode not readable asks for
confirmation and records the distinct unreadable issue directly. It never opens
the preparation quantity editor. A registered manually entered barcode still
uses normal preparation and quantity editing.

The existing issue action receives no quantity, preserving its existing zero
unreadable outcome rather than Not found. The confirmation and green success
message describe the issue and Store review. Cancellation preserves the manual
input and previous reservation. Existing ownership/cycle guards still fence the
result. No extra request, stock-release action or polling was introduced.

The existing server and offline workspace already accept the marker-only action.
No migration or live preparation/history/stock/scan changes are required. Existing
positive unreadable history and pending upload receipts remain readable and are
not rewritten. Store correction and issue approval remain available. Ordinary
positive prepared products still require a scan; unreadable issues retain their
existing exception and Store review requirement.

Validation covers the camera/manual/issue path, cancellation, absence of a quantity
dialog, distinct outcome, normal matched barcode preparation, offline restart and
exact upload replay for both zero-marker and legacy positive unreadable data.
Focused tests: 24 passed. Focused analysis: no issues. All 156 mobile tests
passed. Full suite output is in
`outputs/unreadable_marker_only_20261216/mobile_tests.log`.

The user subsequently authorized Git master publication and a new Release APK.
The scoped publication includes this change and version 1.0.13+14. The release
build retains the existing signing identity. Publication and APK evidence are
stored under `outputs/mobile_release_1_0_13_20261216/`; no deployment wait or live
business writes are part of this task.
