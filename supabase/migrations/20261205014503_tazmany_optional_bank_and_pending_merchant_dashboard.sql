begin;
CREATE OR REPLACE FUNCTION tazmany.merchant_ops(action text, payload jsonb DEFAULT '{}'::jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
#variable_conflict use_column
declare u uuid:=tazmany.require_user(); m tazmany.merchants%rowtype; md tazmany.merchant_details%rowtype; b tazmany.branches%rowtype; w jsonb; x jsonb; docs jsonb; mid uuid; doc_type text; path text; fn text; reason text; decision text; prev text; next_status text; reviewer boolean; person_kind text; admin_first text; admin_last text; admin_email text; admin_mobile text; same_admin boolean; verified_email text; first_name_value text; last_name_value text; location_district text; rep_email text; rep_phone text; rep_mobile text; bank jsonb; bn text; ba text; di text; rn text; rt text; rd text; fa text; ca text;
begin
 if jsonb_typeof(payload)<>'object' or octet_length(payload::text)>24000 then raise exception 'INVALID_PAYLOAD';end if;
 reviewer:=exists(select 1 from tazmany.admin_roles where user_id=u and role in ('SUPERADMIN','ADMIN','KYC_REVIEWER'));
 perform pg_advisory_xact_lock(hashtextextended(u::text,0));
 if action in ('admin_dashboard','review_merchant') then
  if not reviewer then raise exception 'FORBIDDEN' using errcode='42501';end if;
  if action='admin_dashboard' then
   return jsonb_build_object('summary',jsonb_build_object('merchantsPending',(select count(*) from tazmany.merchants where onboarding_status='PENDIENTE_VERIFICACION'),'merchantsObserved',(select count(*) from tazmany.merchants where onboarding_status='OBSERVADO'),'campaignsPending',(select count(*) from tazmany.campaigns where status='ENVIADA_A_REVISION'),'campaignsChangesRequested',(select count(*) from tazmany.campaigns where status='CAMBIOS_SOLICITADOS')),
   'merchants',coalesce((select jsonb_agg(jsonb_build_object('id',m.id,'tradeName',m.trade_name,'legalName',m.legal_name,'status',m.onboarding_status,'administrator',(select jsonb_build_object('firstName',ac.first_name,'lastName',ac.last_name,'email',ac.email,'mobile',ac.mobile,'sameAsRepresentative',ac.same_as_representative) from tazmany.merchant_account_contacts ac where ac.merchant_id=m.id),'personType',d.person_type,'representativeFirstName',d.representative_first_name,'representativeLastName',d.representative_last_name,'districtId',d.registration_district_id,'representativeEmail',d.representative_email,'representativePhone',d.representative_phone,'representativeMobile',d.representative_mobile,'bankAccount',(select jsonb_build_object('bankName',bd.bank_name,'holderName',bd.holder_name,'currency',bd.currency,'cciMasked','••••'||right(bd.cci,4),'verified',bd.verified) from tazmany.merchant_bank_details bd where bd.merchant_id=m.id),'businessMode',d.business_mode,'rucMasked',d.ruc,'commercialEmail',d.commercial_email,'commercialPhone',d.commercial_phone,'representativeName',d.representative_name,'representativeDocumentType',d.representative_document_type,'representativeDocumentNumber',d.representative_document_number,'fiscalAddress',d.fiscal_address,'commercialAddress',d.commercial_address,'cityId',m.city_id,'branches',coalesce((select jsonb_agg(jsonb_build_object('name',b.name,'address',b.address)) from tazmany.branches b where b.merchant_id=m.id and b.enabled),'[]'::jsonb),'documents',coalesce((select jsonb_agg(jsonb_build_object('id',z.id,'fileName',z.file_name,'documentType',z.document_type,'path',z.storage_path,'reviewStatus',z.review_status) order by z.created_at desc) from tazmany.merchant_documents z where z.merchant_id=m.id),'[]'::jsonb)) order by m.created_at) from tazmany.merchants m join tazmany.merchant_details d on d.merchant_id=m.id where m.onboarding_status='PENDIENTE_VERIFICACION'),'[]'::jsonb),'campaigns','[]'::jsonb,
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
 first_name_value:=btrim(coalesce(payload->>'representativeFirstName',''));last_name_value:=btrim(coalesce(payload->>'representativeLastName',''));location_district:=nullif(payload->>'districtId','');
 if length(first_name_value)>80 or length(last_name_value)>80 or (location_district is not null and not exists(select 1 from tazmany.districts d where d.id=location_district and d.city_id=payload->>'cityId')) then raise exception 'INVALID_BRANCH';end if;
 if first_name_value<>'' or last_name_value<>'' then payload:=payload||jsonb_build_object('representativeName',btrim(first_name_value||' '||last_name_value));end if;
 if person_kind='NATURAL' then payload:=payload||jsonb_build_object('legalName',payload->>'representativeName','representativeEmail',payload->>'commercialEmail','representativeMobile',payload->>'commercialPhone','representativePhone','');end if;
 same_admin:=coalesce(payload->'sameAdministrator','true'::jsonb)='true'::jsonb;
 select lower(email) into verified_email from auth.users where id=u;
 admin_first:=btrim(coalesce(case when same_admin then first_name_value else payload->>'administratorFirstName' end,''));
 admin_last:=btrim(coalesce(case when same_admin then last_name_value else payload->>'administratorLastName' end,''));
 admin_email:=lower(btrim(coalesce(case when same_admin then payload->>'representativeEmail' else payload->>'administratorEmail' end,'')));
 admin_mobile:=btrim(coalesce(case when same_admin then payload->>'representativeMobile' else payload->>'administratorMobile' end,''));
 if admin_email<>verified_email or admin_email='' then raise exception 'ADMIN_EMAIL_MISMATCH' using errcode='42501';end if;
 if length(admin_first) not between 2 and 80 or length(admin_last) not between 2 and 80 or length(admin_mobile) not between 7 and 30 or admin_mobile !~ '^[+0-9 ()-]+$' then raise exception 'INVALID_MERCHANT_ADMIN';end if;
 if payload->'acceptMerchantAccess' is distinct from 'true'::jsonb and not exists(select 1 from tazmany.merchant_account_contacts ac where ac.user_id=u and ac.merchant_id=m.id) then raise exception 'MERCHANT_ACCESS_ACCEPTANCE_REQUIRED';end if;
 w:=tazmany.tazmany_account('save_merchant',payload||jsonb_build_object('submit',false));
  mid:=(w->>'id')::uuid;select * into m from tazmany.merchants where id=mid for update;
 insert into tazmany.merchant_account_contacts(merchant_id,user_id,first_name,last_name,email,mobile,same_as_representative) values(mid,u,admin_first,admin_last,admin_email,admin_mobile,same_admin) on conflict(merchant_id) do update set first_name=excluded.first_name,last_name=excluded.last_name,mobile=excluded.mobile,same_as_representative=excluded.same_as_representative where tazmany.merchant_account_contacts.user_id=u and tazmany.merchant_account_contacts.email=excluded.email;
 if not found then raise exception 'ADMIN_EMAIL_MISMATCH';end if;
  rn:=btrim(coalesce(payload->>'representativeName',''));rt:=coalesce(payload->>'representativeDocumentType','');rd:=btrim(coalesce(payload->>'representativeDocumentNumber',''));fa:=btrim(coalesce(payload->>'fiscalAddress',''));ca:=btrim(coalesce(payload->>'commercialAddress',''));
  if length(rn)>160 or length(rd)>20 or length(fa)>300 or length(ca)>300 or rt not in ('','DNI','CE','PASSPORT') then raise exception 'INVALID_REPRESENTATIVE';end if;
  rep_email:=lower(btrim(coalesce(payload->>'representativeEmail','')));rep_phone:=btrim(coalesce(payload->>'representativePhone',''));rep_mobile:=btrim(coalesce(payload->>'representativeMobile',''));
 if length(rep_email)>254 or (rep_email<>'' and rep_email !~ '^[^[:space:]@]+@[^[:space:]@]+\.[^[:space:]@]+$') or length(rep_phone)>30 or length(rep_mobile)>30 then raise exception 'INVALID_REPRESENTATIVE';end if;
 update tazmany.merchant_details set person_type=person_kind,representative_first_name=first_name_value,representative_last_name=last_name_value,registration_district_id=location_district,representative_name=rn,representative_document_type=rt,representative_document_number=rd,fiscal_address=fa,commercial_address=ca,representative_email=rep_email,representative_phone=rep_phone,representative_mobile=rep_mobile where merchant_id=mid;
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
   if md.ruc is null or location_district is null or length(first_name_value)<2 or length(last_name_value)<2 or length(rn)<3 or rt='' or length(rd)<5 or (rt='DNI' and rd !~ '^[0-9]{8}$') or length(fa)<5 or rep_email='' or length(rep_mobile)<7 or (md.business_mode<>'DIGITAL' and not exists(select 1 from tazmany.branches where merchant_id=mid and enabled and city_id=m.city_id and district_id is not null)) then raise exception 'INCOMPLETE_EXPEDIENT';end if;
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
  if not exists(select 1 from tazmany.merchant_details d where d.merchant_id=m.id and (doc_type in ('RUC_FILE','MUNICIPAL_LICENSE') or (d.person_type='NATURAL' and doc_type='ID_FRONT') or (d.person_type='JURIDICA' and doc_type='INCORPORATION'))) or doc_type is null or length(fn) not between 1 and 200 or split_part(path,'/',1)<>m.id::text or not tazmany.merchant_doc_access(path,true) or not exists(select 1 from storage.objects o where o.bucket_id='merchant-documents' and o.name=path and o.owner_id=u::text) then raise exception 'INVALID_DOCUMENT';end if;
  insert into tazmany.merchant_documents(merchant_id,document_type,storage_path,file_name) values(m.id,doc_type,path,fn) on conflict(storage_path) do nothing;
  return jsonb_build_object('saved',true);
 elsif action='workspace' then
  w:=tazmany.tazmany_account('merchant','{}'::jsonb);
  if m.id is null then return w;end if;
  select * into md from tazmany.merchant_details where merchant_id=m.id;
  return w||jsonb_build_object('merchant',(w->'merchant')||jsonb_build_object('personType',md.person_type,'representativeFirstName',md.representative_first_name,'representativeLastName',md.representative_last_name,'districtId',md.registration_district_id,'representativeEmail',md.representative_email,'representativePhone',md.representative_phone,'representativeMobile',md.representative_mobile,'ruc',md.ruc,'representativeName',md.representative_name,'representativeDocumentType',md.representative_document_type,'representativeDocumentNumber',md.representative_document_number,'fiscalAddress',md.fiscal_address,'commercialAddress',md.commercial_address,'reviewNotes',coalesce((select ev.reason from tazmany.merchant_review_events ev where ev.merchant_id=m.id order by ev.created_at desc limit 1),'')),
   'administrator',(select jsonb_build_object('firstName',ac.first_name,'lastName',ac.last_name,'email',ac.email,'mobile',ac.mobile,'sameAsRepresentative',ac.same_as_representative) from tazmany.merchant_account_contacts ac where ac.merchant_id=m.id and ac.user_id=u),'bankAccount',(select jsonb_build_object('bankName',bd.bank_name,'currency',bd.currency,'holderName',bd.holder_name,'accountMasked','••••'||right(bd.account_number,4),'cciMasked','••••'||right(bd.cci,4),'verified',bd.verified) from tazmany.merchant_bank_details bd where bd.merchant_id=m.id),'branches',coalesce((select jsonb_agg(jsonb_build_object('id',id,'name',name,'cityId',city_id,'districtId',district_id,'address',address)) from tazmany.branches where merchant_id=m.id and enabled),'[]'::jsonb),
   'missingDocuments',to_jsonb(tazmany.merchant_missing_documents(m.id)),'documents',coalesce((select jsonb_agg(jsonb_build_object('id',z.id,'fileName',z.file_name,'documentType',z.document_type,'path',z.storage_path,'reviewStatus',z.review_status,'stored',exists(select 1 from storage.objects o where o.bucket_id='merchant-documents' and o.name=z.storage_path)) order by z.created_at desc) from tazmany.merchant_documents z where z.merchant_id=m.id),'[]'::jsonb));
 elsif action='save_bank' then
  if m.id is null or m.onboarding_status not in ('BORRADOR','PENDIENTE_VERIFICACION','OBSERVADO','APROBADO','ACTIVO') then raise exception 'INVALID_MERCHANT_STATE';end if;
  select * into m from tazmany.merchants where id=m.id for update;
  bank:=payload->'bankAccount';
  if bank is null or coalesce(bank->>'bankName','') not in ('BCP','BBVA','Interbank','Scotiabank','Banco de la Nación','BanBif','Banco Pichincha','Banco Falabella','Banco Ripley','Banco GNB','Mibanco','Otro') or coalesce(bank->>'currency','') not in ('PEN','USD') or coalesce(bank->>'accountNumber','') !~ '^[0-9]{6,30}$' or coalesce(bank->>'cci','') !~ '^[0-9]{20}$' or length(btrim(coalesce(bank->>'holderName',''))) not between 3 and 180 then raise exception 'INVALID_BANK';end if;
  insert into tazmany.merchant_bank_details(merchant_id,bank_name,currency,holder_name,account_number,cci) values(m.id,bank->>'bankName',bank->>'currency',btrim(bank->>'holderName'),bank->>'accountNumber',bank->>'cci') on conflict(merchant_id) do update set bank_name=excluded.bank_name,currency=excluded.currency,holder_name=excluded.holder_name,account_number=excluded.account_number,cci=excluded.cci,verified=false;
  insert into tazmany.audit_log(actor_id,action,entity_type,entity_id,metadata) values(u,'MERCHANT_BANK_UPDATE','MERCHANT',m.id::text,'{}'::jsonb);
  return jsonb_build_object('saved',true);
 elsif action='dashboard' then
  if m.id is null or m.onboarding_status not in ('PENDIENTE_VERIFICACION','OBSERVADO','APROBADO','ACTIVO') then raise exception 'MERCHANT_NOT_APPROVED';end if;
  return jsonb_build_object('merchant',jsonb_build_object('name',m.trade_name,'initials',upper(left(m.trade_name,2))),'summary',jsonb_build_object('salesTodayCents',0,'salesTotalCents',0,'redemptionsToday',0,'activeCoupons',0,'nextPayoutCents',0,'soldCoupons',0,'redeemedCoupons',0,'expiredCoupons',0),'weeklySales',jsonb_build_array(0,0,0,0,0,0,0),'weeklySalesUnit','CENTS','recentRedemptions','[]'::jsonb,'campaigns','[]'::jsonb);
 else raise exception 'ACTION_NOT_AVAILABLE';end if;
end $function$
;
CREATE OR REPLACE FUNCTION tazmany.campaign_ops(action text, payload jsonb DEFAULT '{}'::jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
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
  if payload->>'decision'='APPROVE' and not exists(select 1 from tazmany.merchants where id=c.merchant_id and onboarding_status in ('APROBADO','ACTIVO')) then raise exception 'MERCHANT_NOT_APPROVED';end if;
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
 select m.id,d.business_mode into mid,owner_mode from tazmany.merchants m join tazmany.merchant_members a on a.merchant_id=m.id join tazmany.merchant_details d on d.merchant_id=m.id where a.user_id=u and a.enabled and a.role='MERCHANT_OWNER' and m.onboarding_status in ('PENDIENTE_VERIFICACION','OBSERVADO','APROBADO','ACTIVO') order by m.created_at limit 1;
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
  elsif dec='RESUME' and exists(select 1 from tazmany.merchants where id=mid and onboarding_status in ('APROBADO','ACTIVO')) and c.status='PAUSADA' and c.pause_source='MERCHANT' and c.sales_end_at>now() and exists(select 1 from tazmany.campaign_versions where id=c.published_version_id and campaign_id=cid and status='APPROVED') then ns:=case when c.sales_start_at>now() then 'PROGRAMADA' else 'ACTIVA' end;update tazmany.campaigns set status=ns,pause_source=null where id=cid;
  elsif dec='ARCHIVE' and c.status in ('BORRADOR','CAMBIOS_SOLICITADOS','RECHAZADA','ACTIVA','PROGRAMADA','PAUSADA','AGOTADA','FINALIZADA') then ns:='ARCHIVADA';update tazmany.campaigns set status=ns where id=cid;
  else raise exception 'INVALID_CAMPAIGN_STATE';end if;
 else raise exception 'ACTION_NOT_AVAILABLE';end if;
 insert into tazmany.audit_log(actor_id,action,entity_type,entity_id,metadata) values(u,'CAMPAIGN_'||upper(action),'CAMPAIGN',cid::text,jsonb_build_object('status',ns));
 return jsonb_build_object('id',cid,'status',ns);
end $function$
;
CREATE OR REPLACE FUNCTION tazmany.campaign_view(cid uuid)
 RETURNS jsonb
 LANGUAGE sql
 STABLE
 SET search_path TO ''
AS $function$
 select jsonb_build_object('id',c.id,'title',c.title,'summary',c.summary,'description',c.description,'categoryId',c.category_id,'cityId',c.city_id,'imageUrl',c.image_url,'status',c.status,'pauseSource',c.pause_source,'merchantName',m.trade_name,'merchantStatus',m.onboarding_status,'normalPriceCents',o.regular_minor,'offerPriceCents',o.public_minor,'clubPriceCents',o.club_minor,'inventoryTotal',o.stock_total,'inventory',o.stock_total,'sold',o.stock_sold,'revenueCents',0,'maxPerCustomer',o.max_per_customer,'salesStartAt',c.sales_start_at,'salesEndAt',c.sales_end_at,'redemptionStartAt',c.redemption_start_at,'redemptionEndAt',c.redemption_end_at,'branchIds',coalesce((select jsonb_agg(b.branch_id) from tazmany.campaign_branches b where b.campaign_id=c.id),'[]'::jsonb)) || coalesce(v.snapshot->'conditions','{}'::jsonb)
 from tazmany.campaigns c join tazmany.merchants m on m.id=c.merchant_id join tazmany.campaign_options o on o.campaign_id=c.id and o.enabled join lateral(select snapshot from tazmany.campaign_versions where campaign_id=c.id order by version_number desc limit 1)v on true where c.id=cid limit 1
$function$
;
CREATE OR REPLACE FUNCTION tazmany.test_coupon_ops(action text, payload jsonb DEFAULT '{}'::jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare u uuid:=tazmany.require_user(); cp tazmany.coupons%rowtype; oi tazmany.order_items%rowtype; ord tazmany.orders%rowtype; mid uuid; bid uuid; code text; rid uuid; from_day date; to_day date; out_data jsonb;
begin
 if jsonb_typeof(payload)<>'object' or octet_length(payload::text)>3000 then raise exception 'INVALID_PAYLOAD';end if;
 if action='customer' then
 if exists(select 1 from tazmany.merchant_members mm where mm.user_id=u and mm.enabled) and not exists(select 1 from tazmany.admin_roles ar where ar.user_id=u and ar.role='SUPERADMIN') then raise exception 'PORTAL_FORBIDDEN' using errcode='42501';end if;
  return jsonb_build_object(
   'coupons',coalesce((select jsonb_agg(jsonb_build_object('id',q.id,'code',case when q.status='AVAILABLE' and q.order_status='PAID' and q.expires_at>now() then q.public_code else null end,'title',q.title,'merchantName',q.trade_name,'imageUrl',q.image_url,'validFrom',q.valid_from,'expiresAt',q.expires_at,'status',case when q.order_status<>'PAID' then 'REVIEW_REQUIRED' when q.status='AVAILABLE' and q.expires_at<=now() then 'EXPIRED' when q.status='AVAILABLE' and q.valid_from>now() then 'NOT_YET_VALID' else q.status end) order by q.expires_at) from (select c.*,o.status order_status,ca.title,ca.image_url,m.trade_name from tazmany.coupons c join tazmany.order_items i on i.id=c.order_item_id join tazmany.orders o on o.id=i.order_id join tazmany.campaigns ca on ca.id=i.campaign_id join tazmany.merchants m on m.id=ca.merchant_id where o.customer_id=u and o.is_test order by c.expires_at desc limit 100)q),'[]'::jsonb),
   'cashbackMinor',coalesce((select sum(l.amount_minor) from tazmany.cashback_ledger l join tazmany.orders o on o.id=l.order_id where l.customer_id=u and o.is_test and o.status='PAID' and l.movement='CREDIT' and l.currency='PEN' and l.available_at<=now() and l.expires_at>now()),0),
   'orders',coalesce((select jsonb_agg(jsonb_build_object('id',q.id,'totalMinor',q.total_minor,'status',case when q.status='PENDING_PAYMENT' and q.reservation_expires_at<=now() then 'EXPIRED' else q.status end,'createdAt',q.created_at) order by q.created_at desc) from (select * from tazmany.orders where customer_id=u and is_test order by created_at desc limit 30) q),'[]'::jsonb));
 elsif action='finance' then
  if not exists(select 1 from tazmany.admin_roles where user_id=u and role in ('SUPERADMIN','FINANCE')) then raise exception 'FORBIDDEN' using errcode='42501';end if;
  from_day:=date_trunc('week',now() at time zone 'America/Lima')::date-7;to_day:=from_day+7;
  if payload->>'weekStart' is not null then from_day:=(payload->>'weekStart')::date;to_day:=from_day+7;end if;
  if extract(isodow from from_day)<>1 or from_day>date_trunc('week',now() at time zone 'America/Lima')::date or from_day<current_date-365 then raise exception 'INVALID_WEEK';end if;
  return jsonb_build_object('weekStart',from_day,'weekEndExclusive',to_day,'isTest',true,'merchants',coalesce((select jsonb_agg(to_jsonb(q) order by q."merchantName") from (
   select m.id as "merchantId",m.trade_name as "merchantName",o.currency,count(*) as "redeemedCount",sum(i.unit_minor) as "grossMinor",sum(round(i.unit_minor::numeric*i.commission_basis_points/10000)::bigint) as "commissionMinor",sum(i.unit_minor-round(i.unit_minor::numeric*i.commission_basis_points/10000)::bigint) as "netMinor"
   from tazmany.coupon_redemptions r join tazmany.coupons c on c.id=r.coupon_id join tazmany.order_items i on i.id=c.order_item_id join tazmany.orders o on o.id=i.order_id join tazmany.campaigns ca on ca.id=i.campaign_id join tazmany.merchants m on m.id=ca.merchant_id
   where o.is_test and o.status='PAID' and c.status='REDEEMED' and r.reversed_at is null and (r.redeemed_at at time zone 'America/Lima')::date>=from_day and (r.redeemed_at at time zone 'America/Lima')::date<to_day group by m.id,m.trade_name,o.currency
  )q),'[]'::jsonb));
 end if;
 select m.id into mid from tazmany.merchants m join tazmany.merchant_members mm on mm.merchant_id=m.id where mm.user_id=u and mm.enabled and mm.role='MERCHANT_OWNER' and (m.onboarding_status in ('APROBADO','ACTIVO') or (action='merchant' and m.onboarding_status in ('PENDIENTE_VERIFICACION','OBSERVADO'))) order by m.created_at limit 1;
 if mid is null then raise exception 'MERCHANT_NOT_APPROVED';end if;
 if action='merchant' then
  return jsonb_build_object('summary',(select jsonb_build_object('sold',count(*),'pending',count(*) filter(where o.status='PAID' and c.status='AVAILABLE' and c.expires_at>now()),'redeemed',count(*) filter(where o.status='PAID' and c.status='REDEEMED'),'expired',count(*) filter(where o.status='PAID' and c.status='AVAILABLE' and c.expires_at<=now()),'review',count(*) filter(where o.status<>'PAID')) from tazmany.coupons c join tazmany.order_items i on i.id=c.order_item_id join tazmany.orders o on o.id=i.order_id join tazmany.campaigns ca on ca.id=i.campaign_id where ca.merchant_id=mid and o.is_test),'branches',coalesce((select jsonb_agg(jsonb_build_object('id',b.id,'name',b.name)) from tazmany.branches b where b.merchant_id=mid and b.enabled),'[]'::jsonb),
  'coupons',coalesce((select jsonb_agg(jsonb_build_object('title',q.title,'codeSuffix',right(q.public_code,6),'status',case when q.order_status<>'PAID' then 'REVIEW_REQUIRED' when q.status='AVAILABLE' and q.expires_at<=now() then 'EXPIRED' when q.status='AVAILABLE' and q.valid_from>now() then 'NOT_YET_VALID' else q.status end,'expiresAt',q.expires_at) order by q.expires_at desc) from (select c.*,ca.title,o.status order_status from tazmany.coupons c join tazmany.order_items i on i.id=c.order_item_id join tazmany.orders o on o.id=i.order_id join tazmany.campaigns ca on ca.id=i.campaign_id where ca.merchant_id=mid and o.is_test order by c.expires_at desc limit 100)q),'[]'::jsonb));
 elsif action='redeem' then
  code:=upper(btrim(coalesce(payload->>'code','')));bid:=(payload->>'branchId')::uuid;
  if code !~ '^TAZ-T-[A-F0-9]{32}$' or bid is null then raise exception 'COUPON_NOT_VALID';end if;
  select c.* into cp from tazmany.coupons c join tazmany.order_items i on i.id=c.order_item_id join tazmany.orders o on o.id=i.order_id join tazmany.campaigns ca on ca.id=i.campaign_id where c.public_code=code and o.is_test and ca.merchant_id=mid;
  if cp.id is null then raise exception 'COUPON_NOT_VALID';end if;
  select * into oi from tazmany.order_items where id=cp.order_item_id;
  select * into ord from tazmany.orders where id=oi.order_id for update;
  select * into cp from tazmany.coupons where id=cp.id for update;
  if not ord.is_test or ord.status<>'PAID' or cp.status<>'AVAILABLE' or cp.valid_from>now() or cp.expires_at<=now() or not exists(select 1 from tazmany.campaign_branches cb join tazmany.branches b on b.id=cb.branch_id where cb.campaign_id=oi.campaign_id and cb.branch_id=bid and b.merchant_id=mid and b.enabled) then raise exception 'COUPON_NOT_VALID';end if;
  insert into tazmany.coupon_redemptions(coupon_id,branch_id,actor_id) values(cp.id,bid,u) returning id into rid;
  update tazmany.coupons set status='REDEEMED' where id=cp.id;
  insert into tazmany.audit_log(actor_id,action,entity_type,entity_id,metadata) values(u,'TEST_COUPON_REDEEMED','COUPON',cp.id::text,jsonb_build_object('branchId',bid,'redemptionId',rid));
  return jsonb_build_object('status','REDEEMED','id',cp.id,'isTest',true);
 else raise exception 'ACTION_NOT_AVAILABLE';end if;
end $function$
;
commit;
