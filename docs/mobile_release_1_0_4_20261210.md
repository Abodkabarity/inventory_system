# Mobile APK 1.0.4+5

Explicitly requested by the user after approving the custom launcher artwork.
Built only mobile_order_picking with `flutter build apk --release --no-pub`.
The universal APK includes arm64-v8a, armeabi-v7a and x86_64.

Delivered file: `exports/mobile_order_picking_1.0.4+5_20261210.apk`

- Size: 70,692,783 bytes.
- SHA256: `fa91bc0cc8058a96fbae2b9207267c3aba72c745d1ca56a4741e391e908731eb`.
- Delivered copy hash matches the built APK.
- Version name/code: 1.0.4 / 5.
- Existing signing configuration retained; certificate SHA256 matches the prior
  APK: `5b5d2a41735d4b4f8a59c704f9b2778a9ac45028d70a328a3e8c44f6e77a735d`.

## Verification

All 78 mobile Flutter tests passed before building. The actual APK passed
`test/verify_release_scanner.py`: all three ML Kit registrar classes retain public
no-argument constructors under R8. ZIP integrity, application ID, version,
Internet/camera permissions and native ABI libraries passed read-only checks.
Every pixel of each of the five packaged launcher images matches the approved
custom icon in its source mipmap density.

Build took 115.8 seconds. The Kotlin plugin notice is a future-compatibility
warning; this build succeeded. No dependency upgrades were made for this release.
No phone installation/camera test was performed, and no Git push, web release or
app-store publication was made. Existing backend repairs were not reinstalled.

Evidence is in `outputs/verification_full_flow_20261210/`:
`mobile_release_1_0_4_tests.log`, `mobile_release_1_0_4_build.log`,
`mobile_release_1_0_4_receipt.json` and the read-only verification scripts.
