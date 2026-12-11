# Mobile Release 1.0.9+10 — login screen

User explicitly requested publishing the remaining login design and a new Release
APK. Built from the clean picking publication checkout based on master
`68dd89dcd65fe10d5c3e0ec6925c04866a62da85`.

Artifact: `exports/mobile_order_picking_1.0.9+10_20261211.apk`.

- Package `com.alainpharmacy.mobile_order_picking`, version code 10.
- Size 70,430,667 bytes.
- SHA256 `a969bcad7d80eff702cf9e4cf526f4b81a0d15c2863463f9eb7be20cf29538ed`.
- Verified signature matches 1.0.8+9; signing settings and keys preserved.

Adds the supplied blue/white login design, local native wave background, clear
Email/Password fields, Show/Hide password, keyboard Next/Done and explicit
busy/error controls. Authentication still uses the same trimmed email and raw
password event. No account storage, server or picking/scanning logic changed.

All 112 mobile tests passed in the exact publication checkout. Scoped analysis
passed. Release build succeeded in approximately 108 seconds. Actual APK version,
permissions, ZIP integrity and all three ABIs passed; each ML Kit registrar keeps
its public no-argument constructor in packaged DEX. All five launcher icon sizes
match approved pixels. New login/visibility strings and earlier cycle/scan fixes
are present in each ABI's AOT binary. Removed stock-return text stays absent.

Source hashes, test/build logs, signature and package receipts are under
`outputs/mobile_release_1_0_9_20261211/`. No live sign-in or physical camera test
was performed. No database/report/order write or app-store publication.

Only the mobile login/version/readme, its tests/golden, feature documentation and
project instructions are published. Desktop verification was already published;
this follow-up does not redesign it again. Preserve unrelated Near Expiry work,
protected Recall/Online files and the existing master deployment workflow. APKs,
outputs, credentials and report/demo data are excluded from Git. Existing pre-push
guards remain enabled. Future unrelated APK builds need an explicit request.
