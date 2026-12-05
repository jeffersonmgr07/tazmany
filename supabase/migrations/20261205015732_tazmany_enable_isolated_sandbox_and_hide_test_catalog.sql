begin;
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
 'offers',coalesce((select jsonb_agg(jsonb_build_object('id',c.id,'title',c.title,'summary',c.summary,'merchantName',m.trade_name,'cityId',c.city_id,'cityName',ci.name,'countryCode',ci.country_code,'currency',c.currency,'categoryId',c.category_id,'imageUrl',c.image_url,'publicPriceMinor',o.public_minor,'clubPriceMinor',o.club_minor,'regularPriceMinor',o.regular_minor,'sandboxOnly',c.sandbox_only,'remainingStock',o.stock_total-o.stock_sold,'description',c.description,'salesEndAt',c.sales_end_at,'redemptionStartAt',c.redemption_start_at,'redemptionEndAt',c.redemption_end_at,'branches',coalesce((select jsonb_agg(jsonb_build_object('name',b.name,'address',b.address)) from tazmany.campaign_branches cb join tazmany.branches b on b.id=cb.branch_id where cb.campaign_id=c.id and b.enabled),'[]'::jsonb)) || coalesce(v.snapshot->'conditions','{}'::jsonb) || jsonb_build_object('merchantContact',jsonb_build_object('website',nullif(btrim(md.website_url),''),'email',nullif(btrim(md.commercial_email),''),'whatsapp',case when md.commercial_phone ~ '^\+[1-9][0-9]{7,14}$' then md.commercial_phone else null end,'phone',nullif(btrim(md.commercial_phone),'')))) from tazmany.campaigns c join tazmany.merchants m on m.id=c.merchant_id left join tazmany.merchant_details md on md.merchant_id=m.id join tazmany.cities ci on ci.id=c.city_id join tazmany.countries co on co.code=ci.country_code join tazmany.campaign_versions v on v.id=c.published_version_id and v.campaign_id=c.id and v.status='APPROVED' join lateral(select * from tazmany.campaign_options o where o.campaign_id=c.id and o.enabled and o.stock_total>o.stock_sold order by o.public_minor,o.id limit 1)o on true where (not c.sandbox_only or exists(select 1 from tazmany.admin_roles ar where ar.user_id=auth.uid() and ar.role='SUPERADMIN')) and c.status in ('ACTIVA','PROGRAMADA') and m.onboarding_status in ('APROBADO','ACTIVO') and ci.enabled and co.enabled and c.sales_start_at<=now() and c.sales_end_at>now()),'[]'::jsonb),
 'checkoutEnabled',false);
$function$
;
update tazmany.commercial_policy set sandbox_checkout_enabled=true where singleton and not checkout_enabled;
update tazmany.payment_providers set enabled=true where code='MERCADO_PAGO' and sandbox and exists(select 1 from tazmany.commercial_policy where singleton and not checkout_enabled);
commit;
