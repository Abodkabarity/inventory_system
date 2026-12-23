set local lock_timeout='5s';
set local statement_timeout='20s';

-- Uploaded items are already authoritative, even while their parent section is
-- still being prepared. Unuploaded items have no reference, not a reference of 0.
-- Whole-section readiness and all finish/review/export gates remain unchanged.
create or replace function mobile_picking_private.verification_prepared_comparison(p_branch text,p_date date,p_category text)
returns jsonb language sql stable set search_path='' as $$
 select jsonb_build_object('preparation_complete',ready,
  'preparation_version',mobile_picking_private.verification_preparation_version(p_branch,p_date,p_category),
  'prepared_counts',(select coalesce(jsonb_object_agg(l.item_code,l.qty),'{}'::jsonb)
   from mobile_picking_private.lines l where l.branch=p_branch and l.movement_date=p_date and l.category=p_category
    and(ready or l.status in('submitted','reconciled'))))
 from(select mobile_picking_private.verification_preparation_complete(p_branch,p_date,p_category)ready)r
$$;
-- CREATE OR REPLACE preserves this existing private function's owner and ACL.
notify pgrst,'reload schema';
