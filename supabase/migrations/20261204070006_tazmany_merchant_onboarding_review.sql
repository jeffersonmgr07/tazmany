begin;
alter table tazmany.merchant_details add column representative_name text not null default '', add column representative_document_type text not null default '', add column representative_document_number text not null default '', add column fiscal_address text not null default '', add column commercial_address text not null default '';
alter table tazmany.merchant_documents add column file_name text not null default 'Documento';
-- Private storage path: merchant UUID / random UUID. No overwrite or public URLs.
create function tazmany.merchant_doc_access(path text, writing boolean) returns boolean language plpgsql stable security definer set search_path='' as $$
declare u uuid; m uuid;
begin
 if path !~ '^[0-9a-f-]{36}/[0-9a-f-]{36}\.(pdf|png|jpg)$' then return false;end if;
 u:=tazmany.require_user();m:=split_part(path,'/',1)::uuid;
 if not writing and exists(select 1 from tazmany.admin_roles where user_id=u and role in ('SUPERADMIN','ADMIN','KYC_REVIEWER')) then return true;end if;
 return exists(select 1 from tazmany.merchant_members mm join tazmany.merchants b on b.id=mm.merchant_id where mm.user_id=u and mm.merchant_id=m and mm.enabled and mm.role='MERCHANT_OWNER' and (not writing or b.onboarding_status in ('BORRADOR','OBSERVADO')));
