-- Isolated APG / STORE snapshot of StockLadgerReport.aspx with By Batch on.
-- Original stock tables, policies, calculations and jobs are not modified.
create table public.stk_ledger_batch (
  id bigint generated always as identity primary key,
  branch_name text not null check (branch_name = 'STORE'),
  item_code text not null check (length(item_code) > 0),
  bar_code text,
  bar_code2 text,
  item_name text not null check (length(item_name) > 0),
  batch_no text,
  expiry_date date,
  category text,
  sub_category text,
  qty numeric not null,
  reserved numeric not null,
  pending numeric not null,
  actual_qty numeric not null,
  report_date date not null,
  company text not null default 'APG' check (company = 'APG'),
  report_branch_id integer not null default 68 check (report_branch_id = 68),
  source_row_no integer not null check (source_row_no > 0),
  source_file_sha256 text not null check (source_file_sha256 ~ '^[0-9a-f]{64}$'),
  imported_at timestamptz not null default now(),
  constraint stk_ledger_batch_source_row_unique
    unique (report_date, company, report_branch_id, source_row_no),
  constraint stk_ledger_batch_finite_qty check (
    qty not in ('NaN'::numeric, 'Infinity'::numeric, '-Infinity'::numeric)
    and reserved not in ('NaN'::numeric, 'Infinity'::numeric, '-Infinity'::numeric)
    and pending not in ('NaN'::numeric, 'Infinity'::numeric, '-Infinity'::numeric)
    and actual_qty not in ('NaN'::numeric, 'Infinity'::numeric, '-Infinity'::numeric)
  )
);

comment on table public.stk_ledger_batch is
  'APG company only; STORE branch 68; Stock Ledger By Batch with From=To=report_date (Dubai). Source rows are preserved without aggregation.';
comment on column public.stk_ledger_batch.branch_name is 'ERP column: Branch';
comment on column public.stk_ledger_batch.item_code is 'ERP column: Item Code';
comment on column public.stk_ledger_batch.bar_code is 'ERP column: Bar Code (text preserves leading zeros)';
comment on column public.stk_ledger_batch.bar_code2 is 'ERP column: Bar Code2';
comment on column public.stk_ledger_batch.item_name is 'ERP column: Item Name';
comment on column public.stk_ledger_batch.batch_no is 'ERP column: Batch No (text preserves leading zeros)';
comment on column public.stk_ledger_batch.expiry_date is 'ERP column: Expiry Date';
comment on column public.stk_ledger_batch.category is 'ERP column: Category';
comment on column public.stk_ledger_batch.sub_category is 'ERP column: Sub Category';
comment on column public.stk_ledger_batch.qty is 'ERP column: Qty';
comment on column public.stk_ledger_batch.reserved is 'ERP column: Reserved';
comment on column public.stk_ledger_batch.pending is 'ERP column: Pending (negative values retained)';
comment on column public.stk_ledger_batch.actual_qty is 'ERP column: Actual Qty';
comment on column public.stk_ledger_batch.source_row_no is
  '1-based source data row ordinal; preserves repeated source rows and separate batches.';

alter table public.stk_ledger_batch enable row level security;
revoke all on public.stk_ledger_batch from public, anon, authenticated;
revoke all on sequence public.stk_ledger_batch_id_seq from public, anon, authenticated;
grant select, insert, update, delete on public.stk_ledger_batch to service_role;
grant usage, select on sequence public.stk_ledger_batch_id_seq to service_role;
create policy stk_ledger_batch_service_role on public.stk_ledger_batch
  for all to service_role using (company = 'APG') with check (company = 'APG');
