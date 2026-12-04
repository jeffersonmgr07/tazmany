begin;
create function tazmany.campaign_view(cid uuid) returns jsonb language sql stable set search_path='' as $$
 select jsonb_build_object('id',c.id,'title',c.title,'summary',c.summary,'description',c.description,'categoryId',c.category_id,'cityId',c.city_id,'imageUrl',c.image_url,'status',c.status,'pauseSource',c.pause_source,'merchantName',m.trade_name,'normalPriceCents',o.regular_minor,'offerPriceCents',o.public_minor,'clubPriceCents',o.club_minor,'inventoryTotal',o.stock_total,'inventory',o.stock_total,'sold',o.stock_sold,'revenueCents',0,'maxPerCustomer',o.max_per_customer,'salesStartAt',c.sales_start_at,'salesEndAt',c.sales_end_at,'redemptionStartAt',c.redemption_start_at,'redemptionEndAt',c.redemption_end_at,'branchIds',coalesce((select jsonb_agg(b.branch_id) from tazmany.campaign_branches b where b.campaign_id=c.id),'[]'::jsonb)) || coalesce(v.snapshot->'conditions','{}'::jsonb)
 from tazmany.campaigns c join tazmany.merchants m on m.id=c.merchant_id join tazmany.campaign_options o on o.campaign_id=c.id and o.enabled join lateral(select snapshot from tazmany.campaign_versions where campaign_id=c.id order by version_number desc limit 1)v on true where c.id=cid limit 1
