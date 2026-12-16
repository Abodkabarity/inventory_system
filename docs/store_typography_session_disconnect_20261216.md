# Store section readability, spacing and requested session disconnect

The user requested slightly larger/darker section text, clearing all current
preparation/scanning sessions, and removing the large internal section gap.
Section detail text now uses 11.5–12px, stronger weight and darker secondary
colors; category headings are 13px. Status/identity follow timing without an
expanding spacer. Content-sized rows replace the fixed-height SliverGrid, with
natural section height and aligned row footers. The existing two/three-column
breakpoints, stage filtering, finished-last ordering, full handoff button and
accessible text scaling remain. Only visible rows are built; no new RPC or poll.

All 66 Store tests pass with one existing skip; scoped analysis is clean. Six
offline handoff checks cover 390/1024/1460px at normal/1.4 text, opening/canceling
the guarded dialog and keeping verification status within 18px of the scan time.
Existing monitor navigation/performance tests pass. Reviewed updated desktop and
offline timing goldens. Source/test/golden copies used baseline guards.

At the user's explicit request, disconnected five current-cycle preparation
claims (ASHAREJ Medicine/General, AL AIN MAIN Medicine, AlainMall Medicine,
AIN-(Br02)-Bateen 02 Medicine) and one Nadd Al Hamar - DXB Medicine verification.
All were already beyond their connection/lease timeout. Used the installed
store_pick_disconnect_device / store_verify_review disconnect actions with
original claim/generation/revision checks and sorted category locks. A rolled-back
rehearsal preceded the committed operation; old device proofs are fenced.

Nine protected business-table fingerprints matched exactly, including saved
results, allocations, retained/shared capacity, export plans/holds and finished
branches. Scanner counts were retained. Independent post-commit readback found
zero active preparation claims/pins and zero working scans in that cycle at that
moment; do not automatically disconnect new sessions opened afterward. No account
sign-out, batch release, quantity change or business history deletion occurred.
Device-local work is not remotely synchronized or erased by a server disconnect.

The user was told elapsed Prep minutes run from the first section acquisition to
the last monitor snapshot, including pauses/waiting; full preparation upload stops
that clock. The user subsequently authorized scoped Git master publication of the UI and
report follow-ups, without deployment wait or a new APK. Server disconnect is
already committed and must not be repeated by publication. Evidence and private
backup: outputs/disconnect_current_sessions_20261216/. Do not rerun disconnect.py
merely to repeat verification.
