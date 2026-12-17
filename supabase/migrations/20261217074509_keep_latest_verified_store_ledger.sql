-- Both importers call this private function after verifying every stored cell.
-- The replacement, publication marker, pruning and API receipt commit together.
create or replace function mobile_picking_private.publish_reservation_ledger(
  p_date date, p_hash text, p_rows bigint
) returns void
language plpgsql security definer set search_path = '' as $$
declare
  n bigint;
  first_row integer;
  last_row integer;
  imports timestamptz;
  valid boolean;
  g bigint;
begin
  if p_date is null or p_hash is null or p_hash !~ '^[0-9a-f]{64}$'
     or p_rows is null or p_rows <= 0 then
    raise sqlstate '22023' using message = 'Invalid verified ledger publication.';
  end if;
  if p_date > (now() at time zone 'Asia/Dubai')::date then
    raise sqlstate '22023' using message = 'A future STORE ledger cannot be published.';
  end if;

  -- The unique (report_date, company, report_branch_id, source_row_no) key
  -- makes a 1..n range with n rows contiguous.
  select count(*), min(source_row_no), max(source_row_no), min(imported_at),
         bool_and(source_file_sha256 = p_hash and imported_at <= now())
    into n, first_row, last_row, imports, valid
    from public.stk_ledger_batch
   where company = 'APG' and report_branch_id = 68 and branch_name = 'STORE'
     and report_date = p_date;
  if n <> p_rows or first_row <> 1 or last_row <> n or valid is not true then
    raise sqlstate '22023' using message = 'Ledger publication is incomplete or mixed.';
  end if;

  -- Serialize different dates as well as the importers' per-date locks.
  -- Reject a late writer, including its staged rows, without moving backwards.
  perform pg_advisory_xact_lock(hashtextextended('stk-ledger-publication:APG:68', 0));
  if exists (select 1 from public.stk_ledger_batch
              where company = 'APG' and report_branch_id = 68 and branch_name = 'STORE'
                and report_date > p_date)
     or exists (select 1 from mobile_picking_private.ledger_publication
                 where singleton and report_date > p_date) then
    raise sqlstate 'PT409' using message = 'A newer STORE ledger is already published.';
  end if;

  insert into mobile_picking_private.ledger_publication as old
      (singleton, report_date, source_hash, row_count, imported_at)
    values (true, p_date, p_hash, p_rows, imports)
    on conflict (singleton) do update
       set generation = old.generation + 1, report_date = excluded.report_date,
           source_hash = excluded.source_hash, row_count = excluded.row_count,
           imported_at = excluded.imported_at, published_at = clock_timestamp()
     where (old.report_date, old.source_hash, old.row_count, old.imported_at)
        is distinct from (excluded.report_date, excluded.source_hash,
                          excluded.row_count, excluded.imported_at)
    returning generation into g;
  if g is not null then
    insert into mobile_picking_private.reservation_signals(branch, movement_date)
      values (null, null);
  end if;

  -- A download, a stale snapshot or a failed upload cannot retire stock.
  -- Use the same UAE cycle guard as live reservations and Transfer export.
  if p_date = (now() at time zone 'Asia/Dubai')::date and exists (
    select 1 from mobile_picking_private.cycle_ledger() c
     where c.report_date = p_date and c.source_hash = p_hash and c.imported_at = imports
  ) then
    delete from public.stk_ledger_batch
     where company = 'APG' and report_branch_id = 68 and branch_name = 'STORE'
       and report_date < p_date;
  end if;
end
$$;
