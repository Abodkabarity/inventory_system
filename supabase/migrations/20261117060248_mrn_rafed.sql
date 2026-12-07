begin;

create table if not exists public.mrn_rafed (
    company_id integer not null,
    source_month date not null,
    source_row integer not null check (source_row > 0),
    mrn_no text not null,
    mrn_date date not null,
    vendor text,
    reference text,
    location text,
    warehouse text,
    total_qty numeric,
    bonus numeric,
    status text not null check (lower(status) in ('approved', 'pending')),
    prepared_by text,
    linked text,
    item_code text,
    bar_code text,
    item_name text,
    other_name text,
    item_description text,
    ordered_quantity numeric,
    received_quantity numeric,
    bonuse numeric,
    batch_no text,
    expiry_date date,
    unit_type text,
    unit_price numeric,
    currency text,
    main_currency text,
    main_amount numeric,
    retail_amount numeric,
    category_1 text,
    category_2 text,
    category_3 text,
    category_4 text,
    category_5 text,
    category_6 text,
    category_7 text,
    category_8 text,
    primary key (company_id, source_month, source_row),
    check (source_month = date_trunc('month', mrn_date::timestamp)::date)
);

alter table public.mrn_rafed enable row level security;
revoke all on table public.mrn_rafed from public, anon, authenticated;
grant select, insert, update, delete on table public.mrn_rafed to service_role;

comment on table public.mrn_rafed is
    'APG material receipt note report lines for all vendors, carrying Approved or Pending status.';

commit;
