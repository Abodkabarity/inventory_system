create table public."UPP_all_disbursements" (
    source_row integer primary key check (source_row > 0),
    facility_identifier text not null,
    product_identifier text not null,
    total_quantity numeric not null
);

create table public."UPP_fulfillments" (
    source_row integer primary key check (source_row > 0),
    date date not null,
    distributor text not null,
    provider text not null,
    status text not null,
    rdn_number text not null,
    product_code text not null,
    product_name text not null,
    quantity numeric not null,
    created_at timestamp without time zone not null,
    updated_at timestamp without time zone not null,
    exported_on timestamp without time zone not null
);

create table public."UPP_pending_replenishments" (
    source_row integer primary key check (source_row > 0),
    provider text not null,
    drug_code text not null,
    drug_generic_name text not null,
    to_be_replenished numeric not null,
    exported_on timestamp without time zone not null
);

alter table public."UPP_all_disbursements" enable row level security;
alter table public."UPP_fulfillments" enable row level security;
alter table public."UPP_pending_replenishments" enable row level security;

revoke all on public."UPP_all_disbursements",
    public."UPP_fulfillments", public."UPP_pending_replenishments"
    from public, anon, authenticated;
grant select, insert, update, delete on public."UPP_all_disbursements",
    public."UPP_fulfillments", public."UPP_pending_replenishments"
    to service_role;

comment on column public."UPP_all_disbursements".source_row is
    'One-based data row in the original CSV, excluding its header.';
comment on column public."UPP_fulfillments".source_row is
    'One-based data row in the original CSV, excluding its header.';
comment on column public."UPP_pending_replenishments".source_row is
    'One-based data row in the original CSV, excluding its header.';
