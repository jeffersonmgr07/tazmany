begin;
alter table tazmany.settlements add column is_test boolean not null default false,add column generated_at timestamptz not null default now(),add column reviewed_at timestamptz,add column paid_at timestamptz,add column reference text;
alter table tazmany.settlements drop constraint settlements_merchant_id_currency_period_start_key;
alter table tazmany.settlements add unique(merchant_id,currency,period_start,is_test);
create function tazmany.test_settlement_ops(action text,payload jsonb default '{}'::jsonb) returns jsonb language plpgsql security definer set search_path='' as $$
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
 select s.id,m.trade_name "merchantName",s.currency,s.status,s.period_start "weekStart",s.period_end "weekEndExclusive",s.reference,count(si.redemption_id) "redeemedCount",coalesce(sum(si.gross_minor),0) "grossMinor",coalesce(sum(si.commission_minor),0) "commissionMinor",coalesce(sum(si.gross_minor-si.commission_minor),0) "netMinor",bool_or(o.status<>'PAID' or c.status<>'REDEEMED' or r.reversed_at is not null) "requiresReview"
 from tazmany.settlements s join tazmany.merchants m on m.id=s.merchant_id join tazmany.settlement_items si on si.settlement_id=s.id join tazmany.coupon_redemptions r on r.id=si.redemption_id join tazmany.coupons c on c.id=r.coupon_id join tazmany.order_items i on i.id=c.order_item_id join tazmany.orders o on o.id=i.order_id where s.is_test and s.period_start=wk and (action<>'merchant' or s.merchant_id=mid) group by s.id,m.trade_name) q;
 return jsonb_build_object('weekStart',wk,'isTest',true,'settlements',result);
end $$;
revoke all on function tazmany.test_settlement_ops(text,jsonb) from public,anon,authenticated;
grant execute on function tazmany.test_settlement_ops(text,jsonb) to authenticated;
create function public.tazmany_test_settlement_ops(action text,payload jsonb default '{}'::jsonb) returns jsonb language sql security invoker set search_path='' as $$select tazmany.test_settlement_ops(action,payload)$$;
revoke all on function public.tazmany_test_settlement_ops(text,jsonb) from public,anon,authenticated;
grant execute on function public.tazmany_test_settlement_ops(text,jsonb) to authenticated;
commit;