exception when insufficient_privilege or invalid_text_representation then return false;
end $$;
revoke all on function tazmany.merchant_doc_access(text,boolean) from public,anon,authenticated;
grant execute on function tazmany.merchant_doc_access(text,boolean) to authenticated;
create policy tazmany_merchant_document_insert on storage.objects for insert to authenticated with check(bucket_id='merchant-documents' and owner_id=auth.uid()::text and tazmany.merchant_doc_access(name,true));
create policy tazmany_merchant_document_read on storage.objects for select to authenticated using(bucket_id='merchant-documents' and tazmany.merchant_doc_access(name,false));
create function tazmany.merchant_ops(action text,payload jsonb default '{}'::jsonb) returns jsonb
language plpgsql security definer set search_path='' as $$
declare u uuid:=tazmany.require_user(); m tazmany.merchants%rowtype; md tazmany.merchant_details%rowtype; b tazmany.branches%rowtype; w jsonb; x jsonb; docs jsonb; mid uuid; doc_type text; path text; fn text; reason text; decision text; prev text; next_status text; reviewer boolean; bn text; ba text; di text; rn text; rt text; rd text; fa text; ca text;
begin
 if jsonb_typeof(payload)<>'object' or octet_length(payload::text)>24000 then raise exception 'INVALID_PAYLOAD';end if;
 reviewer:=exists(select 1 from tazmany.admin_roles where user_id=u and role in ('SUPERADMIN','ADMIN','KYC_REVIEWER'));
 perform pg_advisory_xact_lock(hashtextextended(u::text,0));
 if action in ('admin_dashboard','review_merchant') then
  if not reviewer then raise exception 'FORBIDDEN' using errcode='42501';end if;
  if action='admin_dashboard' then
   return jsonb_build_object('summary',jsonb_build_object('merchantsPending',(select count(*) from tazmany.merchants where onboarding_status='PENDIENTE_VERIFICACION'),'merchantsObserved',(select count(*) from tazmany.merchants where onboarding_status='OBSERVADO'),'campaignsPending',(select count(*) from tazmany.campaigns where status='ENVIADA_A_REVISION'),'campaignsChangesRequested',(select count(*) from tazmany.campaigns where status='CAMBIOS_SOLICITADOS')),
   'merchants',coalesce((select jsonb_agg(jsonb_build_object('id',m.id,'tradeName',m.trade_name,'legalName',m.legal_name,'status',m.onboarding_status,'businessMode',d.business_mode,'rucMasked',d.ruc,'commercialEmail',d.commercial_email,'commercialPhone',d.commercial_phone,'representativeName',d.representative_name,'representativeDocumentType',d.representative_document_type,'representativeDocumentNumber',d.representative_document_number,'fiscalAddress',d.fiscal_address,'commercialAddress',d.commercial_address,'cityId',m.city_id,'branches',coalesce((select jsonb_agg(jsonb_build_object('name',b.name,'address',b.address)) from tazmany.branches b where b.merchant_id=m.id and b.enabled),'[]'::jsonb),'documents',coalesce((select jsonb_agg(jsonb_build_object('id',z.id,'fileName',z.file_name,'documentType',z.document_type,'path',z.storage_path,'reviewStatus',z.review_status) order by z.created_at desc) from tazmany.merchant_documents z where z.merchant_id=m.id),'[]'::jsonb)) order by m.created_at) from tazmany.merchants m join tazmany.merchant_details d on d.merchant_id=m.id where m.onboarding_status='PENDIENTE_VERIFICACION'),'[]'::jsonb),'campaigns','[]'::jsonb,
   'directory',coalesce((select jsonb_agg(jsonb_build_object('name',q.trade_name,'status',q.onboarding_status,'city',q.city_id)) from (select * from tazmany.merchants order by created_at desc limit 100)q),'[]'::jsonb));
  end if;
  mid:=(payload->>'id')::uuid;decision:=payload->>'decision';reason:=btrim(coalesce(payload->>'reason',''));
  select * into m from tazmany.merchants where id=mid for update;
  if m.id is null or m.onboarding_status<>'PENDIENTE_VERIFICACION' then raise exception 'INVALID_MERCHANT_STATE';end if;
  if exists(select 1 from tazmany.merchant_members where merchant_id=mid and user_id=u and enabled) then raise exception 'SELF_REVIEW_FORBIDDEN';end if;
  if decision='APPROVE' then
   if payload->'confirmed' is distinct from 'true'::jsonb then raise exception 'REVIEW_CONFIRMATION_REQUIRED';end if;
   if not exists(select 1 from tazmany.merchant_documents where merchant_id=mid and document_type='RUC_FILE' and review_status='PENDING') or not exists(select 1 from tazmany.merchant_documents where merchant_id=mid and document_type='REPRESENTATIVE_ID' and review_status='PENDING') then raise exception 'DOCUMENTS_REQUIRED';end if;
   next_status:='APROBADO';
  elsif decision='OBSERVE' and length(reason) between 10 and 1000 then next_status:='OBSERVADO';
  else raise exception 'INVALID_REVIEW';end if;
  update tazmany.merchants set onboarding_status=next_status,reviewed_by=u,reviewed_at=now() where id=mid;
  update tazmany.merchant_documents set review_status=case when decision='APPROVE' then 'APPROVED' else 'NEEDS_REVIEW' end where merchant_id=mid and review_status='PENDING';
  insert into tazmany.merchant_review_events(merchant_id,actor_id,previous_status,new_status,reason) values(mid,u,m.onboarding_status,next_status,reason);
  insert into tazmany.audit_log(actor_id,action,entity_type,entity_id,metadata) values(u,'MERCHANT_REVIEW','MERCHANT',mid::text,jsonb_build_object('status',next_status));
  return jsonb_build_object('id',mid,'status',next_status);
 end if;
 select mm.* into m from tazmany.merchants mm join tazmany.merchant_members a on a.merchant_id=mm.id where a.user_id=u and a.enabled and a.role='MERCHANT_OWNER' order by mm.created_at limit 1;
 if action='save' then
  -- Reuse validated base registration. All writes remain in a single transaction.
  w:=tazmany.tazmany_account('save_merchant',payload||jsonb_build_object('submit',false));
  mid:=(w->>'id')::uuid;select * into m from tazmany.merchants where id=mid for update;
  rn:=btrim(coalesce(payload->>'representativeName',''));rt:=coalesce(payload->>'representativeDocumentType','');rd:=btrim(coalesce(payload->>'representativeDocumentNumber',''));fa:=btrim(coalesce(payload->>'fiscalAddress',''));ca:=btrim(coalesce(payload->>'commercialAddress',''));
  if length(rn)>160 or length(rd)>20 or length(fa)>300 or length(ca)>300 or rt not in ('','DNI','CE','PASSPORT') then raise exception 'INVALID_REPRESENTATIVE';end if;
  update tazmany.merchant_details set representative_name=rn,representative_document_type=rt,representative_document_number=rd,fiscal_address=fa,commercial_address=ca where merchant_id=mid;
  x:=payload->'branches'->0;
  if x is not null then
   bn:=btrim(coalesce(x->>'name',''));ba:=btrim(coalesce(x->>'address',''));di:=nullif(x->>'districtId','');
   if length(bn) not between 2 and 100 or length(ba) not between 5 and 300 or (di is not null and not exists(select 1 from tazmany.districts where id=di and city_id=m.city_id)) then raise exception 'INVALID_BRANCH';end if;
   select * into b from tazmany.branches where merchant_id=mid order by id limit 1;
   if b.id is null then insert into tazmany.branches(merchant_id,city_id,district_id,name,address) values(mid,m.city_id,di,bn,ba);
   else update tazmany.branches set city_id=m.city_id,district_id=di,name=bn,address=ba where id=b.id;end if;
  end if;
  if payload->'submit'='true'::jsonb then
   select * into md from tazmany.merchant_details where merchant_id=mid;
   if md.ruc is null or length(rn)<3 or rt='' or length(rd)<5 or length(fa)<5 or (md.business_mode<>'DIGITAL' and not exists(select 1 from tazmany.branches where merchant_id=mid and enabled and city_id=m.city_id)) then raise exception 'INCOMPLETE_EXPEDIENT';end if;
   if not exists(select 1 from tazmany.merchant_documents where merchant_id=mid and document_type='RUC_FILE' and review_status in ('PENDING','NEEDS_REVIEW')) or not exists(select 1 from tazmany.merchant_documents where merchant_id=mid and document_type='REPRESENTATIVE_ID' and review_status in ('PENDING','NEEDS_REVIEW')) then raise exception 'DOCUMENTS_REQUIRED';end if;
   update tazmany.merchant_documents set review_status='PENDING' where merchant_id=mid and review_status='NEEDS_REVIEW';
   update tazmany.merchants set onboarding_status='PENDIENTE_VERIFICACION' where id=mid;
   insert into tazmany.merchant_review_events(merchant_id,actor_id,previous_status,new_status) values(mid,u,m.onboarding_status,'PENDIENTE_VERIFICACION');
   return jsonb_build_object('id',mid,'status','PENDIENTE_VERIFICACION','submitted',true);
  end if;
  return w;
 elsif action='register_document' then
  if m.id is null or m.onboarding_status not in ('BORRADOR','OBSERVADO') then raise exception 'INVALID_MERCHANT_STATE';end if;
  perform 1 from tazmany.merchants where id=m.id and onboarding_status in ('BORRADOR','OBSERVADO') for update;
  if not found then raise exception 'INVALID_MERCHANT_STATE';end if;
  path:=payload->>'path';doc_type:=payload->>'documentType';fn:=btrim(coalesce(payload->>'fileName',''));
  if doc_type not in ('RUC_FILE','REPRESENTATIVE_ID','CATEGORY_LICENSE','OTHER') or doc_type is null or length(fn) not between 1 and 200 or split_part(path,'/',1)<>m.id::text or not tazmany.merchant_doc_access(path,true) or not exists(select 1 from storage.objects o where o.bucket_id='merchant-documents' and o.name=path and o.owner_id=u::text) then raise exception 'INVALID_DOCUMENT';end if;
  insert into tazmany.merchant_documents(merchant_id,document_type,storage_path,file_name) values(m.id,doc_type,path,fn) on conflict(storage_path) do nothing;
  return jsonb_build_object('saved',true);
 elsif action='workspace' then
  w:=tazmany.tazmany_account('merchant','{}'::jsonb);
  if m.id is null then return w;end if;
  select * into md from tazmany.merchant_details where merchant_id=m.id;
  return w||jsonb_build_object('merchant',(w->'merchant')||jsonb_build_object('ruc',md.ruc,'representativeName',md.representative_name,'representativeDocumentType',md.representative_document_type,'representativeDocumentNumber',md.representative_document_number,'fiscalAddress',md.fiscal_address,'commercialAddress',md.commercial_address,'reviewNotes',coalesce((select reason from tazmany.merchant_review_events where merchant_id=m.id order by created_at desc limit 1),'')),
   'branches',coalesce((select jsonb_agg(jsonb_build_object('id',id,'name',name,'cityId',city_id,'districtId',district_id,'address',address)) from tazmany.branches where merchant_id=m.id and enabled),'[]'::jsonb),
   'documents',coalesce((select jsonb_agg(jsonb_build_object('id',id,'fileName',file_name,'documentType',document_type,'path',storage_path,'reviewStatus',review_status) order by created_at desc) from tazmany.merchant_documents where merchant_id=m.id),'[]'::jsonb));
 elsif action='dashboard' then
  if m.id is null or m.onboarding_status not in ('APROBADO','ACTIVO') then raise exception 'MERCHANT_NOT_APPROVED';end if;
  return jsonb_build_object('merchant',jsonb_build_object('name',m.trade_name,'initials',upper(left(m.trade_name,2))),'summary',jsonb_build_object('salesTodayCents',0,'salesTotalCents',0,'redemptionsToday',0,'activeCoupons',0,'nextPayoutCents',0,'soldCoupons',0,'redeemedCoupons',0,'expiredCoupons',0),'weeklySales',jsonb_build_array(0,0,0,0,0,0,0),'weeklySalesUnit','CENTS','recentRedemptions','[]'::jsonb,'campaigns','[]'::jsonb);
 else raise exception 'ACTION_NOT_AVAILABLE';end if;
end $$;
revoke all on function tazmany.merchant_ops(text,jsonb) from public,anon,authenticated;
grant execute on function tazmany.merchant_ops(text,jsonb) to authenticated;
create function public.tazmany_merchant_ops(action text,payload jsonb default '{}'::jsonb) returns jsonb language sql security invoker set search_path='' as $$select tazmany.merchant_ops(action,payload)$$;
revoke all on function public.tazmany_merchant_ops(text,jsonb) from public,anon,authenticated;
grant execute on function public.tazmany_merchant_ops(text,jsonb) to authenticated;
commit;
