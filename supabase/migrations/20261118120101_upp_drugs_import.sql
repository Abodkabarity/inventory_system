create table public."UPP_drugs" (
    source_row integer primary key check (source_row > 0),
    release_date date not null,
    effective_date date not null,
    drug_code text,
    insurance_plan text,
    package_name text,
    generic_code text,
    generic_name text,
    strength text,
    dosage_form text,
    package_size text,
    dispense_mode text,
    package_price_to_public numeric,
    package_price_to_pharmacy numeric,
    unit_price_to_public numeric,
    unit_price_to_pharmacy numeric,
    status text,
    delete_effective_date date,
    last_change_date date,
    agent_name text,
    manufacturer_name text,
    insurance_coverage_for_government_funded_program text,
    upp_scope text,
    included_in_thiqa_abm_other_than_1_7_drug_formulary text,
    included_in_basic_drug_formulary text,
    included_in_abm_1_drug_formulary text,
    included_in_abm_7_drug_formulary text,
    unit_markup numeric,
    package_markup numeric,
    thiqa_max_reimbursement_price_package numeric,
    thiqa_co_pay_amount_package numeric,
    basic_co_pay_amount_package numeric,
    upp_effective_date date,
    upp_updated_date date,
    upp_expiry_date date
);

alter table public."UPP_drugs" enable row level security;
revoke all on table public."UPP_drugs" from public, anon, authenticated;
grant select, insert, update, delete on table public."UPP_drugs" to service_role;

comment on column public."UPP_drugs".source_row is
    'One-based data row from the Drugs worksheet, excluding its header.';
comment on column public."UPP_drugs".release_date is
    'Release Date from the workbook Version worksheet.';
comment on column public."UPP_drugs".effective_date is
    'Effective Date from the workbook Version worksheet.';
comment on column public."UPP_drugs".strength is
    'Original strength text, preserving compound values and punctuation.';
