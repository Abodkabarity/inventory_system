-- Missing and unreadable preparation results need an explicit Store review,
-- including when both the prepared and independently counted quantities are 0.
-- Preserve all business rows, original receipts, public wrappers and permissions.
create function mobile_picking_private.verification_has_preparation_issues(p_items jsonb)
returns boolean language sql immutable set search_path='' as $$
 select coalesce(p_items,'[]'::jsonb) @> '[{"not_found":true}]'::jsonb
     or coalesce(p_items,'[]'::jsonb) @> '[{"barcode_unreadable":true}]'::jsonb
$$;
revoke all on function mobile_picking_private.verification_has_preparation_issues(jsonb)
 from public,anon,authenticated;

do $patch$ declare d text;old text;begin
 -- Update the revoked implementation behind the scanner role's guarded wrapper.
 d:=pg_get_functiondef('mobile_picking_private.verify_before_scanner_role(text,text,date,text,text,uuid,uuid,bigint,uuid,jsonb)'::regprocedure);
 old:='has_diff:=exists(select 1 from jsonb_array_elements(snap->''items'') x where';
 if length(d)-length(replace(d,old,''))<>length(old) then raise exception 'Unexpected verification comparison';end if;
 execute replace(d,old,'has_diff:=mobile_picking_private.verification_has_preparation_issues(snap->''items'') or exists(select 1 from jsonb_array_elements(snap->''items'') x where');

 -- Existing matched records with these flags also need review; an explicit,
 -- still-valid Store approval is honored. Never rewrite old scan/history rows.
 d:=pg_get_functiondef('public.mobile_pick_transfer_export(text,date,text)'::regprocedure);
 old:='v.approved_hash is distinct from s->>''hash'' then';
 if position(old in d)=0 then raise exception 'Unexpected transfer verification gate';end if;
 execute replace(d,old,'v.approved_hash is distinct from s->>''hash'' or (v.review=''matched'' and mobile_picking_private.verification_has_preparation_issues(s->''items'')) then');

 d:=pg_get_functiondef('public.store_pick_monitor(date)'::regprocedure);
 old:='''review'',coalesce(v.review,''pending'')';
 if position(old in d)=0 then raise exception 'Unexpected monitor review state';end if;
 d:=replace(d,old,'''review'',case when v.review=''matched'' and mobile_picking_private.verification_has_preparation_issues(v.snapshot) then ''pending'' else coalesce(v.review,''pending'') end');
 old:='v.phase=''completed'' and v.review in (''matched'',''approved'')';
 if position(old in d)=0 then raise exception 'Unexpected monitor export gate';end if;
 execute replace(d,old,'v.phase=''completed'' and (v.review=''approved'' or (v.review=''matched'' and not mobile_picking_private.verification_has_preparation_issues(v.snapshot)))');

 d:=pg_get_functiondef('public.store_verify_review(text,date,text,text,bigint,text,uuid,text,boolean)'::regprocedure);
 old:='''phase'',v.phase,''review'',v.review,''revision'',v.revision,''hash'',s->>''hash''';
 if position(old in d)=0 then raise exception 'Unexpected review read state';end if;
 execute replace(d,old,'''phase'',v.phase,''review'',case when v.review=''matched'' and mobile_picking_private.verification_has_preparation_issues(s->''items'') then ''pending'' else v.review end,''revision'',v.revision,''hash'',s->>''hash''');
end $patch$;
