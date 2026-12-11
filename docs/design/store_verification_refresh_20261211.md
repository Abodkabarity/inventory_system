# Store verification and mobile preparation direction

Visual thesis: bright pharmacy surfaces, navy type, blue/teal accents and shallow
depth connect desktop verification to the newly redesigned mobile workspace.

Content plan: identity first with one dominant name action; compact directory
header contains identity, work cycle and metrics; two branch cards per desktop
row; active scanner presents saved counts beside barcode and BOX input. Mobile
preparation shows the cycle first, then branch/name selection and one clear CTA.

Interaction thesis: existing reduced-motion-aware field/state transitions,
Material press feedback and animated name selection. Static shared vector artwork
adds depth without polling, network assets or repeating animation.

Preserve scanner blindness, barcode-only matching, success/error feedback, clear/
delete, focus recovery, guarded finish and local durable counts. No backend change,
Release or publication is part of this design task.

## Implementation and validation

- Desktop name entry has a wider pharmacy-blue hero and a single primary name
  action. The directory keeps identity/work cycle/metrics in its header and two
  branch panels per wide row. Status colors and fully-scanned-last order remain.
- The active desktop scanner retains the saved-product inspector beside its BOX
  form, with clearer barcode/name surfaces. The per-product button is now `Save`
  for both new and edited counts, as explicitly requested. Scanning is done stays
  in the header, with its existing preparation-upload gate.
- Mobile Order Preparation now follows the supplied reference: cycle banner,
  raised branch/name form, recent preparers, New person and a teal Choose section
  action. Connection labels still reflect actual application state; the reference
  image's Reconnecting label was not hard-coded.
- Shared static artwork and raised controls live in
  `packages/picking_verification/lib/workspace_visuals.dart`; the prior mobile
  import reexports that library. No asset download or additional dependency.
- All 110 mobile tests and 37 Store monitor/verification tests passed. Final
  desktop visual checks passed after removing the name button's dark physical
  shadow. Focused analysis is clean. New tests cover desktop text scaling/narrow
  browsers without extra metadata requests and mobile 320x568, enlarged text,
  keyboard/focus preservation and reachable section action.
- Updated desktop name/directory/form/compact and mobile preparation snapshots
  were visually inspected. Test snapshots contain synthetic fixture names/dates;
  they are not screenshots of real preparation or physical handset camera tests.
- Evidence: `outputs/store_verification_redesign_20261211_*.log`,
  `outputs/preparation_redesign_20261211_*.log` and corresponding test goldens.
- UI source only. No server migration/order writes, APK/Release, Git push or web
  publication was performed.
