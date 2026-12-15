-- Uploaded physical preparation is the comparison reference; demand stays a ceiling.
set local lock_timeout='5s';set local statement_timeout='20s';
create function mobile_picking_private.verification_preparation_version(p_branch text,p_date date,p_category text)
returns text language sql stable set search_path='' as $$
 select md5(coalesce(string_agg(l.item_code||':'||l.revision::text,','order by l.item_code),''))
 from mobile_picking_private.lines l where l.branch=p_branch and l.movement_date=p_date and l.category=p_category
$$;
create function mobile_picking_private.verification_prepared_comparison(p_branch text,p_date date,p_category text)
returns jsonb language sql stable set search_path='' as $$
 select jsonb_build_object('preparation_complete',ready,
  'preparation_version',mobile_picking_private.verification_preparation_version(p_branch,p_date,p_category),
  'prepared_counts',case when ready then(select coalesce(jsonb_object_agg(l.item_code,l.qty),'{}'::jsonb)
   from mobile_picking_private.lines l where l.branch=p_branch and l.movement_date=p_date and l.category=p_category)else null end)
 from(select mobile_picking_private.verification_preparation_complete(p_branch,p_date,p_category)ready)r
$$;
revoke all on function mobile_picking_private.verification_preparation_version(text,date,text),
 mobile_picking_private.verification_prepared_comparison(text,date,text)from public,anon,authenticated;
do $patch$declare d text;old text;begin
 d:=pg_get_functiondef('mobile_picking_private.verification_blind(mobile_picking_private.verifications)'::regprocedure);
 old:='mobile_picking_private.verification_preparation_complete(v.branch,v.movement_date,v.category))';
 if position(old in d)=0 then raise exception 'Unexpected blind comparison response';end if;
 execute replace(d,old,old||'||mobile_picking_private.verification_prepared_comparison(v.branch,v.movement_date,v.category)');
 d:=pg_get_functiondef('mobile_picking_private.verify_before_scanner_role(text,text,date,text,text,uuid,uuid,bigint,uuid,jsonb)'::regprocedure);
 old:='return jsonb_build_object(''count_limits'',mobile_picking_private.verification_count_limits(p_branch,p_date,p_category));';
 if position(old in d)=0 then raise exception 'Unexpected owned limits response';end if;
 d:=replace(d,old,replace(old,';','||mobile_picking_private.verification_prepared_comparison(p_branch,p_date,p_category);'));
 old:='return jsonb_build_object(''phase'',''working'',''preparation_complete'',mobile_picking_private.verification_preparation_complete(p_branch,p_date,p_category));';
 if position(old in d)=0 then raise exception 'Unexpected heartbeat response';end if;
 d:=replace(d,old,replace(old,';','||mobile_picking_private.verification_prepared_comparison(p_branch,p_date,p_category);'));
 execute d;
 d:=pg_get_functiondef('mobile_picking_private.verify_directory_before_scanner_role(date)'::regprocedure);
 old:='''preparation_complete'',mobile_picking_private.verification_preparation_complete(b->>''name'',v_date,s->>''category''),';
 if position(old in d)=0 then raise exception 'Unexpected directory readiness';end if;
 execute replace(d,old,old||E'\n'||'''preparation_version'',mobile_picking_private.verification_preparation_version(b->>''name'',v_date,s->>''category''),');
end $patch$;
notify pgrst,'reload schema';
