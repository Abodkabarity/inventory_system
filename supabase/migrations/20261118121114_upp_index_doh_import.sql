create table public."upp index doh" (
    source_row integer not null unique check (source_row > 0),
    drug_code text not null,
    apg_item_code text not null,
    item_name text not null,
    primary key (apg_item_code, drug_code)
);

alter table public."upp index doh" enable row level security;
revoke all on table public."upp index doh" from public, anon, authenticated;
grant select, insert, update, delete on table public."upp index doh" to service_role;

comment on table public."upp index doh" is
    'Product-to-drug-code associations from upp index doh.xlsx. Each APG product can have multiple drug codes.';
comment on column public."upp index doh".source_row is
    'One-based data row from Sheet1, excluding its header.';
