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
 'offers',coalesce((select jsonb_agg(jsonb_build_object('id',c.id,'title',c.title,'summary',c.summary,'merchantName',m.trade_name,'cityId',c.city_id,'cityName',ci.name,'countryCode',ci.country_code,'currency',c.currency,'categoryId',c.category_id,'imageUrl',c.image_url,'publicPriceMinor',o.public_minor,'clubPriceMinor',o.club_minor,'regularPriceMinor',o.regular_minor,'remainingStock',o.stock_total-o.stock_sold,'description',c.description,'salesEndAt',c.sales_end_at,'redemptionStartAt',c.redemption_start_at,'redemptionEndAt',c.redemption_end_at,'branches',coalesce((select jsonb_agg(jsonb_build_object('name',b.name,'address',b.address)) from tazmany.campaign_branches cb join tazmany.branches b on b.id=cb.branch_id where cb.campaign_id=c.id and b.enabled),'[]'::jsonb)) || coalesce(v.snapshot->'conditions','{}'::jsonb)) from tazmany.campaigns c join tazmany.merchants m on m.id=c.merchant_id join tazmany.cities ci on ci.id=c.city_id join tazmany.countries co on co.code=ci.country_code join tazmany.campaign_versions v on v.id=c.published_version_id and v.campaign_id=c.id and v.status='APPROVED' join lateral(select * from tazmany.campaign_options o where o.campaign_id=c.id and o.enabled and o.stock_total>o.stock_sold order by o.public_minor,o.id limit 1)o on true where c.status in ('ACTIVA','PROGRAMADA') and m.onboarding_status in ('APROBADO','ACTIVO') and ci.enabled and co.enabled and c.sales_start_at<=now() and c.sales_end_at>now()),'[]'::jsonb),
 'checkoutEnabled',false);
$function$

