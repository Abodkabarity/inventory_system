# Verification workflow test — 10 December 2026

## Result

The five-product scenario passed from a blind verification claim and counted
barcodes through mismatches, Store correction, explicit approval and application
Excel export. Testing used disposable Postgres schemas and Flutter widget tests.
Production access in this task was read-only. No actual branch was scanned,
corrected or approved, no backend migration was applied, and no Release, push or
web publication was performed.

| Fixture | Prepared | Scanned | Store final | Retained difference at export |
| --- | ---: | ---: | ---: | ---: |
| V1, two picked batches | 5 | 3 | 3 | 2 |
| V2 | 3 | 0 | 0 | 3 |
| V3 | 2 | 2 | 2 | 0 |
| V4 | 1 | 2 | 2 | 0, one extra unit reserved |
| V5 | 4 | 4 | 4 | 0 |

Medicine exported V1=3, V3=2, V4=2, V5=4, using five batch rows. V1 retained two
units of batch 002 while its export contained batch 001 Qty 2 and batch 002 Qty 1.
V2 was absent from Excel and its three units remained reserved. A separate General
product with Qty 1 and a blank batch was verified independently. Both stayed
blocked until that verification completed, then exported six batch rows once.

## Reservation and receipt checks

- Blind catalog contained no required/prepared Qty; incorrect barcodes and a
  competing verifier claim were rejected.
- Mismatched finish kept export locked. The exact finish UUID/payload replayed
  the same receipt, without exposing mismatch information to the verifier.
- Store saw three differences. Lowering 5 to 3 did not increase shared stock.
  Lowering 3 to zero retained all three units.
- Three identical correction replays did not add holds, allocations or quantities.
  A stale revision was rejected.
- Another branch took only shared batch 003, never the first branch's retained
  batch 002. Restoring the first branch to Qty 5 reused its retained stock once,
  with unchanged total stock commitment.
- Corrections invalidated the old verification source hash. Fresh Store approval
  unlocked export; replaying an older approval after another correction could
  not unlock the newer source.
- The separate retained-stock regression also passed real concurrent reviewer
  transactions: only one could consume the last free unit; the other received
  PT409. Legacy receipts replayed unchanged; current/repeated reports retained
  holds and only a verified later-cycle publication retired them.
- Private hold tables/helpers and anonymous corrections remained inaccessible.
  All disposable schemas were removed after tests.

## Saved Excel verification

The actual application encoder wrote Medicine, General and Both workbooks from
the authoritative SQL export JSON. A separate openpyxl read reopened all three
files and compared every data row with its source.

- Exact six original headers and their order; all three template sheets retained.
- Every archive part except the first sheet's data remained byte-identical.
- Qty and Batch Qty were numeric; expiry cells reopened as Excel dates.
- Leading-zero batches 001/002 and blank batch/expiry stayed intact.
- Batch totals equalled final item quantities. Zero and retained excess were not
  exported. Original formatted blank template rows through row 1000 were retained.

Files in `outputs/verification_full_flow_20261210/` are synthetic test artifacts,
not ERP transfers for real branches.

## Performance measurements

These are bounded checks on this computer/network, not physical-device FPS or a
load test of many simultaneous real users.

| Check | Measurement |
| --- | --- |
| Installed production summary, 30 branches | Latest five read-only round trips: 359, 190, 233, 183, 192 ms; median 192 ms |
| Summary execution inside Postgres | 9.378 ms |
| Stock availability execution inside Postgres | 1.452 ms |
| Earlier live summary sample | One round trip reached 1,060 ms; not hidden by the later sample |
| Isolated finish / Store approval | 176 / 184 ms including database round trip |
| Isolated Store corrections | 182–521 ms including database round trip |
| Isolated export read | Median 170 ms, highest sampled 655 ms |
| Local 4,000-product catalog | 10,000 exact barcode lookups in about 60 ms total |
| Five offline scans and saves | Zero server requests; all five survived controller restart |
| 30 branch searches | Zero item prefetches |
| Five branch open/close cycles | One item read per open; no summary reload loop |
| 30 seconds idle | No polling requests |
| 100 Realtime events | One coalesced refresh |
| Encoder, test run | Medicine 213 ms; General 32 ms; Both 55 ms; 4,000 synthetic rows 281 ms |

UI interactions completed without layout exceptions or pump timeouts, including
large-catalog scans, Save/Enter focus restoration, cancellation/deletion and
repeated navigation. Widget test timings include software test rendering and
mocked SharedPreferences; they do not establish browser/mobile frame rates or
physical camera decoding speed. The existing mobile suite additionally checks
camera closure on successful matching, wrong-barcode rejection, offline counts,
lost finish replies, frozen replay and handoff fencing.

No production behavior change was needed as a result of this test. The new test
code covers the integrated path and records reproducible performance evidence.

## Reproduction

1. With the existing guarded test database environment, run
   `python -u mobile_order_picking/test/verification_full_flow_db_test.py`.
2. Run `flutter test --no-pub test/picking_monitor` from the repository root.
   The export test requires the JSON fixtures from step 1; otherwise it is skipped.
3. Run `python outputs/verification_full_flow_20261210/check_saved_workbooks.py`
   to independently reopen the generated workbook files.
4. Run `python -u mobile_order_picking/test/store_retained_db_test.py` for the
   concurrency/later-cycle/legacy receipt regression.
5. Run `flutter test --no-pub test/blind_verification_test.dart` in
   `mobile_order_picking/` for mobile verification/offline recovery checks.

Evidence JSON, application-generated workbooks and independent saved-file checks
are under `outputs/verification_full_flow_20261210/`. Scoped analysis passed;
34 root picking-monitor tests and six mobile verification tests passed.
