begin;
create or replace function tazmany.merchant_missing_documents(mid uuid) returns text[] language sql stable set search_path='' as $$
 select coalesce((select case when exists(select 1 from tazmany.merchant_documents z join storage.objects o on o.bucket_id='merchant-documents' and o.name=z.storage_path where z.merchant_id=mid and z.document_type=any(a.allowed) and z.review_status in ('PENDING','NEEDS_REVIEW','APPROVED')) then array[]::text[] else a.allowed end from tazmany.merchant_details d cross join lateral (select case when d.person_type='JURIDICA' then array['RUC_FILE','MUNICIPAL_LICENSE','INCORPORATION'] else array['ID_FRONT','RUC_FILE','MUNICIPAL_LICENSE'] end as allowed) a where d.merchant_id=mid),array[]::text[])
$$;
revoke all on function tazmany.merchant_missing_documents(uuid) from public,anon,authenticated;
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
 elsif action='dashboard' then
  if m.id is null or m.onboarding_status not in ('APROBADO','ACTIVO') then raise exception 'MERCHANT_NOT_APPROVED';end if;
  return jsonb_build_object('merchant',jsonb_build_object('name',m.trade_name,'initials',upper(left(m.trade_name,2))),'summary',jsonb_build_object('salesTodayCents',0,'salesTotalCents',0,'redemptionsToday',0,'activeCoupons',0,'nextPayoutCents',0,'soldCoupons',0,'redeemedCoupons',0,'expiredCoupons',0),'weeklySales',jsonb_build_array(0,0,0,0,0,0,0),'weeklySalesUnit','CENTS','recentRedemptions','[]'::jsonb,'campaigns','[]'::jsonb);
 else raise exception 'ACTION_NOT_AVAILABLE';end if;
end $function$
;
CREATE OR REPLACE FUNCTION tazmany.tazmany_catalog()
 RETURNS jsonb
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
 select jsonb_build_object(
 'countries',coalesce((select jsonb_agg(jsonb_build_object('code',c.code,'name',c.name,'currency',c.currency,'locale',c.locale,'currencyMinorUnits',u.minor_units)) from tazmany.countries c join tazmany.currencies u on u.code=c.currency where c.enabled),'[]'::jsonb),
 'cities',coalesce((select jsonb_agg(jsonb_build_object('id',c.id,'name',c.name,'countryCode',c.country_code,'department',c.department,'latitude',c.latitude,'longitude',c.longitude) order by c.name) from tazmany.cities c join tazmany.countries p on p.code=c.country_code where c.enabled and p.enabled),'[]'::jsonb),
 'categories',coalesce((select jsonb_agg(jsonb_build_object('id',id,'name',name,'slug',slug,'icon',icon) order by sort_order) from tazmany.categories where enabled),'[]'::jsonb),
 'offers',coalesce((select jsonb_agg(jsonb_build_object('id',c.id,'title',c.title,'summary',c.summary,'merchantName',m.trade_name,'cityId',c.city_id,'cityName',ci.name,'countryCode',ci.country_code,'currency',c.currency,'categoryId',c.category_id,'imageUrl',c.image_url,'publicPriceMinor',o.public_minor,'clubPriceMinor',o.club_minor,'regularPriceMinor',o.regular_minor,'sandboxOnly',c.sandbox_only,'remainingStock',o.stock_total-o.stock_sold,'description',c.description,'salesEndAt',c.sales_end_at,'redemptionStartAt',c.redemption_start_at,'redemptionEndAt',c.redemption_end_at,'branches',coalesce((select jsonb_agg(jsonb_build_object('name',b.name,'address',b.address)) from tazmany.campaign_branches cb join tazmany.branches b on b.id=cb.branch_id where cb.campaign_id=c.id and b.enabled),'[]'::jsonb)) || coalesce(v.snapshot->'conditions','{}'::jsonb) || jsonb_build_object('merchantContact',jsonb_build_object('website',nullif(btrim(md.website_url),''),'email',nullif(btrim(md.commercial_email),''),'whatsapp',case when md.commercial_phone ~ '^\+[1-9][0-9]{7,14}$' then md.commercial_phone else null end,'phone',nullif(btrim(md.commercial_phone),'')))) from tazmany.campaigns c join tazmany.merchants m on m.id=c.merchant_id left join tazmany.merchant_details md on md.merchant_id=m.id join tazmany.cities ci on ci.id=c.city_id join tazmany.countries co on co.code=ci.country_code join tazmany.campaign_versions v on v.id=c.published_version_id and v.campaign_id=c.id and v.status='APPROVED' join lateral(select * from tazmany.campaign_options o where o.campaign_id=c.id and o.enabled and o.stock_total>o.stock_sold order by o.public_minor,o.id limit 1)o on true where c.status in ('ACTIVA','PROGRAMADA') and m.onboarding_status in ('APROBADO','ACTIVO') and ci.enabled and co.enabled and c.sales_start_at<=now() and c.sales_end_at>now()),'[]'::jsonb),
 'checkoutEnabled',false);
$function$
;
commit;
