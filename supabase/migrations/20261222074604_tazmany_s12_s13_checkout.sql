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

