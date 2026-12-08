# Near Expiry web publication — 8 December 2026

The user explicitly requested publishing all Near Expiry work. This release is
prepared on current `origin/master` in the isolated
`near-expiry-publish-20261208` worktree. It publishes the branch Near Check
workspace and Inventory's confirmed monthly receiving page, with their exact
feature dependencies, tests, original assets and already-installed SQL history.
It does not publish APG Scanner/mobile builds, Store preparation/offline work,
Recall, or unapproved Online Overview follow-ups.

## Result

- Branch Orders has a web-only Near Expiry entry. It opens the current UAE month,
  rather than the temporary October 2026 preview.
- Project selection/creation/deletion, the standalone scanner, duplicate review,
  guarded edits/merges/deletions and month confirmation retain the tested flows.
- Quantity display and report export combine compatible unit rows into BOX using
  catalogue conversions. Native/web Excel retain fractional BOX precision.
- Inventory Operations has a Near Expiry page with month selection, confirmed
  branch products, branch-progress dialog, filtering/resizing and Excel export.
- Edit via Excel remains hidden as explicitly requested. Historical editing is
  debug-only; confirmed months retain server-enforced write protection.
- The web camera uses the pinned local ZXing bundle with retained licenses.

## Isolation and server state

Shared navigation edits add only the Near Expiry entry/route. Online Overview's
logic, exact allowed account, active Inventory checks and frozen study remain
unchanged. Its shared Excel helper changes only the Near Expiry number format;
other reports retain their existing formatting. The existing deployment workflow,
public configuration, package lockfile and unrelated pages stay unchanged.

No schema or production-data write is part of publication. The Near Expiry
workspace, Excel recovery, catalogue progress, project removal and pure period
helper permission were already installed. Their migrations are committed as
history, not re-applied by the website workflow. See
`local_development/branch_near_expiry/README.md` for server verification.

## Validation

Final verification: 160 Flutter tests passed, with three pre-existing explicit
skips. Near Expiry analysis reported no issues. The production JavaScript web
build, camera lifecycle test, typed native/web Excel tests, workspace SQL suite,
project removal/Undo SQL suite and catalogue-progress SQL suite all passed.

Feature model, repository, export, duplicate-review, scanner, confirmation and
responsive/golden tests run in the publication worktree. Browser-camera lifecycle,
typed Excel Web Worker and three isolated PostgreSQL suites verify cleanup,
export precision, permission scope, atomic imports, deletion/Undo and month locks.
The production JavaScript web build uses the existing workflow configuration.
Local builds use a placeholder public key for compilation only; GitHub builds use
the existing configured secrets. No placeholder build is uploaded directly.

Hardware camera permission/scanning still needs a real camera/browser; automated
camera tests do not claim physical-device verification. Three existing test cases
are explicitly skipped. The shared Branch Orders source retains its pre-existing
analyzer messages; Near Expiry feature analysis is clean.
