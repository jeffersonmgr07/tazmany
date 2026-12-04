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
 account_email text; prefs jsonb; name_first text; name_last text; phone text; phone_iso text;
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
 select jsonb_build_object('primaryCityId',coalesce(p.primary_city_id,'city-lima'),'cityIds',coalesce((select jsonb_agg(city_id order by priority) from tazmany.city_preferences where user_id=u),jsonb_build_array(coalesce(p.primary_city_id,'city-lima')))) into prefs;
 if action='session' then
  return jsonb_build_object('user',jsonb_build_object('id',u,'email',account_email,'displayName',p.display_name,'roles',to_jsonb(array['CUSTOMER']||roles),'permissions',to_jsonb(permits)),
  'needsProfile',d.user_id is null or not exists(select 1 from tazmany.legal_acceptances where user_id=u and terms_version='2026-08-27' and privacy_version='2026-08-27'));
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

