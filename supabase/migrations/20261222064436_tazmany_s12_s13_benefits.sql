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

