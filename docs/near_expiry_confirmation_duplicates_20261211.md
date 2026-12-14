# Near Expiry confirmation and duplicate reporting — 11 December 2026

The branch review's Confirm button now opens a second, explicit confirmation
before any review/import/confirmation request. It names the branch and month,
warns when duplicate groups remain, and offers Back to review or Confirm with
duplicates. A resolved review uses Confirm month. Back leaves draft decisions
intact and performs no writes. Historical Save review does not lock a month or
show the locking confirmation. Dialogs are white with transparent surface tint;
filled actions have white text/icons. The lock explanation correctly says that
Inventory can reopen the month.

## Preserve the branch's decisions

Inventory receiving previously combined compatible products across projects at
read time. It now keeps different source projects separate in both the grid and
the existing typed Excel export. A project's unique BOX/STRIP components can
still render as its one BOX quantity. Repeated same-unit rows in one project
remain separate; ambiguous subunit associations are not guessed. Reads never
delete or rewrite source rows. Known unit conversion is required as before.

An explicit branch merge remains an explicit saved change. In the confirmation
review, a known mixed-unit merge with an existing BOX row now normalizes its
compatible quantities to that BOX survivor and removes the other source rows
through the original guarded import. This prevents a merged result reappearing
as separate projects in Inventory. Without a reliable conversion it retains the
original unit-safe behavior and never invents BOX values. Undo restores the local
original rows/units before saving. All changes for one product/batch/month stay
within one existing transaction; an oversized group is refused rather than split.

Previously saved source rows are not rewritten or retrospectively reassigned to
projects. Confirmed report rows reflect authoritative active source rows. An
unresolved duplicate confirmation retains all of them. A saved merge/deletion
appears according to its surviving source rows. Source/expected-version checks,
immutable receipts, audit, role checks, tombstones and month locks are unchanged.
No new Inventory deletion permission is introduced by this presentation change.

## Verification and scope

103 tests passed, with two existing skips, across branch review/counting/units,
Inventory reading/grid/Excel and reopening. They cover warning/back/accept,
resolved/unresolved confirmation, stale writes, failed reads/recovery, historical
review, explicit mixed-unit merge/Undo, atomic batch limits, separate projects,
same-project repeats, export preservation and saved merge output. Desktop and
phone dialog goldens were updated and visually inspected; the final regression
compared them without updating. Focused analysis reports no issues.

Source only: no database migration/activation, real branch confirmation or task
write, APK/Release build, Git push or website publication was performed. Existing
guarded numeric updates and source-row deletion are reused after user acceptance.

## Authorized web publication — 14 December 2026

The user authorized publishing this scoped follow-up. The isolated checkout based
on master 069cf8d passed the same 103 tests (two existing skips), focused analysis
and comparison against reviewed desktop/narrow goldens. The web Release
compile completed successfully (compile-only configuration; CI uses its own
production secrets). No schema change or APK
is part of this publication. Both page entry points use the current UAE month
when opened; the branch route does not supply a fixed historical initial month.

The separately authorized operational cleanup covers only Near Expiry November
and December 2026, across branches. It uses the installed project archive/removal
fence and advances month revisions while clearing confirmation/review state.
Private recovery backups, immutable operation receipts and audit evidence remain.
Old deleted project IDs cannot be uploaded again. Device-local offline projects
are not remotely erased; fresh uploads for the removed IDs are rejected.

Cleanup completed after a rolled-back rehearsal and durable private backup: six
active projects (18 active source rows) were removed from application lists by
the installed archive/fence semantics; five already removed projects stayed
removed. December confirmations for LIWA and SAMA were cleared. Independent
read-only authenticated branch/Inventory loads returned no November/December
projects or entries. Other sessions/months, all 133,037 source item rows and all
26 immutable operation receipts kept identical fingerprints. No offline-device
storage was erased and no unrelated business or schema changes were made.

Before publication, master advanced to 025d6ea. The isolated Near Expiry commit
was rebased onto it without replacing any unrelated source. All 103 tests passed
again (two existing skips); the scoped outgoing tree passed both publication
guards. The production workflow compiles and publishes this combined tree.
