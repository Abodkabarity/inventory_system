begin;
set local plpgsql.check_asserts=on;
-- Run only in a disposable transaction and always roll back.
do $test$
declare
  sku text := 'QA-' || gen_random_uuid()::text;
  actor uuid := (select user_id from public.app_users where lower(role::text)='inventory' and is_active limit 1);
  a text := repeat('a',64);
  b text := repeat('b',64);
  c text := repeat('c',64);
  upload_a jsonb := jsonb_build_object('sha256',a,'object_path',sku||'/'||a||'.jpg','content_type','image/jpeg','byte_size',42);
  upload_b jsonb := jsonb_build_object('sha256',b,'object_path',sku||'/'||b||'.jpg','content_type','image/jpeg','byte_size',46);
  upload_c jsonb := jsonb_build_object('sha256',c,'object_path',sku||'/'||c||'.jpg','content_type','image/jpeg','byte_size',47);
begin
  if has_function_privilege('authenticated','public.edit_stock_gallery(text,uuid,text,text,text[],jsonb)','execute')
    or has_function_privilege('anon','public.edit_stock_gallery(text,uuid,text,text,text[],jsonb)','execute')
    or not has_function_privilege('service_role','public.edit_stock_gallery(text,uuid,text,text,text[],jsonb)','execute')
    then raise exception 'ACL'; end if;
  insert into public.stock_image_archive_items(item_code,item_name,job_id,status) values(sku,'QA','catalog-v1','complete');
  begin
    perform public.edit_stock_gallery(sku,gen_random_uuid(),'add',null,null,upload_a);
    raise exception 'Unauthorized write allowed';
  exception when insufficient_privilege then null; end;
  assert public.edit_stock_gallery(sku,actor,'add',null,null,upload_a)='ok';
  assert public.edit_stock_gallery(sku,actor,'add',null,null,upload_b)='ok';
  assert public.edit_stock_gallery(sku,actor,'add',null,null,upload_a)='duplicate';
  assert public.edit_stock_gallery(sku,actor,'primary',b,array[a,b],null)='ok';
  assert public.edit_stock_gallery(sku,actor,'delete',a,array[a,b],null)='stale';
  assert public.edit_stock_gallery(sku,actor,'delete',c,array[b,a],null)='stale';
  assert public.edit_stock_gallery(sku,actor,'replace',b,array[b,a],upload_a)='duplicate';
  assert public.edit_stock_gallery(sku,actor,'replace',b,array[b,a],upload_c)='ok';
  assert public.edit_stock_gallery(sku,actor,'replace',a,array[c,a],upload_b)='ok';
  assert public.edit_stock_gallery(sku,actor,'delete',c,array[c,b],null)='ok';
  assert public.edit_stock_gallery(sku,actor,'delete',b,array[b],null)='ok';
  assert not exists(select 1 from public.stock_product_images where item_code=sku and removed_at is null);
  assert public.edit_stock_gallery(sku,actor,'add',null,null,upload_a)='ok';
  assert (select count(*) from public.stock_gallery_events where item_code=sku)=8;
  assert (select count(*) from public.stock_product_images where item_code=sku and removed_at is null)=1;
end $test$;
rollback;
