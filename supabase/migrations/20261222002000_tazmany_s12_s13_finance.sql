-- S12/S13. Operaciones internas limitadas a pedidos de prueba en PEN.
insert into tazmany.campaign_branches(campaign_id,branch_id,merchant_id)
select c.id,b.id,c.merchant_id from tazmany.campaigns c
join tazmany.branches b on b.merchant_id=c.merchant_id and b.enabled
where c.legacy_id='sandbox-s12-3pen' and c.sandbox_only and c.status='ENVIADA_A_REVISION'
and (select count(*) from tazmany.branches where merchant_id=c.merchant_id and enabled)=1
and not exists(select from tazmany.campaign_branches where campaign_id=c.id)
on conflict do nothing;

create table tazmany.test_wallet_requests(
 customer_id uuid references tazmany.profiles, request_id uuid, campaign_id uuid references tazmany.campaigns,
 quantity int not null check(quantity between 1 and 10), amount bigint not null check(amount>0),
 until_at timestamptz not null default now()+interval '5 minutes',primary key(customer_id,request_id));
create table tazmany.test_wallet_allocations(
 source_order uuid references tazmany.orders, spend_order uuid references tazmany.orders,
 amount bigint not null check(amount>0), primary key(source_order,spend_order),check(source_order<>spend_order));
create index test_wallet_spend on tazmany.test_wallet_allocations(spend_order);
create table tazmany.test_adjustments(
 id uuid primary key, order_id uuid not null references tazmany.orders,
 actor uuid not null references tazmany.profiles, kind text not null check(kind in ('refund','chargeback')),
 units integer not null check(units>0), gross bigint not null check(gross>0),
 wallet_return bigint not null check(wallet_return between 0 and gross),
 reason text not null check(length(reason) between 4 and 200), created_at timestamptz not null default now());
create index test_adjustments_order on tazmany.test_adjustments(order_id);
alter table tazmany.test_adjustments enable row level security;
alter table tazmany.test_wallet_requests enable row level security;
alter table tazmany.test_wallet_allocations enable row level security;
revoke all on tazmany.test_adjustments,tazmany.test_wallet_requests,tazmany.test_wallet_allocations from public,anon,authenticated;

-- Los saldos se consumen por vencimiento. Una reserva vencida se libera automáticamente.
create function tazmany.test_credits(uid uuid) returns table(origin uuid,remaining bigint,expires timestamptz)
language sql stable security invoker set search_path='' as $$
 select o.id, sum(l.amount_minor)::bigint - coalesce((select sum(a.amount) from tazmany.test_wallet_allocations a
 join tazmany.orders d on d.id=a.spend_order where a.source_order=o.id and d.is_test
 and (d.status in ('PAID','REVIEW_REQUIRED') or (d.status='PENDING_PAYMENT' and d.reservation_expires_at>now()))),0)::bigint,
 min(l.expires_at) filter(where l.movement='CREDIT')
 from tazmany.cashback_ledger l join tazmany.orders o on o.id=l.order_id
 where o.is_test and o.status='PAID' and l.customer_id=uid and o.customer_id=uid and l.currency='PEN'
 and l.available_at<=now() and l.movement in ('CREDIT','REVERSAL')
 group by o.id having min(l.expires_at) filter(where l.movement='CREDIT')>now()
$$;
revoke all on function tazmany.test_credits(uuid) from public,anon,authenticated;

create function tazmany.test_balance(uid uuid) returns bigint language sql stable security invoker set search_path='' as $$
 select case when exists(select from tazmany.orders where customer_id=uid and is_test and status='REVIEW_REQUIRED')
 then 0 else greatest(0,coalesce(sum(remaining),0))::bigint end from tazmany.test_credits(uid)
