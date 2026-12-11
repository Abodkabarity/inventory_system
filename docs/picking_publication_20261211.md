# Picking update publication — 2026-12-11

User explicitly requested pushing the accumulated updates to Git master and a new
mobile Release. Publication is scoped to picking/verification source, tests,
visual snapshots, already installed migration history and feature documentation.

The clean checkout is
`C:/Users/abdulrahim/.codex/worktrees/picking-update-20261211/inventory_system`,
branch `codex/picking-update-20261211`, based on remote master
`b4ffdc7cf1f49a002bddf3f5ef118e2a60e6ec42`.

Includes current-cycle mobile recovery, parallel blind verification and finish
gates, verified-ledger old-cycle cutoff/current budget repair, independent live
topics/retry, and the requested desktop/mobile visual updates. Desktop quantity
action is Save. Release 1.0.8+9 is documented separately.

All 110 mobile and 37 Store tests passed in this checkout. Focused analysis and
clean Android/Web Release builds passed. The delivered APK passed actual package,
signature, ML Kit constructor, icon pixel, permissions and all-three-ABI checks.
Synthetic export fixtures were copied only to untracked test outputs.

Only explicit feature paths are staged. Unrelated shared-workspace changes,
protected Recall/Online Overview files, deployment workflow, automation jobs,
credentials, report/demo data, outputs and APK files remain outside the commit.
The original workspace index is not staged/reset by this publication. Existing
pre-push guards remain enabled. Installed SQL is versioned without reapplying it.

The existing master-push workflow builds and deploys the web app. Local reviewed
scope, commit/push verification and Actions result are recorded in
`outputs/picking_publish_20261211/` rather than embedding a self-referential commit
hash in this document. Git push and website deployment are checked independently.
