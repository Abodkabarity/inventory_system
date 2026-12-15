# Release 1.0.12+13 — 2026-12-15

The user explicitly requested a new mobile Release APK. No Git push or web
publication was requested or performed.

Artifact: exports/mobile_order_picking_1.0.12+13_20261215.apk
Package: com.alainpharmacy.mobile_order_picking
Version: 1.0.12 / code 13
Bytes: 70,693,423
SHA256: 5c2f078d8e774dbc9b075a2e2c204f3a5a5aad10c630ec8e59a76145a0f2494b

Includes current local mobile changes: numeric Employee IDs for preparation and
verification, numeric keyboards, preparation issue filters beside search, camera
barcode mismatch dialog with OK, whole BOX preparation, retained unreadable Qty,
prepared-count comparison without a Confirm bypass, and missing-scan finish gates.
Existing offline work, ownership, saved work archives, receipts, cycle and Store
review/export protections remain intact. The latest web-only selectable-data
change is separate and does not require a mobile screen change.

Release inputs in the scoped checkout match the user's IDE checkout after line
ending normalization. Only pubspec version/README were advanced for this build;
source manifest confirms other build inputs stayed unchanged. No backend migration,
real stock, order, preparation, scanning, export or sign-in operation was run.

Validation: all 153 mobile tests passed, full mobile lib analysis clean, Android
Release build succeeded. APK ZIP, package/version, Internet/Camera permissions,
release/non-debuggable state and all three ABIs verified. Signing certificate
matches delivered 1.0.11+12. ML Kit reflective registrars retain all three public
no-argument constructors in actual DEX. All five launcher icon pixel checks and
new-feature strings in each AOT binary passed. No physical handset/camera test or
app-store upload was performed. Build emitted a future Kotlin plugin compatibility
warning; current build succeeded without changing dependency versions.

Evidence: outputs/mobile_release_1_0_12_20261215/ in the scoped worktree, copied
to the IDE checkout. Existing development index/unrelated edits untouched.