$$;
revoke all on function tazmany.test_balance(uuid) from public,anon,authenticated;
CREATE OR REPLACE FUNCTION tazmany.checkout_test(action text, payload jsonb DEFAULT '{}'::jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare spend bigint:=0; needed bigint; part bigint; src record; intent tazmany.test_wallet_requests%rowtype; u uuid:=tazmany.require_user(); ord tazmany.orders%rowtype; camp tazmany.campaigns%rowtype; opt tazmany.campaign_options%rowtype; pol tazmany.commercial_policy%rowtype; req uuid; cid uuid; item_id uuid; qty integer; reserved bigint; own_qty bigint; until_at timestamptz; fresh boolean:=false;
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
 if action='wallet' then return jsonb_build_object('balance',tazmany.test_balance(u));end if;
 if action not in ('reserve','intent','cancel') or action is null then raise exception 'ACTION_NOT_AVAILABLE';end if;
 if pol.checkout_enabled or not pol.sandbox_checkout_enabled or not exists(select 1 from tazmany.payment_providers where code='MERCADO_PAGO' and enabled and sandbox) then raise exception 'SANDBOX_DISABLED';end if;
 if not exists(select 1 from tazmany.customer_details where user_id=u) or not exists(select 1 from tazmany.legal_acceptances where user_id=u and terms_version='2026-08-27' and privacy_version='2026-08-27') then raise exception 'PROFILE_REQUIRED';end if;
 perform pg_advisory_xact_lock(hashtextextended(u::text,7));
 if action='cancel' then
  select * into ord from tazmany.orders where id=(payload->>'id')::uuid and customer_id=u and is_test for update;
  if ord.id is null or ord.status<>'PENDING_PAYMENT' then raise exception 'INVALID_ORDER';end if;
  update tazmany.orders set status='CANCELLED' where id=ord.id;
  update tazmany.inventory_reservations set status='RELEASED' where order_item_id in(select id from tazmany.order_items where order_id=ord.id);
  return jsonb_build_object('status','CANCELLED');
 end if;
 req:=(payload->>'requestId')::uuid;cid:=(payload->>'campaignId')::uuid;qty:=(payload->>'quantity')::integer;
 if req is null or cid is null or qty is null or qty not between 1 and 10 then raise exception 'INVALID_QUANTITY';end if;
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
 if not exists(select from tazmany.campaign_branches cb join tazmany.branches b on b.id=cb.branch_id where cb.campaign_id=cid and b.enabled and b.merchant_id=camp.merchant_id) then raise exception 'BRANCH_REQUIRED';end if;
 if action='intent' then
  spend:=(payload->>'cashbackMinor')::bigint;
  if spend is null or spend<=0 or spend>tazmany.test_balance(u) or opt.public_minor*qty-spend<100 then raise exception 'INVALID_CASHBACK';end if;
  delete from tazmany.test_wallet_requests where customer_id=u and test_wallet_requests.until_at<now()-interval '1 day';
  insert into tazmany.test_wallet_requests(customer_id,request_id,campaign_id,quantity,amount)
  values(u,req,cid,qty,spend) on conflict do nothing;
  if not exists(select from tazmany.test_wallet_requests where customer_id=u and request_id=req and campaign_id=cid and quantity=qty and amount=spend and test_wallet_requests.until_at>now()) then raise exception 'REQUEST_CONFLICT';end if;
  return jsonb_build_object('amount',spend);
 end if;
 select * into intent from tazmany.test_wallet_requests where customer_id=u and request_id=req;
 if found then
  spend:=intent.amount;
  if intent.until_at<=now() or intent.campaign_id<>cid or intent.quantity<>qty or spend>tazmany.test_balance(u) or opt.public_minor*qty-spend<100 then raise exception 'INVALID_CASHBACK'; end if;
 end if;
 until_at:=least(now()+interval '10 minutes',camp.sales_end_at);
 insert into tazmany.orders(customer_id,currency,total_minor,cashback_used_minor,reservation_expires_at,is_test,checkout_request_id) values(u,'PEN',opt.public_minor*qty-spend,spend,until_at,true,req) returning * into ord;
 insert into tazmany.order_items(order_id,campaign_id,version_id,option_id,quantity,unit_minor,commission_basis_points,cashback_basis_points,conditions_snapshot) select ord.id,cid,camp.published_version_id,opt.id,qty,opt.public_minor,camp.commission_basis_points,pol.public_cashback_basis_points,v.snapshot->'conditions' from tazmany.campaign_versions v where v.id=camp.published_version_id returning id into item_id;
 insert into tazmany.inventory_reservations(order_item_id,expires_at) values(item_id,until_at);
 needed:=spend;
 if needed>0 then
  for src in select * from tazmany.test_credits(u) where remaining>0 order by expires,origin loop
   part:=least(src.remaining,needed);
   insert into tazmany.test_wallet_allocations values(src.origin,ord.id,part);
   needed:=needed-part;
   exit when needed=0;
  end loop;
  if needed>0 then raise exception 'INVALID_CASHBACK';end if;
 end if;
 return jsonb_build_object('id',ord.id,'created',true,'title',camp.title,'quantity',case when spend>0 then 1 else qty end,'unitMinor',case when spend>0 then ord.total_minor else opt.public_minor end,'totalMinor',ord.total_minor,'currency','PEN','expiresAt',until_at);
end $function$;

CREATE OR REPLACE FUNCTION tazmany.issue_test_entitlements()
 RETURNS trigger
 LANGUAGE plpgsql
 SET search_path TO ''
AS $function$
declare i record; valid_start timestamptz; valid_end timestamptz; credit bigint; days int;
begin
 if not new.is_test or new.status<>'PAID' or old.status='PAID' or new.paid_at is null then return new;end if;
 if not exists(select 1 from tazmany.payments p where p.order_id=new.id and p.provider='MERCADO_PAGO' and p.status='APPROVED' and p.amount_minor=new.total_minor and p.provider_currency=new.currency) then raise exception 'VERIFIED_PAYMENT_REQUIRED';end if;
 select cashback_validity_days into days from tazmany.commercial_policy where singleton;
 if new.cashback_used_minor>0 then
  if (select coalesce(sum(amount),0) from tazmany.test_wallet_allocations where spend_order=new.id)<>new.cashback_used_minor then raise exception 'INVALID_CASHBACK';end if;
  insert into tazmany.cashback_ledger(customer_id,order_id,currency,movement,amount_minor,available_at,idempotency_key)
  values(new.customer_id,new.id,new.currency,'SPEND',-new.cashback_used_minor,new.paid_at,'sandbox-spend:'||new.id);
 end if;
 for i in select oi.*,c.redemption_start_at,c.redemption_end_at,c.sandbox_only from tazmany.order_items oi join tazmany.campaigns c on c.id=oi.campaign_id where oi.order_id=new.id loop
  if not i.sandbox_only or not exists(select 1 from tazmany.inventory_reservations r where r.order_item_id=i.id and r.status='CONFIRMED') then raise exception 'TEST_RESERVATION_REQUIRED';end if;
  valid_start:=i.redemption_start_at;valid_end:=i.redemption_end_at;
  insert into tazmany.coupons(order_item_id,unit_number,public_code,valid_from,expires_at)
   select i.id,n,'TAZ-T-'||upper(replace(gen_random_uuid()::text,'-','')),valid_start,valid_end from generate_series(1,i.quantity) n
   on conflict(order_item_id,unit_number) do nothing;
  credit:=floor(new.total_minor::numeric*i.cashback_basis_points/10000)::bigint;
  if credit>0 then
   insert into tazmany.cashback_ledger(customer_id,order_id,currency,movement,amount_minor,available_at,expires_at,idempotency_key)
   values(new.customer_id,new.id,new.currency,'CREDIT',credit,new.paid_at,new.paid_at+make_interval(days=>days),'sandbox-credit:'||i.id)
   on conflict(idempotency_key) do nothing;
  end if;
 end loop;
 return new;
end $function$;

CREATE OR REPLACE FUNCTION tazmany.payment_test_ops(action text, p jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare ord tazmany.orders%rowtype; item tazmany.order_items%rowtype; opt tazmany.campaign_options%rowtype; res tazmany.inventory_reservations%rowtype; oldpay tazmany.payments%rowtype; oid uuid; ext text; st text; cur text; amt bigint; evt text; hashval text; updated timestamptz; why text; result_status text;
begin
 if jsonb_typeof(p)<>'object' or octet_length(p::text)>10000 then raise exception 'INVALID_PAYLOAD';end if;
 oid:=(p->>'orderId')::uuid;
 perform pg_advisory_xact_lock(hashtextextended(customer_id::text,7)) from tazmany.orders where id=oid and is_test;
 select * into ord from tazmany.orders where id=oid and is_test for update;
 if ord.id is null then return jsonb_build_object('ignored',true);end if;
 if action='preference' then
  if ord.status<>'PENDING_PAYMENT' or ord.reservation_expires_at<=now() or ord.preference_id is not null or coalesce(p->>'preferenceId','')='' or coalesce(p->>'checkoutUrl','') !~ '^https://(sandbox\.)?(www\.)?mercadopago\.(com|com\.pe)/' then raise exception 'INVALID_PREFERENCE';end if;
  update tazmany.orders set preference_id=p->>'preferenceId',checkout_url=p->>'checkoutUrl' where id=oid;
  return jsonb_build_object('saved',true);
 elsif action<>'reconcile' then raise exception 'ACTION_NOT_AVAILABLE';end if;
 if p->'liveMode' is distinct from 'false'::jsonb then raise exception 'LIVE_PAYMENT_FORBIDDEN';end if;
 ext:=p->>'paymentId';st:=upper(p->>'status');cur:=p->>'currency';amt:=(p->>'amountMinor')::bigint;evt:=p->>'eventId';hashval:=p->>'payloadHash';updated:=(p->>'updatedAt')::timestamptz;
 if st is null or hashval is null or ext is null or ext !~ '^[0-9]{1,30}$' or st not in ('APPROVED','PENDING','IN_PROCESS','REJECTED','CANCELLED','REFUNDED','CHARGED_BACK','AUTHORIZED','IN_MEDIATION') or cur is null or amt is null or amt<0 or evt is null or length(evt)>180 or hashval !~ '^[0-9a-f]{64}$' or updated is null then raise exception 'INVALID_PAYMENT';end if;
 perform pg_advisory_xact_lock(hashtextextended('mp:'||ext,8));
 select * into oldpay from tazmany.payments where provider='MERCADO_PAGO' and external_payment_id=ext;
 if oldpay.id is not null and oldpay.order_id<>oid then raise exception 'PAYMENT_ORDER_CONFLICT';end if;
 if oldpay.provider_updated_at is not null and oldpay.provider_updated_at>updated then return jsonb_build_object('ignored',true);end if;
 insert into tazmany.payment_webhooks(provider,event_id,payload_hash) values('MERCADO_PAGO',evt,hashval) on conflict do nothing;
 if not found then
  if not exists(select from tazmany.payment_webhooks where provider='MERCADO_PAGO' and event_id=evt and payload_hash=hashval) then raise exception 'EVENT_CONFLICT';end if;
  return jsonb_build_object('ignored',true);
 end if;
 insert into tazmany.payments(order_id,provider,external_payment_id,currency,amount_minor,status,approved_at,provider_currency,provider_updated_at)
 values(oid,'MERCADO_PAGO',ext,ord.currency,amt,st,case when st='APPROVED' then now() end,cur,updated)
 on conflict(provider,external_payment_id) do update set amount_minor=excluded.amount_minor,status=excluded.status,approved_at=coalesce(tazmany.payments.approved_at,excluded.approved_at),provider_currency=excluded.provider_currency,provider_updated_at=excluded.provider_updated_at;
 result_status:=ord.status;
 if st='APPROVED' then
  if cur<>ord.currency or amt<>ord.total_minor then why:='AMOUNT_OR_CURRENCY_MISMATCH';
  elsif ord.paid_at is not null then
   if oldpay.approved_at is null then why:='DUPLICATE_APPROVED_PAYMENT';end if;
  elsif ord.status<>'PENDING_PAYMENT' or ord.reservation_expires_at<=now() then why:='LATE_PAYMENT';
  else
   select * into item from tazmany.order_items where order_id=oid;
   select * into opt from tazmany.campaign_options where id=item.option_id for update;
   select * into res from tazmany.inventory_reservations where order_item_id=item.id for update;
   if res.id is null or res.status<>'ACTIVE' or res.expires_at<=now() or opt.stock_total-opt.stock_sold<item.quantity then why:='RESERVATION_UNAVAILABLE';
   else
    update tazmany.campaign_options set stock_sold=stock_sold+item.quantity where id=opt.id;
    update tazmany.inventory_reservations set status='CONFIRMED' where id=res.id;
    update tazmany.orders set status='PAID',paid_at=now() where id=oid;result_status:='PAID';
   end if;
  end if;
 elsif ord.paid_at is not null and st in ('REFUNDED','CHARGED_BACK','IN_MEDIATION','CANCELLED') then why:='POST_PAYMENT_REVIEW';
 end if;
 if ord.paid_at is not null and oldpay.approved_at is not null and st<>'APPROVED' then why:='POST_PAYMENT_REVIEW'; end if;
 if why is not null then
  update tazmany.orders set status='REVIEW_REQUIRED',payment_review_reason=why where id=oid;result_status:='REVIEW_REQUIRED';
  insert into tazmany.audit_log(action,entity_type,entity_id,metadata) values('TEST_PAYMENT_REVIEW','ORDER',oid::text,jsonb_build_object('reason',why,'paymentId',ext));
 end if;
 update tazmany.payment_webhooks set processed_at=now() where provider='MERCADO_PAGO' and event_id=evt;
 return jsonb_build_object('id',oid,'status',result_status,'isTest',true);
end $function$;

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
   'coupons',coalesce((select jsonb_agg(jsonb_build_object('id',q.id,'code',case when q.status='AVAILABLE' and q.order_status='PAID' and q.expires_at>now() then q.public_code else null end,'title',q.title,'merchantName',q.trade_name,'imageUrl',q.image_url,'validFrom',q.valid_from,'expiresAt',q.expires_at,'status',case when q.status='REFUNDED' then 'REFUNDED' when q.order_status<>'PAID' then 'REVIEW_REQUIRED' when q.status='AVAILABLE' and q.expires_at<=now() then 'EXPIRED' when q.status='AVAILABLE' and q.valid_from>now() then 'NOT_YET_VALID' else q.status end) order by q.expires_at) from (select c.*,o.status order_status,ca.title,ca.image_url,m.trade_name from tazmany.coupons c join tazmany.order_items i on i.id=c.order_item_id join tazmany.orders o on o.id=i.order_id join tazmany.campaigns ca on ca.id=i.campaign_id join tazmany.merchants m on m.id=ca.merchant_id where o.customer_id=u and o.is_test order by c.expires_at desc limit 100)q),'[]'::jsonb),
   'cashbackMinor',tazmany.test_balance(u),
   'orders',coalesce((select jsonb_agg(jsonb_build_object('id',q.id,'totalMinor',q.total_minor,'status',case when q.status='PENDING_PAYMENT' and q.reservation_expires_at<=now() then 'EXPIRED' else q.status end,'createdAt',q.created_at) order by q.created_at desc) from (select * from tazmany.orders where customer_id=u and is_test order by created_at desc limit 30) q),'[]'::jsonb));
 elsif action='finance' then
  if not exists(select 1 from tazmany.admin_roles where user_id=u and role in ('SUPERADMIN','FINANCE')) then raise exception 'FORBIDDEN' using errcode='42501';end if;
  from_day:=date_trunc('week',now() at time zone 'America/Lima')::date-7;to_day:=from_day+7;
  if payload->>'weekStart' is not null then from_day:=(payload->>'weekStart')::date;to_day:=from_day+7;end if;
  if extract(isodow from from_day)<>1 or from_day>date_trunc('week',now() at time zone 'America/Lima')::date or from_day<current_date-365 then raise exception 'INVALID_WEEK';end if;
  return jsonb_build_object('weekStart',from_day,'weekEndExclusive',to_day,'isTest',true,'merchants',coalesce((select jsonb_agg(to_jsonb(q) order by q."merchantName") from (
   select m.id as "merchantId",m.trade_name as "merchantName",o.currency,count(*) as "redeemedCount",sum(i.unit_minor) as "grossMinor",sum(round(i.unit_minor::numeric*i.commission_basis_points/10000)::bigint) as "commissionMinor",sum(round(round(i.unit_minor::numeric*i.commission_basis_points/10000)::bigint*0.18)) as "igvMinor",sum(i.unit_minor-round(i.unit_minor::numeric*i.commission_basis_points/10000)::bigint-round(round(i.unit_minor::numeric*i.commission_basis_points/10000)::bigint*0.18)) as "netMinor"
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
end $function$;

CREATE OR REPLACE FUNCTION tazmany.test_settlement_ops(action text, payload jsonb DEFAULT '{}'::jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare u uuid:=tazmany.require_user(); wk date; st tazmany.settlements%rowtype; rec record; mid uuid; finance boolean; result jsonb;
begin
 finance:=exists(select 1 from tazmany.admin_roles where user_id=u and role in ('SUPERADMIN','FINANCE'));
 if jsonb_typeof(payload)<>'object' or octet_length(payload::text)>2000 then raise exception 'INVALID_PAYLOAD';end if;
 if action='merchant' then
  select m.id into mid from tazmany.merchants m join tazmany.merchant_members mm on mm.merchant_id=m.id where mm.user_id=u and mm.enabled and mm.role='MERCHANT_OWNER' and m.onboarding_status in ('PENDIENTE_VERIFICACION','OBSERVADO','APROBADO','ACTIVO') order by m.id limit 1;
  if mid is null then raise exception 'FORBIDDEN' using errcode='42501';end if;
 elsif not finance then raise exception 'FORBIDDEN' using errcode='42501';end if;
 wk:=coalesce((payload->>'weekStart')::date,date_trunc('week',now() at time zone 'America/Lima')::date);
 if extract(isodow from wk)<>1 or wk>date_trunc('week',now() at time zone 'America/Lima')::date or wk<current_date-365 then raise exception 'INVALID_WEEK';end if;
 if action='generate' then
  perform pg_advisory_xact_lock(hashtextextended('sandbox-settlement:'||wk::text,0));
  for rec in select r.id redemption_id,ca.merchant_id,o.currency,i.unit_minor,round(i.unit_minor::numeric*i.commission_basis_points/10000)::bigint commission
   from tazmany.coupon_redemptions r join tazmany.coupons c on c.id=r.coupon_id join tazmany.order_items i on i.id=c.order_item_id join tazmany.orders o on o.id=i.order_id join tazmany.campaigns ca on ca.id=i.campaign_id
   where o.is_test and ca.sandbox_only and o.status='PAID' and c.status='REDEEMED' and r.reversed_at is null and (r.redeemed_at at time zone 'America/Lima')::date>=wk and (r.redeemed_at at time zone 'America/Lima')::date<wk+7 and not exists(select 1 from tazmany.settlement_items si where si.redemption_id=r.id) order by o.id,r.id for update of o loop
   insert into tazmany.settlements(merchant_id,currency,period_start,period_end,status,is_test) values(rec.merchant_id,rec.currency,wk,wk+7,'DRAFT',true) on conflict(merchant_id,currency,period_start,is_test) do nothing;
   select * into st from tazmany.settlements where merchant_id=rec.merchant_id and currency=rec.currency and period_start=wk and is_test for update;
   if st.status='DRAFT' then insert into tazmany.settlement_items(settlement_id,redemption_id,gross_minor,commission_minor) values(st.id,rec.redemption_id,rec.unit_minor,rec.commission) on conflict(redemption_id) do nothing;end if;
  end loop;
  insert into tazmany.audit_log(actor_id,action,entity_type,entity_id,metadata) values(u,'TEST_SETTLEMENT_GENERATE','SETTLEMENT',wk::text,'{}');
 elsif action in ('review','simulate_paid') then
  select * into st from tazmany.settlements where id=(payload->>'id')::uuid and is_test;
  if st.period_end>(now() at time zone 'America/Lima')::date then raise exception 'WEEK_STILL_OPEN'; end if;
  if st.id is null then raise exception 'INVALID_SETTLEMENT';end if;
  perform pg_advisory_xact_lock(hashtextextended('sandbox-settlement:'||st.period_start::text,0));
  perform o.id from tazmany.settlement_items si join tazmany.coupon_redemptions r on r.id=si.redemption_id join tazmany.coupons c on c.id=r.coupon_id join tazmany.order_items i on i.id=c.order_item_id join tazmany.orders o on o.id=i.order_id where si.settlement_id=st.id order by o.id for update of o;
  select * into st from tazmany.settlements where id=st.id for update;
  if (action='review' and st.status<>'DRAFT') or (action='simulate_paid' and st.status<>'REVIEWED') or not exists(select 1 from tazmany.settlement_items where settlement_id=st.id) then raise exception 'INVALID_SETTLEMENT';end if;
  if exists(select 1 from tazmany.settlement_items si join tazmany.coupon_redemptions r on r.id=si.redemption_id join tazmany.coupons c on c.id=r.coupon_id join tazmany.order_items i on i.id=c.order_item_id join tazmany.orders o on o.id=i.order_id where si.settlement_id=st.id and (not o.is_test or o.status<>'PAID' or c.status<>'REDEEMED' or r.reversed_at is not null)) then raise exception 'SETTLEMENT_REVIEW_REQUIRED';end if;
  if action='review' then update tazmany.settlements set status='REVIEWED',reviewed_at=now() where id=st.id;else update tazmany.settlements set status='PAID',paid_at=now(),reference='SIMULACION-'||st.id::text where id=st.id;end if;
  insert into tazmany.audit_log(actor_id,action,entity_type,entity_id,metadata) values(u,'TEST_SETTLEMENT_'||upper(action),'SETTLEMENT',st.id::text,'{}');
  wk:=st.period_start;
 elsif action not in ('list','merchant') then raise exception 'ACTION_NOT_AVAILABLE';end if;
 select coalesce(jsonb_agg(to_jsonb(q) order by q."merchantName"),'[]'::jsonb) into result from (
 select s.id,m.trade_name "merchantName",s.currency,s.status,s.period_start "weekStart",s.period_end "weekEndExclusive",s.reference,count(si.redemption_id) "redeemedCount",coalesce(sum(si.gross_minor),0) "grossMinor",coalesce(sum(si.commission_minor),0) "commissionMinor",coalesce(sum(si.gross_minor-si.commission_minor-round(si.commission_minor*0.18)),0) "netMinor",sum(round(si.commission_minor*0.18)) "igvMinor",bool_or(o.status<>'PAID' or c.status<>'REDEEMED' or r.reversed_at is not null) "requiresReview"
 from tazmany.settlements s join tazmany.merchants m on m.id=s.merchant_id join tazmany.settlement_items si on si.settlement_id=s.id join tazmany.coupon_redemptions r on r.id=si.redemption_id join tazmany.coupons c on c.id=r.coupon_id join tazmany.order_items i on i.id=c.order_item_id join tazmany.orders o on o.id=i.order_id where s.is_test and s.period_start=wk and (action<>'merchant' or s.merchant_id=mid) group by s.id,m.trade_name) q;
 return jsonb_build_object('weekStart',wk,'isTest',true,'settlements',result);
end $function$;
create function tazmany.test_finance(action text,payload jsonb) returns jsonb
language plpgsql security definer set search_path='' as $$
declare
 u uuid:=tazmany.require_user(); o tazmany.orders%rowtype; i tazmany.order_items%rowtype;
 rid uuid; n int; old_n int; gross bigint; reversal bigint; reason text; report jsonb; prior tazmany.test_adjustments%rowtype;
begin
 if not exists(select from tazmany.admin_roles where user_id=u and role in ('SUPERADMIN','FINANCE'))
 then raise exception 'FORBIDDEN' using errcode='42501'; end if;
 if action='report' then
  select coalesce(jsonb_agg(to_jsonb(q) order by q.created desc),'[]') into report from (
   select ord.id,ord.created_at created,ord.status,ord.total_minor paid_due,ord.cashback_used_minor wallet,
    coalesce(p.approved,0) approved,coalesce(p.cnt,0) payments,coalesce(a.returned,0) returned,
    coalesce(a.wallet_return,0) wallet_return,ca.title,m.trade_name merchant,line_item.quantity,
    (select count(*) from tazmany.coupons c where c.order_item_id=line_item.id and c.status='AVAILABLE') available,
    line_item.unit_minor price,line_item.commission_basis_points commission_bp,
    (select count(*) from tazmany.coupons c where c.order_item_id=line_item.id and c.status='REDEEMED') redeemed,
    case when ord.status='REVIEW_REQUIRED' or coalesce(p.cnt,0)>1 then 'REVIEW'
     when ord.status='REFUNDED' then 'SIMULATED_REFUND'
     when ord.status='PAID' and p.cnt=1 and p.approved=ord.total_minor and p.same_currency
      and line_item.unit_minor*line_item.quantity=ord.total_minor+ord.cashback_used_minor
       then case when a.returned>0 then 'PARTIAL_REFUND' else 'MATCH' end
     when ord.status='PAID' or p.cnt>0 then 'REVIEW'
     when ord.status='PENDING_PAYMENT' and ord.reservation_expires_at<now() then 'EXPIRED'
     else ord.status end reconciliation
   from tazmany.orders ord join tazmany.order_items line_item on line_item.order_id=ord.id
   join tazmany.campaigns ca on ca.id=line_item.campaign_id join tazmany.merchants m on m.id=ca.merchant_id
   left join lateral (select sum(amount_minor) approved,count(*) cnt,bool_and(provider_currency=ord.currency) same_currency
     from tazmany.payments where order_id=ord.id and status='APPROVED' and provider='MERCADO_PAGO') p on true
   left join lateral (select sum(gross-wallet_return) returned,sum(wallet_return) wallet_return
     from tazmany.test_adjustments where order_id=ord.id and kind='refund') a on true
   where ord.is_test and ca.sandbox_only and ord.currency='PEN'
   order by ord.created_at desc,ord.id limit 500
  ) q;
  return jsonb_build_object('isTest',true,'orders',report);
 end if;
 if action is null or action not in ('refund','chargeback') or not exists(select from tazmany.commercial_policy
 where singleton and not checkout_enabled and sandbox_checkout_enabled) then raise exception 'INVALID_ACTION';end if;
 rid:=(payload->>'requestId')::uuid; reason:=trim(payload->>'reason'); n:=(payload->>'units')::integer;
 if rid is null or n is null or n<1 or reason is null or length(reason) not between 4 and 200 then raise exception 'INVALID_ADJUSTMENT';end if;
 perform pg_advisory_xact_lock(hashtextextended(customer_id::text,7)) from tazmany.orders where id=(payload->>'id')::uuid and is_test;
 select * into strict o from tazmany.orders where id=(payload->>'id')::uuid and is_test and currency='PEN' for update;
 select * into prior from tazmany.test_adjustments where id=rid;
 if found then
  if prior.actor<>u or prior.kind<>action or prior.order_id<>o.id or prior.units<>n or prior.reason<>reason then raise exception 'REQUEST_CONFLICT';end if;
  return jsonb_build_object('id',rid,'duplicate',true);
 end if;
 select oi.* into strict i from tazmany.order_items oi join tazmany.campaigns ca on ca.id=oi.campaign_id where oi.order_id=o.id and ca.sandbox_only;
 if o.status<>'PAID' or n>i.quantity or not exists(select from tazmany.payments where order_id=o.id and status='APPROVED'
  and provider_currency='PEN' and amount_minor=o.total_minor and provider='MERCADO_PAGO') then raise exception 'INVALID_ORDER';end if;
 gross:=i.unit_minor*n;
 if action='chargeback' then
  if n<>i.quantity then raise exception 'INVALID_ADJUSTMENT';end if;
  update tazmany.orders set status='REVIEW_REQUIRED',payment_review_reason='SIMULATED_CHARGEBACK' where id=o.id;
 else
  select count(*) into old_n from tazmany.coupons where order_item_id=i.id and status='REFUNDED';
  if (select count(*) from tazmany.coupons where order_item_id=i.id and status='AVAILABLE')<n
   or (o.cashback_used_minor>0 and n<>i.quantity) then raise exception 'REFUND_UNAVAILABLE';end if;
  if exists(select from tazmany.test_wallet_allocations a join tazmany.orders d on d.id=a.spend_order
    where a.source_order=o.id and (d.status in ('PAID','REVIEW_REQUIRED') or (d.status='PENDING_PAYMENT' and d.reservation_expires_at>now())))
    then raise exception 'CREDIT_IN_USE';end if;
  update tazmany.coupons set status='REFUNDED' where id in(select id from tazmany.coupons where order_item_id=i.id
   and status='AVAILABLE' order by unit_number desc limit n for update);
  update tazmany.campaign_options set stock_sold=stock_sold-n where id=i.option_id;
  select coalesce(sum(amount_minor),0) into reversal from tazmany.cashback_ledger where order_id=o.id and movement in ('CREDIT','REVERSAL');
  reversal:=reversal-floor(greatest(0,o.total_minor-i.unit_minor*(old_n+n))*i.cashback_basis_points::numeric/10000);
  if reversal>0 then
   insert into tazmany.cashback_ledger(customer_id,order_id,currency,movement,amount_minor,idempotency_key)
    values(o.customer_id,o.id,'PEN','REVERSAL',-reversal,'sandbox-refund:'||rid);
  end if;
  if old_n+n=i.quantity then update tazmany.orders set status='REFUNDED' where id=o.id;end if;
 end if;
 insert into tazmany.test_adjustments(id,order_id,actor,kind,units,gross,wallet_return,reason)
 values(rid,o.id,u,action,n,gross,case when action='refund' then o.cashback_used_minor else 0 end,reason);
 insert into tazmany.audit_log(actor_id,action,entity_type,entity_id,metadata)
 values(u,'TEST_'||upper(action),'ORDER',o.id::text,jsonb_build_object('adjustment',rid,'units',n,'gross',gross));
 return jsonb_build_object('id',rid,'isTest',true,'gross',gross);
end $$;
revoke all on function tazmany.test_finance(text,jsonb) from public,anon,authenticated;
grant execute on function tazmany.test_finance(text,jsonb) to authenticated;
create function public.tazmany_test_finance(action text,payload jsonb) returns jsonb language sql security invoker set search_path=''
as $$select tazmany.test_finance(action,payload)$$;
revoke all on function public.tazmany_test_finance(text,jsonb) from public,anon,authenticated;
grant execute on function public.tazmany_test_finance(text,jsonb) to authenticated;
