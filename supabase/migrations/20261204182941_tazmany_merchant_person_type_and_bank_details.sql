begin;
alter table tazmany.merchant_details add column person_type text not null default 'JURIDICA' check(person_type in ('NATURAL','JURIDICA')),add column representative_email text not null default '',add column representative_phone text not null default '',add column representative_mobile text not null default '';
create table tazmany.merchant_bank_details(merchant_id uuid primary key references tazmany.merchants,bank_name text not null,currency text not null references tazmany.currencies,holder_name text not null,account_number text not null,cci text not null,verified boolean not null default false,check(account_number ~ '^[0-9]{6,30}$' and cci ~ '^[0-9]{20}$'));
alter table tazmany.merchant_bank_details enable row level security;
revoke all on tazmany.merchant_bank_details from public,anon,authenticated;
grant select,insert,update,delete on tazmany.merchant_bank_details to service_role;
create function tazmany.merchant_documents_complete(mid uuid) returns boolean language sql stable set search_path='' as $$
select coalesce((select exists(select 1 from tazmany.merchant_documents z where z.merchant_id=mid and z.document_type='RUC_FILE' and z.review_status in ('PENDING','NEEDS_REVIEW')) and
(case when d.person_type='JURIDICA' then exists(select 1 from tazmany.merchant_documents z where z.merchant_id=mid and z.document_type='INCORPORATION' and z.review_status in ('PENDING','NEEDS_REVIEW')) else exists(select 1 from tazmany.merchant_documents z where z.merchant_id=mid and z.document_type='ID_FRONT' and z.review_status in ('PENDING','NEEDS_REVIEW')) and exists(select 1 from tazmany.merchant_documents z where z.merchant_id=mid and z.document_type='ID_BACK' and z.review_status in ('PENDING','NEEDS_REVIEW')) end)
from tazmany.merchant_details d where d.merchant_id=mid),false)$$;
revoke all on function tazmany.merchant_documents_complete(uuid) from public,anon,authenticated;
CREATE OR REPLACE FUNCTION tazmany.merchant_ops(action text, payload jsonb DEFAULT '{}'::jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
#variable_conflict use_column
declare u uuid:=tazmany.require_user(); m tazmany.merchants%rowtype; md tazmany.merchant_details%rowtype; b tazmany.branches%rowtype; w jsonb; x jsonb; docs jsonb; mid uuid; doc_type text; path text; fn text; reason text; decision text; prev text; next_status text; reviewer boolean; person_kind text; rep_email text; rep_phone text; rep_mobile text; bank jsonb; bn text; ba text; di text; rn text; rt text; rd text; fa text; ca text;
begin
 if jsonb_typeof(payload)<>'object' or octet_length(payload::text)>24000 then raise exception 'INVALID_PAYLOAD';end if;
 reviewer:=exists(select 1 from tazmany.admin_roles where user_id=u and role in ('SUPERADMIN','ADMIN','KYC_REVIEWER'));
 perform pg_advisory_xact_lock(hashtextextended(u::text,0));
 if action in ('admin_dashboard','review_merchant') then
  if not reviewer then raise exception 'FORBIDDEN' using errcode='42501';end if;
  if action='admin_dashboard' then
   return jsonb_build_object('summary',jsonb_build_object('merchantsPending',(select count(*) from tazmany.merchants where onboarding_status='PENDIENTE_VERIFICACION'),'merchantsObserved',(select count(*) from tazmany.merchants where onboarding_status='OBSERVADO'),'campaignsPending',(select count(*) from tazmany.campaigns where status='ENVIADA_A_REVISION'),'campaignsChangesRequested',(select count(*) from tazmany.campaigns where status='CAMBIOS_SOLICITADOS')),
   'merchants',coalesce((select jsonb_agg(jsonb_build_object('id',m.id,'tradeName',m.trade_name,'legalName',m.legal_name,'status',m.onboarding_status,'personType',d.person_type,'representativeEmail',d.representative_email,'representativePhone',d.representative_phone,'representativeMobile',d.representative_mobile,'bankAccount',(select jsonb_build_object('bankName',bd.bank_name,'holderName',bd.holder_name,'currency',bd.currency,'cciMasked','••••'||right(bd.cci,4),'verified',bd.verified) from tazmany.merchant_bank_details bd where bd.merchant_id=m.id),'businessMode',d.business_mode,'rucMasked',d.ruc,'commercialEmail',d.commercial_email,'commercialPhone',d.commercial_phone,'representativeName',d.representative_name,'representativeDocumentType',d.representative_document_type,'representativeDocumentNumber',d.representative_document_number,'fiscalAddress',d.fiscal_address,'commercialAddress',d.commercial_address,'cityId',m.city_id,'branches',coalesce((select jsonb_agg(jsonb_build_object('name',b.name,'address',b.address)) from tazmany.branches b where b.merchant_id=m.id and b.enabled),'[]'::jsonb),'documents',coalesce((select jsonb_agg(jsonb_build_object('id',z.id,'fileName',z.file_name,'documentType',z.document_type,'path',z.storage_path,'reviewStatus',z.review_status) order by z.created_at desc) from tazmany.merchant_documents z where z.merchant_id=m.id),'[]'::jsonb)) order by m.created_at) from tazmany.merchants m join tazmany.merchant_details d on d.merchant_id=m.id where m.onboarding_status='PENDIENTE_VERIFICACION'),'[]'::jsonb),'campaigns','[]'::jsonb,
   'directory',coalesce((select jsonb_agg(jsonb_build_object('name',q.trade_name,'status',q.onboarding_status,'city',q.city_id)) from (select * from tazmany.merchants order by created_at desc limit 100)q),'[]'::jsonb));
  end if;
  mid:=(payload->>'id')::uuid;decision:=payload->>'decision';reason:=btrim(coalesce(payload->>'reason',''));
  select * into m from tazmany.merchants where id=mid for update;
  if m.id is null or m.onboarding_status<>'PENDIENTE_VERIFICACION' then raise exception 'INVALID_MERCHANT_STATE';end if;
  if exists(select 1 from tazmany.merchant_members where merchant_id=mid and user_id=u and enabled) then raise exception 'SELF_REVIEW_FORBIDDEN';end if;
  if decision='APPROVE' then
   if payload->'confirmed' is distinct from 'true'::jsonb then raise exception 'REVIEW_CONFIRMATION_REQUIRED';end if;
   if not tazmany.merchant_documents_complete(mid) then raise exception 'DOCUMENTS_REQUIRED';end if;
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
  person_kind:=coalesce(payload->>'personType','JURIDICA');
 if person_kind not in ('NATURAL','JURIDICA') then raise exception 'INVALID_PERSON_TYPE';end if;
 if m.id is not null and exists(select 1 from tazmany.merchant_details d where d.merchant_id=m.id and d.person_type<>person_kind) and exists(select 1 from tazmany.merchant_documents z where z.merchant_id=m.id) then raise exception 'PERSON_TYPE_LOCKED';end if;
 if person_kind='NATURAL' then payload:=payload||jsonb_build_object('legalName',payload->>'representativeName','representativeEmail',payload->>'commercialEmail','representativeMobile',payload->>'commercialPhone','representativePhone','');end if;
 w:=tazmany.tazmany_account('save_merchant',payload||jsonb_build_object('submit',false));
  mid:=(w->>'id')::uuid;select * into m from tazmany.merchants where id=mid for update;
  rn:=btrim(coalesce(payload->>'representativeName',''));rt:=coalesce(payload->>'representativeDocumentType','');rd:=btrim(coalesce(payload->>'representativeDocumentNumber',''));fa:=btrim(coalesce(payload->>'fiscalAddress',''));ca:=btrim(coalesce(payload->>'commercialAddress',''));
  if length(rn)>160 or length(rd)>20 or length(fa)>300 or length(ca)>300 or rt not in ('','DNI','CE','PASSPORT') then raise exception 'INVALID_REPRESENTATIVE';end if;
  rep_email:=lower(btrim(coalesce(payload->>'representativeEmail','')));rep_phone:=btrim(coalesce(payload->>'representativePhone',''));rep_mobile:=btrim(coalesce(payload->>'representativeMobile',''));
 if length(rep_email)>254 or (rep_email<>'' and rep_email !~ '^[^[:space:]@]+@[^[:space:]@]+\.[^[:space:]@]+$') or length(rep_phone)>30 or length(rep_mobile)>30 then raise exception 'INVALID_REPRESENTATIVE';end if;
 update tazmany.merchant_details set person_type=person_kind,representative_name=rn,representative_document_type=rt,representative_document_number=rd,fiscal_address=fa,commercial_address=ca,representative_email=rep_email,representative_phone=rep_phone,representative_mobile=rep_mobile where merchant_id=mid;
 bank:=payload->'bankAccount';
 if bank is not null and nullif(btrim(coalesce(bank->>'accountNumber','')),'') is not null then
 if coalesce(bank->>'bankName','') not in ('BCP','BBVA','Interbank','Scotiabank','Banco de la Nación','BanBif','Banco Pichincha','Banco Falabella','Banco Ripley','Banco GNB','Mibanco','Otro') or coalesce(bank->>'currency','') not in ('PEN','USD') or coalesce(bank->>'accountNumber','') !~ '^[0-9]{6,30}$' or coalesce(bank->>'cci','') !~ '^[0-9]{20}$' or length(btrim(coalesce(bank->>'holderName',''))) not between 3 and 180 then raise exception 'INVALID_BANK';end if;
 insert into tazmany.merchant_bank_details(merchant_id,bank_name,currency,holder_name,account_number,cci) values(mid,bank->>'bankName',bank->>'currency',btrim(bank->>'holderName'),bank->>'accountNumber',bank->>'cci') on conflict(merchant_id) do update set bank_name=excluded.bank_name,currency=excluded.currency,holder_name=excluded.holder_name,account_number=excluded.account_number,cci=excluded.cci,verified=false;
 elsif bank is not null and nullif(btrim(coalesce(bank->>'cci','')),'') is not null then raise exception 'INVALID_BANK';end if;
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
   if md.ruc is null or length(rn)<3 or rt='' or length(rd)<5 or (rt='DNI' and rd !~ '^[0-9]{8}$') or length(fa)<5 or rep_email='' or length(rep_mobile)<7 or not exists(select 1 from tazmany.merchant_bank_details bd where bd.merchant_id=mid) or (md.business_mode<>'DIGITAL' and not exists(select 1 from tazmany.branches where merchant_id=mid and enabled and city_id=m.city_id and district_id is not null)) then raise exception 'INCOMPLETE_EXPEDIENT';end if;
   if not tazmany.merchant_documents_complete(mid) then raise exception 'DOCUMENTS_REQUIRED';end if;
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
  if not exists(select 1 from tazmany.merchant_details d where d.merchant_id=m.id and (doc_type in ('RUC_FILE','MUNICIPAL_LICENSE') or (d.person_type='NATURAL' and doc_type in ('ID_FRONT','ID_BACK')) or (d.person_type='JURIDICA' and doc_type='INCORPORATION'))) or doc_type is null or length(fn) not between 1 and 200 or split_part(path,'/',1)<>m.id::text or not tazmany.merchant_doc_access(path,true) or not exists(select 1 from storage.objects o where o.bucket_id='merchant-documents' and o.name=path and o.owner_id=u::text) then raise exception 'INVALID_DOCUMENT';end if;
  insert into tazmany.merchant_documents(merchant_id,document_type,storage_path,file_name) values(m.id,doc_type,path,fn) on conflict(storage_path) do nothing;
  return jsonb_build_object('saved',true);
 elsif action='workspace' then
  w:=tazmany.tazmany_account('merchant','{}'::jsonb);
  if m.id is null then return w;end if;
  select * into md from tazmany.merchant_details where merchant_id=m.id;
  return w||jsonb_build_object('merchant',(w->'merchant')||jsonb_build_object('personType',md.person_type,'representativeEmail',md.representative_email,'representativePhone',md.representative_phone,'representativeMobile',md.representative_mobile,'ruc',md.ruc,'representativeName',md.representative_name,'representativeDocumentType',md.representative_document_type,'representativeDocumentNumber',md.representative_document_number,'fiscalAddress',md.fiscal_address,'commercialAddress',md.commercial_address,'reviewNotes',coalesce((select ev.reason from tazmany.merchant_review_events ev where ev.merchant_id=m.id order by ev.created_at desc limit 1),'')),
   'bankAccount',(select jsonb_build_object('bankName',bd.bank_name,'currency',bd.currency,'holderName',bd.holder_name,'accountMasked','••••'||right(bd.account_number,4),'cciMasked','••••'||right(bd.cci,4),'verified',bd.verified) from tazmany.merchant_bank_details bd where bd.merchant_id=m.id),'branches',coalesce((select jsonb_agg(jsonb_build_object('id',id,'name',name,'cityId',city_id,'districtId',district_id,'address',address)) from tazmany.branches where merchant_id=m.id and enabled),'[]'::jsonb),
   'documents',coalesce((select jsonb_agg(jsonb_build_object('id',id,'fileName',file_name,'documentType',document_type,'path',storage_path,'reviewStatus',review_status) order by created_at desc) from tazmany.merchant_documents where merchant_id=m.id),'[]'::jsonb));
 elsif action='dashboard' then
  if m.id is null or m.onboarding_status not in ('APROBADO','ACTIVO') then raise exception 'MERCHANT_NOT_APPROVED';end if;
  return jsonb_build_object('merchant',jsonb_build_object('name',m.trade_name,'initials',upper(left(m.trade_name,2))),'summary',jsonb_build_object('salesTodayCents',0,'salesTotalCents',0,'redemptionsToday',0,'activeCoupons',0,'nextPayoutCents',0,'soldCoupons',0,'redeemedCoupons',0,'expiredCoupons',0),'weeklySales',jsonb_build_array(0,0,0,0,0,0,0),'weeklySalesUnit','CENTS','recentRedemptions','[]'::jsonb,'campaigns','[]'::jsonb);
 else raise exception 'ACTION_NOT_AVAILABLE';end if;
end $function$
;
commit;
