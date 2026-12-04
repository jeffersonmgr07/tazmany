begin;
-- Sandbox-only fulfillment. Production remains disabled.
create function tazmany.issue_test_entitlements() returns trigger
language plpgsql security invoker set search_path='' as $$
declare i record; valid_start timestamptz; valid_end timestamptz; credit bigint; days int;
begin
 if not new.is_test or new.status<>'PAID' or old.status='PAID' or new.paid_at is null then return new;end if;
 if not exists(select 1 from tazmany.payments p where p.order_id=new.id and p.provider='MERCADO_PAGO' and p.status='APPROVED' and p.amount_minor=new.total_minor and p.provider_currency=new.currency) then raise exception 'VERIFIED_PAYMENT_REQUIRED';end if;
 select cashback_validity_days into days from tazmany.commercial_policy where singleton;
 for i in select oi.*,c.redemption_start_at,c.redemption_end_at,c.sandbox_only from tazmany.order_items oi join tazmany.campaigns c on c.id=oi.campaign_id where oi.order_id=new.id loop
  if not i.sandbox_only or not exists(select 1 from tazmany.inventory_reservations r where r.order_item_id=i.id and r.status='CONFIRMED') then raise exception 'TEST_RESERVATION_REQUIRED';end if;
  valid_start:=i.redemption_start_at;valid_end:=i.redemption_end_at;
  insert into tazmany.coupons(order_item_id,unit_number,public_code,valid_from,expires_at)
   select i.id,n,'TAZ-T-'||upper(replace(gen_random_uuid()::text,'-','')),valid_start,valid_end from generate_series(1,i.quantity) n
   on conflict(order_item_id,unit_number) do nothing;
  credit:=floor(i.unit_minor::numeric*i.quantity*i.cashback_basis_points/10000)::bigint;
  if credit>0 then
   insert into tazmany.cashback_ledger(customer_id,order_id,currency,movement,amount_minor,available_at,expires_at,idempotency_key)
   values(new.customer_id,new.id,new.currency,'CREDIT',credit,new.paid_at,new.paid_at+make_interval(days=>days),'sandbox-credit:'||i.id)
   on conflict(idempotency_key) do nothing;
  end if;
 end loop;
 return new;
end $$;
revoke all on function tazmany.issue_test_entitlements() from public,anon,authenticated;
create trigger tazmany_issue_test_entitlements after update of status on tazmany.orders for each row execute function tazmany.issue_test_entitlements();
create function tazmany.test_coupon_ops(action text,payload jsonb default '{}'::jsonb) returns jsonb
language plpgsql security definer set search_path='' as $$
declare u uuid:=tazmany.require_user(); cp tazmany.coupons%rowtype; oi tazmany.order_items%rowtype; ord tazmany.orders%rowtype; mid uuid; bid uuid; code text; rid uuid; from_day date; to_day date; out_data jsonb;
begin
 if jsonb_typeof(payload)<>'object' or octet_length(payload::text)>3000 then raise exception 'INVALID_PAYLOAD';end if;
 if action='customer' then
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
end $$;
revoke all on function tazmany.test_coupon_ops(text,jsonb) from public,anon,authenticated;
grant execute on function tazmany.test_coupon_ops(text,jsonb) to authenticated;
create function public.tazmany_test_coupon_ops(action text,payload jsonb default '{}'::jsonb) returns jsonb language sql security invoker set search_path='' as $$select tazmany.test_coupon_ops(action,payload)$$;
revoke all on function public.tazmany_test_coupon_ops(text,jsonb) from public,anon,authenticated;
grant execute on function public.tazmany_test_coupon_ops(text,jsonb) to authenticated;
commit;
