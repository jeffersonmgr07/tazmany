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
