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

