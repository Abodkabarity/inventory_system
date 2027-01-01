-- STORE remains the task destination. Only its live stock source changes.
-- Keep authorization, task contents, recorded quantities and pagination intact.
begin;
set local lock_timeout = '3s';
set local statement_timeout = '20s';
do $migration$
declare
  original text := pg_get_functiondef(
    'stock_take_private.stock_check_items(text,uuid,uuid,integer)'::regprocedure
  );
  old_join text := 'left join public.stk_ledger l on l.branch_name=t.branch_name and l.item_code=t.item_code';
  new_join text := 'left join public.stk_ledger l on l.branch_name=case when lower(btrim(t.branch_name))=''store'' then ''Main Virtual'' else t.branch_name end and l.item_code=t.item_code';
begin
  if strpos(original,new_join)>0 then
    return;
  end if;
  if (length(original)-length(replace(original,old_join,'')))/length(old_join)<>1 then
    raise exception 'Unexpected Stock Check ledger join. Review before changing it.';
  end if;
  execute replace(original,old_join,new_join);
end
$migration$;
commit;
