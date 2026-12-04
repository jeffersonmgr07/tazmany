begin;
alter table tazmany.commercial_policy add column sandbox_checkout_enabled boolean not null default false;
alter table tazmany.orders add column is_test boolean not null default false, add column checkout_request_id uuid, add column checkout_url text, add column preference_id text, add column paid_at timestamptz, add column payment_review_reason text;
create unique index orders_test_request_unique on tazmany.orders(customer_id,checkout_request_id) where checkout_request_id is not null;
create unique index orders_mp_preference_unique on tazmany.orders(preference_id) where preference_id is not null;
alter table tazmany.payments add column provider_currency text, add column provider_updated_at timestamptz;
create function tazmany.checkout_test(action text,payload jsonb default '{}'::jsonb) returns jsonb
language plpgsql security definer set search_path='' as $$
declare u uuid:=tazmany.require_user(); ord tazmany.orders%rowtype; camp tazmany.campaigns%rowtype; opt tazmany.campaign_options%rowtype; pol tazmany.commercial_policy%rowtype; req uuid; cid uuid; item_id uuid; qty integer; reserved bigint; own_qty bigint; until_at timestamptz; fresh boolean:=false;
begin
 if jsonb_typeof(payload)<>'object' or octet_length(payload::text)>2000 then raise exception 'INVALID_PAYLOAD';end if;
 if action='status' then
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
 if camp.id is null or camp.status not in ('ACTIVA','PROGRAMADA') or camp.currency<>'PEN' or camp.sales_start_at>now() or camp.sales_end_at<=now()+interval '2 minutes' or not exists(select 1 from tazmany.merchants where id=camp.merchant_id and onboarding_status in ('APROBADO','ACTIVO')) or not exists(select 1 from tazmany.campaign_versions where id=camp.published_version_id and campaign_id=cid and status='APPROVED') then raise exception 'OFFER_NOT_AVAILABLE';end if;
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
end $$;
revoke all on function tazmany.checkout_test(text,jsonb) from public,anon,authenticated;
grant execute on function tazmany.checkout_test(text,jsonb) to authenticated;
create function public.tazmany_checkout_test(action text,payload jsonb default '{}'::jsonb) returns jsonb language sql security invoker set search_path='' as $$select tazmany.checkout_test(action,payload)$$;
revoke all on function public.tazmany_checkout_test(text,jsonb) from public,anon,authenticated;
grant execute on function public.tazmany_checkout_test(text,jsonb) to authenticated;
-- Only trusted Edge Functions can store a preference or an independently verified payment.
create function tazmany.payment_test_ops(action text,p jsonb) returns jsonb language plpgsql security definer set search_path='' as $$
declare ord tazmany.orders%rowtype; item tazmany.order_items%rowtype; opt tazmany.campaign_options%rowtype; res tazmany.inventory_reservations%rowtype; oldpay tazmany.payments%rowtype; oid uuid; ext text; st text; cur text; amt bigint; evt text; hashval text; updated timestamptz; why text; result_status text;
begin
 if jsonb_typeof(p)<>'object' or octet_length(p::text)>10000 then raise exception 'INVALID_PAYLOAD';end if;
 oid:=(p->>'orderId')::uuid;
 select * into ord from tazmany.orders where id=oid and is_test for update;
 if ord.id is null then return jsonb_build_object('ignored',true);end if;
 if action='preference' then
  if ord.status<>'PENDING_PAYMENT' or ord.reservation_expires_at<=now() or ord.preference_id is not null or coalesce(p->>'preferenceId','')='' or coalesce(p->>'checkoutUrl','') !~ '^https://(sandbox\.)?(www\.)?mercadopago\.(com|com\.pe)/' then raise exception 'INVALID_PREFERENCE';end if;
  update tazmany.orders set preference_id=p->>'preferenceId',checkout_url=p->>'checkoutUrl' where id=oid;
  return jsonb_build_object('saved',true);
 elsif action<>'reconcile' then raise exception 'ACTION_NOT_AVAILABLE';end if;
 if p->'liveMode' is distinct from 'false'::jsonb then raise exception 'LIVE_PAYMENT_FORBIDDEN';end if;
 ext:=p->>'paymentId';st:=upper(p->>'status');cur:=p->>'currency';amt:=(p->>'amountMinor')::bigint;evt:=p->>'eventId';hashval:=p->>'payloadHash';updated:=(p->>'updatedAt')::timestamptz;
 if ext is null or ext !~ '^[0-9]{1,30}$' or st not in ('APPROVED','PENDING','IN_PROCESS','REJECTED','CANCELLED','REFUNDED','CHARGED_BACK','AUTHORIZED','IN_MEDIATION') or cur is null or amt is null or amt<0 or evt is null or length(evt)>180 or hashval !~ '^[0-9a-f]{64}$' or updated is null then raise exception 'INVALID_PAYMENT';end if;
 perform pg_advisory_xact_lock(hashtextextended('mp:'||ext,8));
 select * into oldpay from tazmany.payments where provider='MERCADO_PAGO' and external_payment_id=ext;
 if oldpay.id is not null and oldpay.order_id<>oid then raise exception 'PAYMENT_ORDER_CONFLICT';end if;
 if oldpay.provider_updated_at is not null and oldpay.provider_updated_at>updated then return jsonb_build_object('ignored',true);end if;
 insert into tazmany.payment_webhooks(provider,event_id,payload_hash) values('MERCADO_PAGO',evt,hashval) on conflict do nothing;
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
 if why is not null then
  update tazmany.orders set status='REVIEW_REQUIRED',payment_review_reason=why where id=oid;result_status:='REVIEW_REQUIRED';
  insert into tazmany.audit_log(action,entity_type,entity_id,metadata) values('TEST_PAYMENT_REVIEW','ORDER',oid::text,jsonb_build_object('reason',why,'paymentId',ext));
 end if;
 update tazmany.payment_webhooks set processed_at=now() where provider='MERCADO_PAGO' and event_id=evt;
 return jsonb_build_object('id',oid,'status',result_status,'isTest',true);
end $$;
revoke all on function tazmany.payment_test_ops(text,jsonb) from public,anon,authenticated;
grant execute on function tazmany.payment_test_ops(text,jsonb) to service_role;
create function public.tazmany_payment_test_ops(action text,p jsonb) returns jsonb language sql security invoker set search_path='' as $$select tazmany.payment_test_ops(action,p)$$;
revoke all on function public.tazmany_payment_test_ops(text,jsonb) from public,anon,authenticated;
grant execute on function public.tazmany_payment_test_ops(text,jsonb) to service_role;
commit;
