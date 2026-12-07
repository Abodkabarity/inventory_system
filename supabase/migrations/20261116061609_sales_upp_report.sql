begin;

create table if not exists public.sales_upp (
    company_id integer not null,
    source_month date not null,
    source_row integer not null check (source_row > 0),
    branch text,
    sender_id text,
    receiver_id text,
    invoice_no text not null,
    pos_date date,
    claimed_date timestamp without time zone not null,
    auth_start date,
    auth_end date,
    claim_file text,
    id text,
    item_code text,
    item_name text,
    haad_code_current text,
    activity_code_on_invoice text,
    qty numeric,
    ins_rate numeric,
    customer_rate numeric,
    is_upp_amount_pos_invoice boolean not null,
    primary key (company_id, source_month, source_row),
    check (source_month = date_trunc('month', claimed_date)::date)
);

alter table public.sales_upp enable row level security;
revoke all on table public.sales_upp from public, anon, authenticated;
grant select, insert, update, delete on table public.sales_upp to service_role;

comment on table public.sales_upp is
    'Monthly POS UPP Sales CSV detail rows grouped by ERP company and claim month.';
comment on column public.sales_upp.claimed_date is
    'Claim timestamp in the ERP report’s local Dubai time.';

commit;
