# Mobile workspace and verification direction

Visual thesis: a light pharmacy workspace with navy typography, blue preparation,
teal verification, softly raised surfaces and translucent wave illustrations,
following the three supplied visual references.

Content plan: work selection uses a pharmacy vignette followed by two large action
surfaces; identity uses one name form before branches; scanning uses branch and
verifier context, preparation status, counted items and a pinned scan action.

Interaction thesis: brief page fade/slide on entry, animated name selection and
Material press feedback. Respect reduced motion. Decorative vector painting stays
static; no blur filters, asset downloads, polling or server changes.

All visible copy remains English. Preserve blind quantities, identity/ownership
guards, saved counts, finish-after-upload gating and all existing confirmations.
No APK or Release build is requested for this design change.

## Implemented and checked

- Shared static wave surfaces, a native pharmacy illustration, raised icon tiles,
  pale blue/teal work choices and a dark teal active-section summary. All artwork
  is drawn locally; no new asset/dependency, image request or network work.
- Name selection remains before branches. Continue remains visible on short
  screens and above the keyboard. The form keeps the same widget ancestry during
  keyboard changes to preserve focus and the entered name.
- Active scanning scrolls summary/status/results together; Scan product, finish
  and confirmed release remain in a safe-area footer. Count rows remain lazy
  through a sliver delegate, rather than constructing every saved product row.
- Existing camera matching/closure, blind counts, local edits, handoff and finish
  guards remain unchanged. No backend migration or real order writes.
- All 109 mobile tests passed. Final targeted visual/identity checks passed after
  the last palette adjustment. Focused analysis reported no issues. Visual
  snapshots cover work choices, name entry, counted products and an empty section
  waiting for preparation. Responsive checks cover 320x568 with 1.4 text scaling,
  keyboard insets and focus preservation. These are widget tests, not a physical
  handset/camera performance measurement.
- Evidence: `outputs/mobile_verification_design_20261211_*.log` and
  `mobile_order_picking/test/goldens/verification_*.png`.
- Source changes only: no APK/Release, Git push or web publication.
