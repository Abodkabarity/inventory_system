-- Soft deletion keeps content-addressed originals private and prevents automatic
-- imports from bringing a removed image back into the product gallery.
alter table public.stock_product_images add column removed_at timestamptz;

create table public.stock_gallery_events (
  id bigint generated always as identity primary key,
  happened_at timestamptz not null default clock_timestamp(),
  actor uuid not null,
  item_code text not null,
  action text not null check (action in ('add','replace','primary','delete')),
  before_order text[] not null,
  after_order text[] not null
);
alter table public.stock_gallery_events enable row level security;
revoke all on public.stock_gallery_events from public,anon,authenticated,service_role;

-- Called only by the authenticated gallery Edge Function, after binary upload.
-- The parent lock serializes edits for this SKU, including its first upload.
create function public.edit_stock_gallery(
  p_sku text, p_actor uuid, p_action text, p_target text,
  p_expected text[], p_upload jsonb
) returns text language plpgsql security definer set search_path = '' as $$
declare
  old_order text[];
  new_order text[];
  new_hash text := p_upload->>'sha256';
  suffix text;
begin
  if not exists (select 1 from public.app_users where user_id=p_actor
      and lower(btrim(role::text))='inventory' and is_active is true) then
    raise exception 'Inventory access required' using errcode='42501';
  end if;
  perform 1 from public.stock_image_archive_items where item_code=p_sku for update;
  if not found then return 'stale'; end if;
  select coalesce(array_agg(sha256 order by ordinal,created_at,sha256),'{}')
    into old_order from public.stock_product_images
    where item_code=p_sku and removed_at is null;
  if p_action is null or p_action not in ('add','replace','primary','delete') then
    raise exception 'Unknown gallery action';
  end if;
  if p_action <> 'add' and (old_order is distinct from p_expected
      or array_position(old_order,p_target) is null) then return 'stale'; end if;

  if p_action in ('add','replace') then
    suffix := case p_upload->>'content_type'
      when 'image/jpeg' then 'jpg' when 'image/png' then 'png'
      when 'image/gif' then 'gif' when 'image/avif' then 'avif'
      when 'image/webp' then 'webp' end;
    if suffix is null or new_hash is null or new_hash !~ '^[0-9a-f]{64}$'
       or (p_upload->>'object_path') is distinct from (p_sku || '/' || new_hash || '.' || suffix)
       or coalesce((p_upload->>'byte_size')::integer,0) not between 1 and 10485760 then
      raise exception 'Invalid uploaded photo';
    end if;
    if new_hash=any(old_order) then return 'duplicate'; end if;
    insert into public.stock_product_images as i
      (item_code,sha256,object_path,source_url,source_page,ordinal,byte_size,content_type,uploaded_by,source_kind)
    values (p_sku,new_hash,p_upload->>'object_path','manual:'||new_hash,'manual',100000,
      (p_upload->>'byte_size')::integer,p_upload->>'content_type',p_actor,'manual')
    on conflict (item_code,sha256) do update set removed_at=null
      where i.removed_at is not null;
    if not found then return 'stale'; end if;
  end if;

  new_order := case p_action
    when 'primary' then array_prepend(p_target,array_remove(old_order,p_target))
    when 'delete' then array_remove(old_order,p_target)
    when 'replace' then array_replace(old_order,p_target,new_hash)
    when 'add' then array_append(old_order,new_hash) end;
  if old_order=new_order then return 'ok'; end if;
  if p_action in ('delete','replace') then
    update public.stock_product_images set removed_at=clock_timestamp()
      where item_code=p_sku and sha256=p_target;
  end if;
  -- Keep the explicit order ahead of any future website imports.
  update public.stock_product_images i set ordinal=o.position::integer-cardinality(new_order)-1
    from unnest(new_order) with ordinality as o(hash,position)
    where i.item_code=p_sku and i.sha256=o.hash;
  insert into public.stock_gallery_events(actor,item_code,action,before_order,after_order)
    values (p_actor,p_sku,p_action,old_order,new_order);
  return 'ok';
end $$;
revoke all on function public.edit_stock_gallery(text,uuid,text,text,text[],jsonb) from public,anon,authenticated;
grant execute on function public.edit_stock_gallery(text,uuid,text,text,text[],jsonb) to service_role;
