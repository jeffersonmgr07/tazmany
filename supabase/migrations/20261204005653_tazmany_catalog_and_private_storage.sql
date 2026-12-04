begin;
revoke execute on function public.rls_auto_enable() from public, anon, authenticated;
create table tazmany.legal_acceptances (
 id uuid primary key default gen_random_uuid(), user_id uuid not null references tazmany.profiles,
 terms_version text not null, privacy_version text not null, accepted_at timestamptz not null default now(),
 unique(user_id,terms_version,privacy_version)
);
create table tazmany.merchant_review_events (
 id uuid primary key default gen_random_uuid(), merchant_id uuid not null references tazmany.merchants,
 actor_id uuid not null references tazmany.profiles, previous_status text not null, new_status text not null,
 reason text not null default '', created_at timestamptz not null default now()
);
alter table tazmany.legal_acceptances enable row level security;
alter table tazmany.merchant_review_events enable row level security;
revoke all on tazmany.legal_acceptances,tazmany.merchant_review_events from public,anon,authenticated;
grant select,insert,update,delete on tazmany.legal_acceptances,tazmany.merchant_review_events to service_role;
insert into storage.buckets(id,name,public,file_size_limit,allowed_mime_types) values
 ('merchant-documents','merchant-documents',false,5242880,array['application/pdf','image/png','image/jpeg']),
 ('campaign-images','campaign-images',false,5242880,array['image/png','image/jpeg','image/webp'])
 on conflict(id) do nothing;
create function public.tazmany_catalog() returns jsonb language sql stable security definer set search_path='' as $$
 select jsonb_build_object(
 'countries',coalesce((select jsonb_agg(jsonb_build_object('code',c.code,'name',c.name,'currency',c.currency,'locale',c.locale,'currencyMinorUnits',u.minor_units)) from tazmany.countries c join tazmany.currencies u on u.code=c.currency where c.enabled),'[]'::jsonb),
 'cities',coalesce((select jsonb_agg(jsonb_build_object('id',c.id,'name',c.name,'countryCode',c.country_code,'department',c.department,'latitude',c.latitude,'longitude',c.longitude) order by c.name) from tazmany.cities c join tazmany.countries p on p.code=c.country_code where c.enabled and p.enabled),'[]'::jsonb),
 'categories',coalesce((select jsonb_agg(jsonb_build_object('id',id,'name',name,'slug',slug,'icon',icon) order by sort_order) from tazmany.categories where enabled),'[]'::jsonb),
 'offers',coalesce((select jsonb_agg(jsonb_build_object('id',c.id,'title',c.title,'summary',c.summary,'merchantName',m.trade_name,'cityId',c.city_id,'cityName',ci.name,'countryCode',ci.country_code,'currency',c.currency,'categoryId',c.category_id,'imageUrl',c.image_url,'publicPriceMinor',o.public_minor,'clubPriceMinor',o.club_minor,'regularPriceMinor',o.regular_minor,'remainingStock',o.stock_total-o.stock_sold)) from tazmany.campaigns c join tazmany.merchants m on m.id=c.merchant_id join tazmany.cities ci on ci.id=c.city_id join tazmany.countries co on co.code=ci.country_code join tazmany.campaign_versions v on v.id=c.published_version_id and v.campaign_id=c.id and v.status='APPROVED' join lateral(select * from tazmany.campaign_options o where o.campaign_id=c.id and o.enabled and o.stock_total>o.stock_sold order by o.public_minor,o.id limit 1)o on true where c.status='ACTIVA' and m.onboarding_status in ('APROBADO','ACTIVO') and ci.enabled and co.enabled and c.sales_start_at<=now() and c.sales_end_at>now()),'[]'::jsonb),
 'checkoutEnabled',false);
$$;
revoke all on function public.tazmany_catalog() from public,anon,authenticated;
grant execute on function public.tazmany_catalog() to anon,authenticated;
commit;
