-- Store records physically reviewed Qty with the same nonexclusive batch rule
-- as preparation. Final export still requires latest real stock coverage.
set local lock_timeout='5s';set local statement_timeout='20s';
do $patch$declare d text;old text;begin
 d:=pg_get_functiondef('public.store_pick_correct(uuid,bigint,numeric,text,boolean,uuid,text)'::regprocedure);
 old:='if v_remaining>0 then raise sqlstate ''PT409'' using message=''Not enough unreserved batch Qty. The previous result is unchanged.'';end if;';
 if length(d)-length(replace(d,old,''))<>length(old)then raise exception 'Unexpected Store correction shortage boundary';end if;
 execute replace(d,old,$shared$
    if v_remaining>0 then
      -- Retained own capacity and genuinely free stock are used first. Only the
      -- missing physical quantity gets a shared positive-batch reference. Never
      -- modify another device, its revision, receipt or preparation evidence.
      for pool in
        with pools as(
          select coalesce(btrim(s.batch_no),'')batch_no,s.expiry_date,sum(s.actual_qty)qty,
            sum(sum(s.actual_qty))over(partition by coalesce(btrim(s.batch_no),''))signed_qty
          from public.stk_ledger_batch s where s.company='APG'and s.report_branch_id=68 and s.branch_name='STORE'
            and s.report_date=v_date and s.item_code=v.item_code
          group by coalesce(btrim(s.batch_no),''),s.expiry_date
        )select batch_no,expiry_date from pools where qty>0 and signed_qty>0
          and(expiry_date is null or expiry_date>=(now()at time zone 'Asia/Dubai')::date)
          order by expiry_date nulls last,batch_no limit 1
      loop
        insert into mobile_picking_private.allocations(line_id,item_code,batch_no,expiry_date,qty)
          values(v.id,v.item_code,pool.batch_no,pool.expiry_date,v_remaining)
        on conflict(line_id,batch_no)do update set qty=allocations.qty+excluded.qty;
        v_remaining:=0;
      end loop;
    end if;
    if v_remaining>0 then raise sqlstate 'PT409' using message='No positive batch stock is available in the latest report. The previous result is unchanged.';end if;
$shared$);
 d:=pg_get_functiondef('mobile_picking_private.offline_update_payload(text,date,text)'::regprocedure);
 old:='select s.line_id,s.batch_no,s.expiry_date,s.qty-s.used_qty';
 if length(d)-length(replace(d,old,''))<>length(old)then raise exception 'Unexpected shared capacity payload';end if;
 d:=replace(d,old,'select s.line_id,s.batch_no,s.expiry_date,least(s.qty-s.used_qty,greatest(0,l.expected_qty-mobile_picking_private.mobile_line_budget(l.id)))');
 old:='where c.active and c.offline_pinned and s.qty>s.used_qty';
 if position(old in d)=0 then raise exception 'Unexpected shared plan activity guard';end if;
 execute replace(d,old,old||' and l.expected_qty>mobile_picking_private.mobile_line_budget(l.id)');
end $patch$;
notify pgrst,'reload schema';
