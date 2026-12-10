-- Fix next-day submissions after 9 PM: eligibility belongs to the order date.
-- Preserve quantity formulas, existing source IDs, upserts and scheduling.
do $fix$
declare d text; patched text;
begin
  select pg_get_functiondef('public.sync_product_movement_for_branch(date,text)'::regprocedure) into d;
  patched:=replace(d,'to_char(current_date,','to_char(p_run_date,');
  if patched=d then raise exception 'Unexpected movement sync definition; date patch refused'; end if;
  execute patched;
end $fix$;

-- Repair only submitted current/next-day branches with no daily movements.
-- The established synchronizer remains the sole quantity/source-ID writer.
do $repair$
declare r record;
begin
  for r in select s.run_date,s.branch_name from public.order_submissions s
    join public.branches b on b.branch_name=s.branch_name and b.is_active is true
    where s.status='submitted'
    and s.run_date between (now() at time zone 'Asia/Dubai')::date and (now() at time zone 'Asia/Dubai')::date+1
    and btrim(to_char(s.run_date,'Day'))=any(b.order_days)
    and not exists(select 1 from public.product_movement_history m where m.branch=s.branch_name
      and m.movement_date=s.run_date and m.movement_type='daily_order')
  loop perform public.sync_product_movement_for_branch(r.run_date,r.branch_name); end loop;
end $repair$;
