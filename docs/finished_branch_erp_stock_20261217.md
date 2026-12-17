# Finished branches and stock already deducted in ERP

Finish branch / Completed & Exported acknowledges that both section files
were uploaded to ERP. A newer published stock report includes those transfers.
Keep preparation, allocations, verification and saved export plans, but exclude
their commitments from new stock calculations.

Migration 20261217105000_finished_branch_erp_stock.sql changes the three stock
readers and retained-stock guard through a private revoked stable helper.
It does not delete reservations, change quantities, acknowledge additional
branches or enqueue reservation work.

Browser uploads use recorded file time. Existing scheduled publications without
that field use verified import time. Older reports do not retire commitments.
Later preparation changes anywhere in a branch or reopened/newly approved
verification protect its commitments again.

Finished repeat exports retain the role, source and review checks, return saved
final batch rows, and skip stock planning and hold writes. Open branches still
consume stock. Whole BOX, expiry and real shortage checks remain.

Tests use the complete reservation/upload/scan/export chain in rollback-only
schemas. They cover guarded/idempotent Finish, old/new ledger timing, three
stock readers, exact saved-file replay and post-Finish revision protection.
Flutter Finish dialog tests pass. Activation fingerprints unrelated functions,
privileges, policies and sixteen business tables before committing.

Evidence is under outputs/erp_finished_20261217/. The confirmation wording now
states that ERP upload occurred. This wording stays local until a later requested
web publication. No Git push, APK or real export.
