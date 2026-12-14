# Release 1.0.11+12 and picking publication — 2026-12-14

User explicitly requested Git master publication and a new Release APK, then
requested a clear wrong-product dialog before delivery. The earlier local APK
candidate is not delivered; this final rebuild includes that dialog.

Artifact: `exports/mobile_order_picking_1.0.11+12_20261214.apk`.
Package `com.alainpharmacy.mobile_order_picking`, version code 12.
Size: 70,660,159 bytes.
SHA256: `1dff1ac2fdcc0996be4768086463a64ffd6992b25abe02a9b5f5b1e5edf383be`.
Signing identity matches delivered 1.0.10+11; signing keys/configuration unchanged.

Includes complete registered-barcode manual preparation fallback with the original
unreadable confirmation/outcome, and the simple English Wrong product dialog for
mobile/desktop verification. No count or extra RPC is made by a rejected scan.
The final APK's three AOT binaries contain both new dialogs and existing scanner
role/limits/current-cycle/connection recovery features. Camera completion fences,
independent names, offline receipts and full-upload finish gating remain intact.

Store review shows Order Qty, Prepared Qty and Scanned Qty from its existing
response, with no additional request or scanner exposure. Publication also versions
the two already-installed export overbooking/positive-stock expiry repairs and
regressions. They are migration history; no activation or real business writes
are performed again for this release.

Exact final checkout: all 131 mobile tests and 45 Store picking/verification tests
passed; scoped analysis passed. Android and JavaScript Web release builds are
validated separately in output logs. Actual APK ZIP/package/version/three ABIs,
Internet/Camera permissions, ML Kit public constructors, all five launcher icon
pixel comparisons and matching signing/AOT feature checks passed. No physical
handset/camera test, live sign-in, account assignment or app-store publication.

Scoped publication is based on master 069cf8d. Existing publication guards remain
enabled. Protected Recall/Online Overview/workflows and unrelated original work
are excluded; the shared development index is preserved. APKs, raw outputs,
credentials and demo/report data are excluded from Git. No deployment wait is
requested. Source manifest, build/test/package/signature and remote readback
receipts: `outputs/mobile_release_1_0_11_20261214/`.
