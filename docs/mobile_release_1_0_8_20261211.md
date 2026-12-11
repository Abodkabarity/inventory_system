# Mobile Release 1.0.8+9 — 2026-12-11

User explicitly requested publishing the accumulated picking changes to master and
building a new Release APK. Built from the clean publication checkout based on
master `b4ffdc7cf1f49a002bddf3f5ef118e2a60e6ec42`.

Delivered artifact: `exports/mobile_order_picking_1.0.8+9_20261211.apk`.

- Package `com.alainpharmacy.mobile_order_picking`; version code 9.
- Size 70,397,515 bytes.
- SHA256 `a641f5aa37fb5655eccad5e996cc727b0a0046e9613589f4683e314eed8509b8`.
- Signature verification passed and its certificate matches Release 1.0.7+8.
  Existing signing configuration/keys were retained.

Includes current-cycle startup/rollover, parallel blind scanning after reservation
readiness with finish gated by full preparation upload, repaired live channel
separation/recovery, honest device ownership labels, monotonic budget refresh and
redesigned work selection, verifier identity/scanning and preparation branch pages.
Existing scanner-first workflow, editable totals/zero, local offline counts,
receipt recovery, independent verifier and Store approval/export gates remain.

Validation in the exact publication checkout: all 110 mobile tests, all 37 Store
tests (including synthetic ERP workbook fixtures) and focused analysis passed.
Android Release build completed in approximately 215 seconds; clean Flutter Web
Release compilation also succeeded in approximately 217 seconds.

Actual APK checks: correct package/version, INTERNET/CAMERA permissions, ZIP
integrity and arm64-v8a/armeabi-v7a/x86_64; public no-argument constructors for all
three ML Kit registrars in packaged DEX; five packaged launcher icons pixel-equal
to approved sources; signing compatibility; new cycle/reconnect/identity/finish
messages in each ABI's AOT binary. Removed stock-return dialog remains absent.
Production/configuration source hashes are recorded with the build evidence.

Evidence: `outputs/mobile_release_1_0_8_20261211/`. This is not a physical-device
camera test or app-store publication. No database migration/report/order write was
performed by this release task. Future unrelated APK builds require a request.
