# Numeric employee identity — 2026-12-15

The user requested numbers instead of names in Prepared by, Employee ID hint and the numeric keyboard, then included scanner identity and web.

## Entry behavior

- Mobile preparation and its shared Flutter web UI show Prepared by with Employee ID hint. New entry and OrderRequested require ASCII digits. Recent numeric IDs can be selected; textual old names are hidden in entry controls and preserved in stored history. New ID clears/focuses the numeric field.
- Mobile Verification Scanning and Store web Verification Scanning use the same Employee ID entry and numeric keyboard, digits-only recent choices and guarded confirmation/new-claim validation. The mobile equivalent offers New ID; Store offers Change ID.
- The shared formatter rejects an invalid edit/paste in full; e.g. 12.5 is not silently turned into 125. IDs are strings and leading zeros survive persistence and claim payloads. There is no four-digit restriction. Bounds preserve existing API contracts: preparation 1–120 digits, verification 2–80 digits. Single-line Flutter input handles line endings normally; raw validator rejects non-digits.

## Preserved work

Old already-owned verifier work keeps its exact claim identity and frozen receipts, including legacy textual names, and can resume offline. It is not renamed or silently migrated. After release/finish it cannot create a fresh claim using the legacy name; a numeric ID must be entered. Existing independent people, handoff/restart/save, durable receipts, count ceilings, review/export gates, cycle fencing, offline storage and account scoping remain unchanged. No employee-directory lookup, account login/role change, SQL/schema change, new polling or per-scan network call was added. Barcode/quantity input is unaffected.

## Verification

- Final full mobile tests without golden updating: 153 passed.
- All Store picking/verification tests: 47 passed, one existing skip.
- Both scoped analyses clean; diff whitespace check passed.
- New tests check preparation keyboard/hint, raw validator, invalid paste rejection, numeric cached choices, preservation of legacy cached names, programmatic OrderRequested rejection and exact leading-zero persistence. Scanner tests in mobile/Store verify numeric metadata, choices, invalid input and exact claim IDs. Mobile legacy-work test verifies offline resume with unchanged identity/counts and fresh numeric entry after release. Existing suite covers handoff uncertainty, old request replay, ownership, category scopes, independent people, quantities, scanning and exports.
- Adapted new-entry fixtures to numeric IDs and updated affected goldens. Reviewed representative preparation, mobile scanner identity and Store identity renders; no physical keyboard-device test was performed.

Only scoped source/test/golden files were copied into the original checkout after verifying their previous baselines. Git index untouched. No Git push, web publication or APK/Release build.
