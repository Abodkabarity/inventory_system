set local lock_timeout='5s';
set local statement_timeout='30s';

-- Informational preparation annotations. Stock, Qty and review outcomes use their existing paths.
alter table mobile_picking_private.lines
 add column missing_batches jsonb not null default '[]'::jsonb,
 add column batch_issues_by text,
 add column batch_issues_at timestamptz;
alter table mobile_picking_private.lines add constraint missing_batches_array
 check(jsonb_typeof(missing_batches)='array' and jsonb_array_length(missing_batches)<=100);

create function mobile_picking_private.save_batch_issues(p_line uuid,p_batches jsonb,p_picker text)
returns void language plpgsql set search_path='' as $$
declare entry jsonb; maximum numeric;
begin
 if p_batches is null then return;end if;
 if jsonb_typeof(p_batches)<>'array' or jsonb_array_length(p_batches)>100 then
  raise sqlstate '22023' using message='Invalid batch notes.';
 end if;
 select expected_qty into strict maximum from mobile_picking_private.lines where id=p_line for update;
 for entry in select value from jsonb_array_elements(p_batches) loop
  if jsonb_typeof(entry)<>'object' or jsonb_typeof(entry->'batch_no') is distinct from 'string'
    or length(entry->>'batch_no')>500 or jsonb_typeof(entry->'qty') is distinct from 'number' then
   raise sqlstate '22023' using message='Invalid batch note.';
  end if;
  if (entry->>'qty')::numeric<=0 or (entry->>'qty')::numeric>maximum
    or (entry->>'qty')::numeric<>trunc((entry->>'qty')::numeric) then
   raise sqlstate '22023' using message='Invalid batch note Qty.';
  end if;
 end loop;
 if (select count(distinct value->>'batch_no') from jsonb_array_elements(p_batches))<>jsonb_array_length(p_batches) then
  raise sqlstate '22023' using message='Duplicate batch notes.';
 end if;
 update mobile_picking_private.lines set missing_batches=p_batches,
  batch_issues_by=btrim(p_picker),batch_issues_at=clock_timestamp()
 where id=p_line and missing_batches is distinct from p_batches;
end $$;
revoke all on function mobile_picking_private.save_batch_issues(uuid,jsonb,text) from public,anon,authenticated;

-- Preserve the installed function signatures, receipt hashing and all ownership/quantity rules.
do $patch$
declare body text; needle text;
begin
 body:=pg_get_functiondef('mobile_picking_private.line_json(uuid)'::regprocedure);
 needle:='''barcode_unreadable'',l.barcode_unreadable';
 if (length(body)-length(replace(body,needle,'')))/length(needle)<>1 then
  raise exception 'Unexpected preparation line serializer';
 end if;
 execute replace(body,needle,'''missing_batches'',l.missing_batches,'||needle);
 body:=pg_get_functiondef('public.mobile_pick_offline(text,text,date,text,text,uuid,uuid,uuid,jsonb)'::regprocedure);
 needle:='   if amount>0 then perform mobile_picking_private.use_shared_preparation(l.id,p_claim_id,amount);end if;';
 if (length(body)-length(replace(body,needle,'')))/length(needle)<>1 then
  raise exception 'Unexpected offline synchronization function';
 end if;
 execute replace(body,needle,'   perform mobile_picking_private.save_batch_issues(l.id,row->''missing_batches'',p_picker);'||chr(10)||needle);
end $patch$;

-- New clients use an atomic, exactly replayable envelope for direct online saves.
-- The existing claimed endpoint and all older clients keep their original contract.
create function public.mobile_pick_batch_reported(
 p_client_id uuid,p_claim_id uuid,p_action text,p_branch text,p_date date,p_category text,p_picker text,
 p_item text,p_qty numeric,p_revision bigint,p_request_id uuid,p_barcode text,p_returned boolean,p_missing_batches jsonb)
returns jsonb language plpgsql security definer set search_path=''
set statement_timeout='15s' set lock_timeout='5s' as $$
declare uid uuid:=mobile_picking_private.assert_picker(); payload jsonb;op mobile_picking_private.operations;
 result jsonb;lid uuid;
begin
 if p_request_id is null or p_action is null or p_action not in ('confirm_pick','amend_pick','not_found','barcode_unreadable') then
  raise sqlstate '22023' using message='Invalid preparation save.';
 end if;
 payload:=jsonb_build_array('batch_reported',p_client_id,p_claim_id,p_action,p_branch,p_date,p_category,
  p_picker,p_item,p_qty,p_revision,p_barcode,p_returned,p_missing_batches);
 perform pg_advisory_xact_lock(hashtextextended('mobile-category:'||p_date||':'||p_branch||':'||p_category,0));
 select * into op from mobile_picking_private.operations where request_id=p_request_id;
 if found then
  if op.owner_id<>uid or op.payload<>payload then raise sqlstate 'PT409' using message='Save request ID already used.';end if;
  return op.response;
 end if;
 result:=public.mobile_pick_batch_claimed(p_client_id,p_claim_id,p_action,p_branch,p_date,p_category,p_picker,
  p_item,p_qty,p_revision,gen_random_uuid(),p_barcode,p_returned);
 lid:=(result->'line'->>'id')::uuid;
 if lid is null then raise sqlstate 'PT409' using message='Reopen this product and try again.';end if;
 perform mobile_picking_private.save_batch_issues(lid,p_missing_batches,p_picker);
 result:=jsonb_set(result,'{line}',mobile_picking_private.line_json(lid));
 insert into mobile_picking_private.operations values(p_request_id,uid,payload,result,clock_timestamp());
 return result;
end $$;
revoke all on function public.mobile_pick_batch_reported(uuid,uuid,text,text,date,text,text,text,numeric,bigint,uuid,text,boolean,jsonb) from public,anon;
grant execute on function public.mobile_pick_batch_reported(uuid,uuid,text,text,date,text,text,text,numeric,bigint,uuid,text,boolean,jsonb) to authenticated;

create function public.store_pick_batch_issues_report(p_date date)
returns jsonb language plpgsql stable security definer set search_path='' set statement_timeout='20s' as $$
declare base jsonb; rows jsonb;
begin
 base:=public.store_pick_monitor(p_date);
 select coalesce(jsonb_agg(jsonb_build_object(
  'branch',l.branch,'category',l.category,'item_code',l.item_code,
  'description',coalesce(nullif(r.item_name,''),l.item_code),
  'expected_qty',l.expected_qty,'qty',l.qty,'batch_no',b->>'batch_no',
  'batch_qty',(b->>'qty')::numeric,'prepared_by',coalesce(l.batch_issues_by,l.prepared_by,r.picker_name,''),
  'reported_at',l.batch_issues_at,'issue','Batch not found'
 )order by l.branch,l.category,l.item_code,b->>'batch_no'),'[]'::jsonb) into rows
 from mobile_picking_private.lines l
 join public.mobile_order_pick_results r on r.id=l.result_id and r.branch=l.branch
  and r.movement_date=l.movement_date and r.category=l.category and r.item_code=l.item_code
 cross join lateral jsonb_array_elements(l.missing_batches)b
 where l.movement_date=p_date and l.status in('submitted','reconciled')
  and l.missing_batches<>'[]'::jsonb
  and exists(select 1 from jsonb_array_elements(base->'branches')br where br->>'branch'=l.branch);
 return jsonb_build_object('movement_date',p_date,'rows',rows);
end $$;
revoke all on function public.store_pick_batch_issues_report(date) from public,anon;
grant execute on function public.store_pick_batch_issues_report(date) to authenticated;
notify pgrst,'reload schema';
