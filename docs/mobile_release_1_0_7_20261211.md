# Mobile Release 1.0.7+8 — 2026-12-11

The user explicitly requested a new Release APK containing all current mobile
changes for physical-device testing. Built the current mobile project and local
`picking_verification` dependency as **1.0.7+8**.

Delivered: `exports/mobile_order_picking_1.0.7+8_20261211.apk`

- Size: **70,299,207 bytes**.
- SHA256: `cba6a0761bf4e1d0cc2d1990ae14f8ee12663d363af001baa4b05c832adccc0a`.
- Package: `com.alainpharmacy.mobile_order_picking`, version code **8**.
- Signing certificate matches 1.0.6+7. Existing signing configuration and keys
  were preserved; the APK supports updating the previous installation.

Includes current-cycle-only startup/rollover, same-cycle offline preparation and
blind verification, scanner identity, retained Qty corrections/zero feedback,
parallel scanning once batches are ready, final preparation upload confirmation,
and finish gating until the full preparation upload. The installed server gates
continue to require Store approval of differences before export. The mobile
historical-date selector and stock-return prompt remain removed.

Validation against the actual delivered APK:

- All **99 mobile tests passed** after the version change.
- Release build succeeded (`assembleRelease` approximately 201 seconds).
- Version, package, ZIP integrity, INTERNET/CAMERA permissions and all three ABIs
  checked (`arm64-v8a`, `armeabi-v7a`, `x86_64`).
- All three reflective ML Kit registrars retain their public no-argument
  constructors in the packaged DEX.
- All five launcher icon sizes match the approved source artwork pixel for pixel.
- New cycle/parallel scanning/final confirmation messages are present in each
  ABI's AOT binary. The removed stock-return dialog text is absent.
- Signing verification passed and the certificate matches the previous APK.
- Source manifest records SHA256 for 44 production/configuration files.

Logs, source manifest and receipts:
`outputs/mobile_release_1_0_7_20261211/`.

No physical-device camera test was performed here; the APK is supplied for the
user's device test. This task did not change server data, build/publish the web
app, push Git or publish to an app store. Future unrelated APK builds still
require an explicit request.