$$;
revoke all on function tazmany.campaign_view(uuid) from public,anon,authenticated;
create function tazmany.campaign_ops(action text,payload jsonb default '{}'::jsonb) returns jsonb language plpgsql security definer set search_path='' as $$
declare u uuid:=tazmany.require_user(); mid uuid; c tazmany.campaigns%rowtype; vid uuid; cid uuid; o jsonb; cond jsonb; bids uuid[]; city text; cat text; title_text text; summary_text text; desc_text text; img text; reg bigint; pub bigint; club bigint; stock integer; maxqty integer; ss timestamptz; se timestamptz; rs timestamptz; re timestamptz; dec text; note text; ns text; vnum integer; is_admin boolean; owner_mode text;
begin
 if jsonb_typeof(payload)<>'object' or octet_length(payload::text)>30000 then raise exception 'INVALID_PAYLOAD';end if;
 is_admin:=exists(select 1 from tazmany.admin_roles where user_id=u and role in ('SUPERADMIN','ADMIN','MODERATOR'));
 if action='queue' then
  if not is_admin then raise exception 'FORBIDDEN' using errcode='42501';end if;
  return coalesce((select jsonb_agg(tazmany.campaign_view(q.id)) from (select id from tazmany.campaigns where status='ENVIADA_A_REVISION' order by created_at limit 100) q),'[]'::jsonb);
 end if;
 if action='review' then
  if not is_admin then raise exception 'FORBIDDEN' using errcode='42501';end if;
  cid:=(payload->>'id')::uuid;select * into c from tazmany.campaigns where id=cid for update;
  if c.id is null or c.status<>'ENVIADA_A_REVISION' then raise exception 'INVALID_CAMPAIGN_STATE';end if;
  if exists(select 1 from tazmany.merchant_members where merchant_id=c.merchant_id and user_id=u and enabled) then raise exception 'SELF_REVIEW_FORBIDDEN';end if;
  if not exists(select 1 from tazmany.merchants where id=c.merchant_id and onboarding_status in ('APROBADO','ACTIVO')) then raise exception 'MERCHANT_NOT_APPROVED';end if;
  select id into vid from tazmany.campaign_versions where campaign_id=cid and status='SUBMITTED' order by version_number desc limit 1;
  if vid is null then raise exception 'INVALID_CAMPAIGN_STATE';end if;
  dec:=payload->>'decision';note:=btrim(coalesce(payload->>'reason',''));
  if dec='APPROVE' then
   if payload->'confirmed' is distinct from 'true'::jsonb or c.sales_end_at<=now() then raise exception 'INVALID_REVIEW';end if;
   update tazmany.campaign_versions set status='APPROVED',approved_by=u,approved_at=now() where id=vid;
   ns:=case when c.sales_start_at>now() then 'PROGRAMADA' else 'ACTIVA' end;
   update tazmany.campaigns set status=ns,published_version_id=vid,pause_source=null where id=cid;
  elsif dec='REQUEST_CHANGES' and length(note) between 10 and 1000 then
   update tazmany.campaign_versions set status='REJECTED',snapshot=snapshot||jsonb_build_object('reviewNotes',note) where id=vid;
   ns:='CAMBIOS_SOLICITADOS';update tazmany.campaigns set status=ns where id=cid;
  else raise exception 'INVALID_REVIEW';end if;
  insert into tazmany.audit_log(actor_id,action,entity_type,entity_id,metadata) values(u,'CAMPAIGN_REVIEW','CAMPAIGN',cid::text,jsonb_build_object('status',ns,'reason',note));
  return jsonb_build_object('id',cid,'status',ns);
 end if;
 select m.id,d.business_mode into mid,owner_mode from tazmany.merchants m join tazmany.merchant_members a on a.merchant_id=m.id join tazmany.merchant_details d on d.merchant_id=m.id where a.user_id=u and a.enabled and a.role='MERCHANT_OWNER' and m.onboarding_status in ('APROBADO','ACTIVO') order by m.created_at limit 1;
 if mid is null then raise exception 'MERCHANT_NOT_APPROVED';end if;
 if action='list' then return coalesce((select jsonb_agg(tazmany.campaign_view(q.id)) from (select id from tazmany.campaigns where merchant_id=mid order by created_at desc limit 100)q),'[]'::jsonb);end if;
 perform pg_advisory_xact_lock(hashtextextended(mid::text,1));
 if nullif(payload->>'id','') is not null then
  cid:=(payload->>'id')::uuid;select * into c from tazmany.campaigns where id=cid and merchant_id=mid for update;
  if c.id is null then raise exception 'FORBIDDEN' using errcode='42501';end if;
 end if;
 if action='editor' then
  if c.id is null then raise exception 'INVALID_CAMPAIGN_STATE';end if;
  return tazmany.campaign_view(cid);
 elsif action='save' then
  if c.id is not null and (c.status not in ('BORRADOR','CAMBIOS_SOLICITADOS','RECHAZADA') or c.published_version_id is not null) then raise exception 'INVALID_CAMPAIGN_STATE';end if;
  if (select checkout_enabled from tazmany.commercial_policy) then raise exception 'CHECKOUT_MIGRATION_REQUIRED';end if;
  title_text:=btrim(coalesce(payload->>'title',''));summary_text:=btrim(coalesce(payload->>'summary',''));desc_text:=btrim(coalesce(payload->>'description',''));img:=coalesce(payload->>'imageUrl','');city:=payload->>'cityId';cat:=payload->>'categoryId';o:=payload->'options'->0;
  reg:=(payload->>'normalPriceCents')::bigint;pub:=(payload->>'offerPriceCents')::bigint;club:=(payload->>'clubPriceCents')::bigint;stock:=(o->>'inventoryTotal')::integer;maxqty:=(payload->>'maxPerCustomer')::integer;
  ss:=(payload->>'salesStartAt')::timestamptz;se:=(payload->>'salesEndAt')::timestamptz;rs:=(payload->>'redemptionStartAt')::timestamptz;re:=(payload->>'redemptionEndAt')::timestamptz;
  if length(title_text) not between 3 and 150 or length(summary_text) not between 3 and 260 or length(desc_text) not between 3 and 4000 or length(img)>1000 or img !~ '^https://[^[:space:]]+$' or not coalesce(reg>pub and pub>=club and club>0 and reg<=100000000 and stock between 1 and 100000 and maxqty between 1 and 100 and maxqty<=stock and se>ss and se>now() and re>rs and re>=se,false) then raise exception 'INVALID_CAMPAIGN';end if;
  if not exists(select 1 from tazmany.cities where id=city and enabled and country_code='PE') or not exists(select 1 from tazmany.categories where id=cat and enabled) then raise exception 'INVALID_MARKET';end if;
  select coalesce(array_agg(distinct x::uuid),array[]::uuid[]) into bids from jsonb_array_elements_text(coalesce(payload->'branchIds','[]'::jsonb)) x;
  if cardinality(bids)>30 or (owner_mode<>'DIGITAL' and cardinality(bids)=0) or exists(select 1 from unnest(bids) x(id) where not exists(select 1 from tazmany.branches b where b.id=x.id and b.merchant_id=mid and b.city_id=city and b.enabled)) or (cardinality(bids)=0 and not exists(select 1 from tazmany.merchants where id=mid and city_id=city)) then raise exception 'INVALID_BRANCH';end if;
  if jsonb_typeof(payload->'includes') is distinct from 'array' or jsonb_typeof(payload->'restrictions') is distinct from 'array' or jsonb_typeof(payload->'excludes') is distinct from 'array' then raise exception 'INVALID_CAMPAIGN';end if;
  if not exists(select 1 from jsonb_array_elements_text(payload->'includes') x where length(btrim(x))>0) or not exists(select 1 from jsonb_array_elements_text(payload->'restrictions') x where length(btrim(x))>0) then raise exception 'INVALID_CAMPAIGN';end if;
  cond:=jsonb_build_object('includes',payload->'includes','excludes',payload->'excludes','restrictions',payload->'restrictions','requiresBooking',coalesce(payload->'requiresBooking','false'::jsonb),'lowStockThreshold',5);
  if c.id is null then insert into tazmany.campaigns(merchant_id,city_id,category_id,currency,title,summary,description,image_url,sales_start_at,sales_end_at,redemption_start_at,redemption_end_at,commission_basis_points) values(mid,city,cat,'PEN',title_text,summary_text,desc_text,img,ss,se,rs,re,1000) returning id into cid;
  else update tazmany.campaigns set city_id=city,category_id=cat,title=title_text,summary=summary_text,description=desc_text,image_url=img,sales_start_at=ss,sales_end_at=se,redemption_start_at=rs,redemption_end_at=re,status='BORRADOR' where id=cid;end if;
  delete from tazmany.campaign_branches where campaign_id=cid;insert into tazmany.campaign_branches(campaign_id,branch_id,merchant_id) select cid,x,mid from unnest(bids) x;
  delete from tazmany.campaign_options where campaign_id=cid;insert into tazmany.campaign_options(campaign_id,name,regular_minor,public_minor,club_minor,stock_total,max_per_customer) values(cid,'Opción principal',reg,pub,club,stock,maxqty);
  select coalesce(max(version_number),0)+1 into vnum from tazmany.campaign_versions where campaign_id=cid;
  insert into tazmany.campaign_versions(campaign_id,version_number,snapshot,status) values(cid,vnum,jsonb_build_object('offer',payload,'conditions',cond),'DRAFT');
  ns:='BORRADOR';
 elsif action='submit' then
  if c.id is null or c.status<>'BORRADOR' or c.sales_end_at<=now() then raise exception 'INVALID_CAMPAIGN_STATE';end if;
  select id into vid from tazmany.campaign_versions where campaign_id=cid and status='DRAFT' order by version_number desc limit 1;
  if vid is null then raise exception 'INVALID_CAMPAIGN_STATE';end if;
  update tazmany.campaign_versions set status='SUBMITTED' where id=vid;ns:='ENVIADA_A_REVISION';update tazmany.campaigns set status=ns where id=cid;
 elsif action='state' then
  dec:=payload->>'decision';if c.id is null then raise exception 'INVALID_CAMPAIGN_STATE';end if;
  if dec='PAUSE' and c.status in ('ACTIVA','PROGRAMADA') then ns:='PAUSADA';update tazmany.campaigns set status=ns,pause_source='MERCHANT' where id=cid;
  elsif dec='RESUME' and c.status='PAUSADA' and c.pause_source='MERCHANT' and c.sales_end_at>now() and exists(select 1 from tazmany.campaign_versions where id=c.published_version_id and campaign_id=cid and status='APPROVED') then ns:=case when c.sales_start_at>now() then 'PROGRAMADA' else 'ACTIVA' end;update tazmany.campaigns set status=ns,pause_source=null where id=cid;
  elsif dec='ARCHIVE' and c.status in ('BORRADOR','CAMBIOS_SOLICITADOS','RECHAZADA','ACTIVA','PROGRAMADA','PAUSADA','AGOTADA','FINALIZADA') then ns:='ARCHIVADA';update tazmany.campaigns set status=ns where id=cid;
  else raise exception 'INVALID_CAMPAIGN_STATE';end if;
 else raise exception 'ACTION_NOT_AVAILABLE';end if;
 insert into tazmany.audit_log(actor_id,action,entity_type,entity_id,metadata) values(u,'CAMPAIGN_'||upper(action),'CAMPAIGN',cid::text,jsonb_build_object('status',ns));
 return jsonb_build_object('id',cid,'status',ns);
end $$;
revoke all on function tazmany.campaign_ops(text,jsonb) from public,anon,authenticated;
grant execute on function tazmany.campaign_ops(text,jsonb) to authenticated;
create function public.tazmany_campaign_ops(action text,payload jsonb default '{}'::jsonb) returns jsonb language sql security invoker set search_path='' as $$select tazmany.campaign_ops(action,payload)$$;
revoke all on function public.tazmany_campaign_ops(text,jsonb) from public,anon,authenticated;
grant execute on function public.tazmany_campaign_ops(text,jsonb) to authenticated;
commit;
