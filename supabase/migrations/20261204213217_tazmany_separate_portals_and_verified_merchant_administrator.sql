begin;
create table tazmany.merchant_account_contacts(merchant_id uuid primary key references tazmany.merchants,user_id uuid not null references tazmany.profiles,first_name text not null,last_name text not null,email text not null,mobile text not null,same_as_representative boolean not null,accepted_at timestamptz not null default now(),foreign key(merchant_id,user_id) references tazmany.merchant_members(merchant_id,user_id));
alter table tazmany.merchant_account_contacts enable row level security;
revoke all on tazmany.merchant_account_contacts from public,anon,authenticated;
grant select,insert,update,delete on tazmany.merchant_account_contacts to service_role;
CREATE OR REPLACE FUNCTION tazmany.tazmany_account(action text, payload jsonb DEFAULT '{}'::jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
 u uuid:=tazmany.require_user(); p tazmany.profiles%rowtype; d tazmany.customer_details%rowtype;
 m tazmany.merchants%rowtype; md tazmany.merchant_details%rowtype;
 roles text[]; permits text[]:=array['customer.dashboard.read','customer.profile.read','customer.profile.write'];
 account_email text; merchant_member boolean; customer_allowed boolean; prefs jsonb; name_first text; name_last text; phone text; phone_iso text;
 city text; cat text; trade text; legal text; business_mode text; email_contact text; phone_contact text; ruc_value text; website text;
begin
 if jsonb_typeof(payload)<>'object' or octet_length(payload::text)>16000 then raise exception 'INVALID_PAYLOAD'; end if;
 perform pg_advisory_xact_lock(hashtextextended(u::text,0));
 select email into account_email from auth.users where id=u;
 insert into tazmany.profiles(id,primary_city_id) values(u,'city-lima') on conflict(id) do nothing;
 select * into p from tazmany.profiles where id=u;
 select * into d from tazmany.customer_details where user_id=u;
 select coalesce(array_agg(role order by role),array[]::text[]) into roles from tazmany.admin_roles where user_id=u;
 if roles && array['SUPERADMIN','ADMIN','KYC_REVIEWER','MODERATOR','FINANCE','SUPPORT','AUDITOR'] then permits:=permits||array['admin.dashboard.read']; end if;
 if 'SUPERADMIN'=any(roles) then permits:=permits||array['*']; end if;
 merchant_member:=exists(select 1 from tazmany.merchant_members mm where mm.user_id=u and mm.enabled);
 customer_allowed:=not merchant_member or 'SUPERADMIN'=any(roles);
 if not customer_allowed then permits:=array_remove(array_remove(array_remove(permits,'customer.dashboard.read'),'customer.profile.read'),'customer.profile.write');end if;
 if not customer_allowed and action in ('profile','save_profile','preferences','save_preferences','customer') then raise exception 'PORTAL_FORBIDDEN' using errcode='42501';end if;
 select jsonb_build_object('primaryCityId',coalesce(p.primary_city_id,'city-lima'),'cityIds',coalesce((select jsonb_agg(city_id order by priority) from tazmany.city_preferences where user_id=u),jsonb_build_array(coalesce(p.primary_city_id,'city-lima')))) into prefs;
 if action='session' then
  return jsonb_build_object('user',jsonb_build_object('id',u,'email',account_email,'displayName',p.display_name,'roles',to_jsonb((case when customer_allowed then array['CUSTOMER'] else array[]::text[] end)||(case when merchant_member then array['MERCHANT_OWNER'] else array[]::text[] end)||roles),'permissions',to_jsonb(permits)), 'merchantAccess',merchant_member,'customerAccess',customer_allowed,
  'needsProfile',customer_allowed and (d.user_id is null or not exists(select 1 from tazmany.legal_acceptances where user_id=u and terms_version='2026-08-27' and privacy_version='2026-08-27')));
 elsif action='profile' then
  return prefs||jsonb_build_object('email',account_email,'emailVerified',true,'firstName',coalesce(d.first_name,''),'lastName',coalesce(d.last_name,''),'phoneCountryIso',coalesce(d.phone_country_iso,'PE'),'phoneMasked',case when d.phone_e164 is null then '' else '••••'||right(d.phone_e164,4) end,'marketingConsent',coalesce(d.marketing_consent,false));
 elsif action='save_profile' then
  name_first:=btrim(coalesce(payload->>'firstName',''));name_last:=btrim(coalesce(payload->>'lastName',''));
  phone:=coalesce(payload->>'phoneE164','');phone_iso:=coalesce(payload->>'phoneCountryIso','PE');
  if length(name_first) not between 2 and 60 or length(name_last) not between 2 and 80 or phone !~ '^\+[1-9][0-9]{7,14}$' or phone_iso !~ '^[A-Z]{2}$' then raise exception 'INVALID_PROFILE'; end if;
  if payload->'acceptTerms' is distinct from 'true'::jsonb or payload->'acceptPrivacy' is distinct from 'true'::jsonb then raise exception 'LEGAL_ACCEPTANCE_REQUIRED'; end if;
  insert into tazmany.customer_details(user_id,first_name,last_name,phone_e164,phone_country_iso,marketing_consent) values(u,name_first,name_last,phone,phone_iso,payload->'marketingConsent'='true'::jsonb)
   on conflict(user_id) do update set first_name=excluded.first_name,last_name=excluded.last_name,phone_e164=excluded.phone_e164,phone_country_iso=excluded.phone_country_iso,marketing_consent=excluded.marketing_consent,updated_at=now();
  insert into tazmany.legal_acceptances(user_id,terms_version,privacy_version) values(u,'2026-08-27','2026-08-27') on conflict do nothing;
  update tazmany.profiles set display_name=name_first||' '||name_last where id=u;
  return tazmany.save_cities(u,payload)||jsonb_build_object('saved',true);
 elsif action='preferences' then return prefs;
 elsif action='save_preferences' then return tazmany.save_cities(u,payload);
 elsif action in ('merchant','save_merchant') then
  select mm.* into m from tazmany.merchants mm join tazmany.merchant_members a on a.merchant_id=mm.id where a.user_id=u and a.enabled and a.role='MERCHANT_OWNER' order by mm.created_at limit 1;
  if action='save_merchant' then
   if payload->'submit'='true'::jsonb then raise exception 'VERIFICATION_NOT_ENABLED'; end if;
   if m.id is not null and m.onboarding_status not in ('BORRADOR','OBSERVADO') then raise exception 'MERCHANT_PROFILE_LOCKED'; end if;
   trade:=btrim(coalesce(payload->>'tradeName',''));legal:=btrim(coalesce(payload->>'legalName',''));city:=payload->>'cityId';cat:=payload->>'categoryId';business_mode:=coalesce(payload->>'businessMode','PRESENCIAL');email_contact:=lower(btrim(coalesce(payload->>'commercialEmail','')));phone_contact:=btrim(coalesce(payload->>'commercialPhone',''));ruc_value:=nullif(btrim(coalesce(payload->>'ruc','')),'');website:=btrim(coalesce(payload->>'websiteUrl',''));
   if length(trade) not between 2 and 120 or length(legal) not between 2 and 180 or length(coalesce(payload->>'description',''))>900 or length(email_contact)>254 or email_contact !~ '^[^[:space:]@]+@[^[:space:]@]+\.[^[:space:]@]+$' or length(phone_contact) not between 7 and 30 or phone_contact !~ '^[+0-9 ()-]+$' or (website<>'' and (website !~ '^https://[^[:space:]]+$' or length(website)>300)) or (ruc_value is not null and ruc_value !~ '^[0-9]{11}$') or business_mode not in ('PRESENCIAL','DIGITAL','HIBRIDO') then raise exception 'INVALID_MERCHANT_PROFILE'; end if;
   if not exists(select 1 from tazmany.cities where id=city and enabled and country_code='PE') or not exists(select 1 from tazmany.categories where id=cat and enabled) then raise exception 'INVALID_MARKET'; end if;
   if m.id is null then
    insert into tazmany.merchants(trade_name,legal_name,city_id,category_id,description) values(trade,legal,city,cat,coalesce(payload->>'description','')) returning * into m;
    insert into tazmany.merchant_members(merchant_id,user_id,role) values(m.id,u,'MERCHANT_OWNER');
   else
    update tazmany.merchants set trade_name=trade,legal_name=legal,city_id=city,category_id=cat,description=coalesce(payload->>'description','') where id=m.id returning * into m;
   end if;
   insert into tazmany.merchant_details(merchant_id,ruc,business_mode,commercial_email,commercial_phone,website_url) values(m.id,ruc_value,business_mode,email_contact,phone_contact,website)
    on conflict(merchant_id) do update set ruc=coalesce(excluded.ruc,tazmany.merchant_details.ruc),business_mode=excluded.business_mode,commercial_email=excluded.commercial_email,commercial_phone=excluded.commercial_phone,website_url=excluded.website_url,updated_at=now();
   insert into tazmany.audit_log(actor_id,action,entity_type,entity_id) values(u,'MERCHANT_DRAFT_SAVED','MERCHANT',m.id::text);
   return jsonb_build_object('id',m.id,'status',m.onboarding_status,'submitted',false);
  end if;
  select * into md from tazmany.merchant_details where merchant_id=m.id;
  return jsonb_build_object('hasMerchant',m.id is not null,'canCreate',m.id is null,'merchant',case when m.id is null then null else jsonb_build_object('id',m.id,'tradeName',m.trade_name,'legalName',m.legal_name,'cityId',m.city_id,'categoryId',m.category_id,'description',m.description,'onboardingStatus',m.onboarding_status,'businessMode',md.business_mode,'commercialEmail',md.commercial_email,'commercialPhone',md.commercial_phone,'websiteUrl',md.website_url,'rucMasked',case when md.ruc is null then '' else '•••••••'||right(md.ruc,4) end) end,
  'categories',coalesce((select jsonb_agg(jsonb_build_object('id',id,'name',name) order by sort_order) from tazmany.categories where enabled),'[]'::jsonb),
  'districts',coalesce((select jsonb_agg(jsonb_build_object('id',id,'name',name,'cityId',city_id)) from tazmany.districts),'[]'::jsonb),'branches','[]'::jsonb,'documents','[]'::jsonb,'contracts','[]'::jsonb,'campaigns','[]'::jsonb,'bankAccount',null);
 elsif action='admin' then
  if not (roles && array['SUPERADMIN','ADMIN','KYC_REVIEWER','MODERATOR','FINANCE','SUPPORT','AUDITOR']) then raise exception 'FORBIDDEN' using errcode='42501'; end if;
  return jsonb_build_object('summary',jsonb_build_object('pendingMerchants',(select count(*) from tazmany.merchants where onboarding_status='PENDIENTE_VERIFICACION'),'pendingCampaigns',(select count(*) from tazmany.campaigns where status='ENVIADA_A_REVISION')),'merchants','[]'::jsonb,'campaigns','[]'::jsonb);
 elsif action='customer' then
  return jsonb_build_object('profile',jsonb_build_object('name',coalesce(nullif(p.display_name,''),'Cliente Tazmany'),'initials',upper(left(coalesce(nullif(p.display_name,''),'T'),2))),
  'summary',jsonb_build_object('availableCoupons',(select count(*) from tazmany.coupons c join tazmany.order_items i on i.id=c.order_item_id join tazmany.orders o on o.id=i.order_id where o.customer_id=u and not o.is_test and o.status='PAID' and c.status='AVAILABLE' and c.expires_at>now()),'totalOrders',(select count(*) from tazmany.orders where customer_id=u and status='PAID' and not is_test),'cashbackCents',0,'favorites',0,'redeemedCoupons',0,'expiredCoupons',0,'expiringCoupons',0),'coupons','[]'::jsonb,'activity','[]'::jsonb);
 else raise exception 'ACTION_NOT_AVAILABLE';
 end if;
end $function$
;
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
   if md.ruc is null or location_district is null or length(first_name_value)<2 or length(last_name_value)<2 or length(rn)<3 or rt='' or length(rd)<5 or (rt='DNI' and rd !~ '^[0-9]{8}$') or length(fa)<5 or rep_email='' or length(rep_mobile)<7 or not exists(select 1 from tazmany.merchant_bank_details bd where bd.merchant_id=mid) or (md.business_mode<>'DIGITAL' and not exists(select 1 from tazmany.branches where merchant_id=mid and enabled and city_id=m.city_id and district_id is not null)) then raise exception 'INCOMPLETE_EXPEDIENT';end if;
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
  return w||jsonb_build_object('merchant',(w->'merchant')||jsonb_build_object('personType',md.person_type,'representativeFirstName',md.representative_first_name,'representativeLastName',md.representative_last_name,'districtId',md.registration_district_id,'representativeEmail',md.representative_email,'representativePhone',md.representative_phone,'representativeMobile',md.representative_mobile,'ruc',md.ruc,'representativeName',md.representative_name,'representativeDocumentType',md.representative_document_type,'representativeDocumentNumber',md.representative_document_number,'fiscalAddress',md.fiscal_address,'commercialAddress',md.commercial_address,'reviewNotes',coalesce((select ev.reason from tazmany.merchant_review_events ev where ev.merchant_id=m.id order by ev.created_at desc limit 1),'')),
   'administrator',(select jsonb_build_object('firstName',ac.first_name,'lastName',ac.last_name,'email',ac.email,'mobile',ac.mobile,'sameAsRepresentative',ac.same_as_representative) from tazmany.merchant_account_contacts ac where ac.merchant_id=m.id and ac.user_id=u),'bankAccount',(select jsonb_build_object('bankName',bd.bank_name,'currency',bd.currency,'holderName',bd.holder_name,'accountMasked','••••'||right(bd.account_number,4),'cciMasked','••••'||right(bd.cci,4),'verified',bd.verified) from tazmany.merchant_bank_details bd where bd.merchant_id=m.id),'branches',coalesce((select jsonb_agg(jsonb_build_object('id',id,'name',name,'cityId',city_id,'districtId',district_id,'address',address)) from tazmany.branches where merchant_id=m.id and enabled),'[]'::jsonb),
   'documents',coalesce((select jsonb_agg(jsonb_build_object('id',id,'fileName',file_name,'documentType',document_type,'path',storage_path,'reviewStatus',review_status) order by created_at desc) from tazmany.merchant_documents where merchant_id=m.id),'[]'::jsonb));
 elsif action='dashboard' then
  if m.id is null or m.onboarding_status not in ('APROBADO','ACTIVO') then raise exception 'MERCHANT_NOT_APPROVED';end if;
  return jsonb_build_object('merchant',jsonb_build_object('name',m.trade_name,'initials',upper(left(m.trade_name,2))),'summary',jsonb_build_object('salesTodayCents',0,'salesTotalCents',0,'redemptionsToday',0,'activeCoupons',0,'nextPayoutCents',0,'soldCoupons',0,'redeemedCoupons',0,'expiredCoupons',0),'weeklySales',jsonb_build_array(0,0,0,0,0,0,0),'weeklySalesUnit','CENTS','recentRedemptions','[]'::jsonb,'campaigns','[]'::jsonb);
 else raise exception 'ACTION_NOT_AVAILABLE';end if;
end $function$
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
 select m.id into mid from tazmany.merchants m join tazmany.merchant_members mm on mm.merchant_id=m.id where mm.user_id=u and mm.enabled and mm.role='MERCHANT_OWNER' and m.onboarding_status in ('APROBADO','ACTIVO') order by m.created_at limit 1;
 if mid is null then raise exception 'MERCHANT_NOT_APPROVED';end if;
 if action='merchant' then
  return jsonb_build_object('branches',coalesce((select jsonb_agg(jsonb_build_object('id',b.id,'name',b.name)) from tazmany.branches b where b.merchant_id=mid and b.enabled),'[]'::jsonb),
  'coupons',coalesce((select jsonb_agg(jsonb_build_object('title',q.title,'codeSuffix',right(q.public_code,6),'status',case when q.order_status<>'PAID' then 'REVIEW_REQUIRED' when q.status='AVAILABLE' and q.expires_at<=now() then 'EXPIRED' else q.status end,'expiresAt',q.expires_at) order by q.expires_at desc) from (select c.*,ca.title,o.status order_status from tazmany.coupons c join tazmany.order_items i on i.id=c.order_item_id join tazmany.orders o on o.id=i.order_id join tazmany.campaigns ca on ca.id=i.campaign_id where ca.merchant_id=mid and o.is_test order by c.expires_at desc limit 100)q),'[]'::jsonb));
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
CREATE OR REPLACE FUNCTION tazmany.checkout_test(action text, payload jsonb DEFAULT '{}'::jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare u uuid:=tazmany.require_user(); ord tazmany.orders%rowtype; camp tazmany.campaigns%rowtype; opt tazmany.campaign_options%rowtype; pol tazmany.commercial_policy%rowtype; req uuid; cid uuid; item_id uuid; qty integer; reserved bigint; own_qty bigint; until_at timestamptz; fresh boolean:=false;
begin
 if jsonb_typeof(payload)<>'object' or octet_length(payload::text)>2000 then raise exception 'INVALID_PAYLOAD';end if;
 if action='status' then
 if exists(select 1 from tazmany.merchant_members mm where mm.user_id=u and mm.enabled) and not exists(select 1 from tazmany.admin_roles ar where ar.user_id=u and ar.role='SUPERADMIN') then raise exception 'PORTAL_FORBIDDEN' using errcode='42501';end if;
  select * into ord from tazmany.orders where id=(payload->>'id')::uuid and customer_id=u and is_test;
  if ord.id is null then raise exception 'FORBIDDEN' using errcode='42501';end if;
  return jsonb_build_object('id',ord.id,'status',case when ord.status='PENDING_PAYMENT' and ord.reservation_expires_at<=now() then 'EXPIRED' else ord.status end,'totalMinor',ord.total_minor,'currency',ord.currency,'isTest',true,'expiresAt',ord.reservation_expires_at);
 end if;
 if not exists(select 1 from tazmany.admin_roles where user_id=u and role='SUPERADMIN') then raise exception 'FORBIDDEN' using errcode='42501';end if;
 select * into pol from tazmany.commercial_policy where singleton;
 if action='config' then return jsonb_build_object('sandboxEnabled',pol.sandbox_checkout_enabled and not pol.checkout_enabled and exists(select 1 from tazmany.payment_providers where code='MERCADO_PAGO' and enabled and sandbox));end if;
 if action<>'reserve' then raise exception 'ACTION_NOT_AVAILABLE';end if;
 if pol.checkout_enabled or not pol.sandbox_checkout_enabled or not exists(select 1 from tazmany.payment_providers where code='MERCADO_PAGO' and enabled and sandbox) then raise exception 'SANDBOX_DISABLED';end if;
 if not exists(select 1 from tazmany.customer_details where user_id=u) or not exists(select 1 from tazmany.legal_acceptances where user_id=u and terms_version='2026-08-27' and privacy_version='2026-08-27') then raise exception 'PROFILE_REQUIRED';end if;
 req:=(payload->>'requestId')::uuid;cid:=(payload->>'campaignId')::uuid;qty:=(payload->>'quantity')::integer;
 if req is null or cid is null or qty is null or qty not between 1 and 10 then raise exception 'INVALID_QUANTITY';end if;
 perform pg_advisory_xact_lock(hashtextextended(u::text,7));
 select * into ord from tazmany.orders where customer_id=u and checkout_request_id=req and is_test;
 if ord.id is not null then
  if not exists(select 1 from tazmany.order_items where order_id=ord.id and campaign_id=cid and quantity=qty) then raise exception 'REQUEST_CONFLICT';end if;
  if ord.status<>'PENDING_PAYMENT' or ord.reservation_expires_at<=now() then raise exception 'ORDER_EXPIRED';end if;
  if ord.checkout_url is null then raise exception 'CHECKOUT_PENDING';end if;
  return jsonb_build_object('id',ord.id,'checkoutUrl',ord.checkout_url,'created',false,'expiresAt',ord.reservation_expires_at);
 end if;
 if (select count(*) from tazmany.orders where customer_id=u and is_test and status='PENDING_PAYMENT' and reservation_expires_at>now())>=3 then raise exception 'TOO_MANY_RESERVATIONS';end if;
 select * into camp from tazmany.campaigns where id=cid for update;
 if camp.id is null or not camp.sandbox_only or camp.status not in ('ACTIVA','PROGRAMADA') or camp.currency<>'PEN' or camp.sales_start_at>now() or camp.sales_end_at<=now()+interval '2 minutes' or not exists(select 1 from tazmany.merchants where id=camp.merchant_id and onboarding_status in ('APROBADO','ACTIVO')) or not exists(select 1 from tazmany.campaign_versions where id=camp.published_version_id and campaign_id=cid and status='APPROVED') then raise exception 'OFFER_NOT_AVAILABLE';end if;
 select * into opt from tazmany.campaign_options where campaign_id=cid and enabled order by public_minor,id limit 1 for update;
 if opt.id is null then raise exception 'OFFER_NOT_AVAILABLE';end if;
 select coalesce(sum(i.quantity),0) into reserved from tazmany.inventory_reservations r join tazmany.order_items i on i.id=r.order_item_id join tazmany.orders o on o.id=i.order_id where i.option_id=opt.id and r.status='ACTIVE' and r.expires_at>now() and o.status='PENDING_PAYMENT';
 if qty>opt.stock_total-opt.stock_sold-reserved then raise exception 'INSUFFICIENT_STOCK';end if;
 select coalesce(sum(i.quantity),0) into own_qty from tazmany.order_items i join tazmany.orders o on o.id=i.order_id where i.campaign_id=cid and o.customer_id=u and (o.status='PAID' or (o.status='PENDING_PAYMENT' and o.reservation_expires_at>now()));
 if own_qty+qty>opt.max_per_customer then raise exception 'CUSTOMER_LIMIT';end if;
 until_at:=least(now()+interval '10 minutes',camp.sales_end_at);
 insert into tazmany.orders(customer_id,currency,total_minor,reservation_expires_at,is_test,checkout_request_id) values(u,'PEN',opt.public_minor*qty,until_at,true,req) returning * into ord;
 insert into tazmany.order_items(order_id,campaign_id,version_id,option_id,quantity,unit_minor,commission_basis_points,cashback_basis_points,conditions_snapshot) select ord.id,cid,camp.published_version_id,opt.id,qty,opt.public_minor,camp.commission_basis_points,pol.public_cashback_basis_points,v.snapshot->'conditions' from tazmany.campaign_versions v where v.id=camp.published_version_id returning id into item_id;
 insert into tazmany.inventory_reservations(order_item_id,expires_at) values(item_id,until_at);
 return jsonb_build_object('id',ord.id,'created',true,'title',camp.title,'quantity',qty,'unitMinor',opt.public_minor,'totalMinor',ord.total_minor,'currency','PEN','expiresAt',until_at);
end $function$
;
create or replace function public.tazmany_account(action text,payload jsonb default '{}'::jsonb) returns jsonb language plpgsql security invoker set search_path='' as $$begin if action in ('save_merchant','merchant') then raise exception 'ACTION_NOT_AVAILABLE' using errcode='42501';end if;return tazmany.tazmany_account(action,payload);end$$;
create function tazmany.registration_catalog() returns jsonb language sql stable security definer set search_path='' as $$ select jsonb_build_object('hasMerchant',false,'canCreate',true,'merchant',null,'categories',coalesce((select jsonb_agg(jsonb_build_object('id',id,'name',name) order by sort_order) from tazmany.categories where enabled),'[]'::jsonb),'districts',coalesce((select jsonb_agg(jsonb_build_object('id',d.id,'name',d.name,'cityId',d.city_id) order by d.name) from tazmany.districts d join tazmany.cities c on c.id=d.city_id where c.enabled),'[]'::jsonb),'geography',tazmany.geo_catalog(),'branches','[]'::jsonb,'documents','[]'::jsonb) $$;
revoke all on function tazmany.registration_catalog() from public,anon,authenticated;grant execute on function tazmany.registration_catalog() to anon,authenticated;
create function public.tazmany_registration_catalog() returns jsonb language sql stable security invoker set search_path='' as $$select tazmany.registration_catalog()$$;
revoke all on function public.tazmany_registration_catalog() from public,anon,authenticated;grant execute on function public.tazmany_registration_catalog() to anon,authenticated;
commit;
