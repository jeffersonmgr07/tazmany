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
