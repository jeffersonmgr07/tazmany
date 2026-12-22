begin;
do $fixture$
declare t text; f text;
begin
 foreach t in array string_to_array('admin_roles merchant_members merchants branches orders order_items campaigns campaign_versions campaign_options campaign_branches commercial_policy payment_providers payments payment_webhooks inventory_reservations coupons coupon_redemptions customer_details legal_acceptances settlements settlement_items cashback_ledger test_adjustments test_wallet_requests test_wallet_allocations audit_log',' ') loop
  execute format('create temp table %I (like tazmany.%I including all) on commit drop',t,t);
 end loop;
 create temporary table fixture_actor(id uuid) on commit drop;
 create function pg_temp.require_user() returns uuid language sql as 'select id from pg_temp.fixture_actor';
 foreach t in array string_to_array('test_credits test_balance checkout_test issue_test_entitlements payment_test_ops test_coupon_ops test_settlement_ops test_finance',' ') loop
  select pg_get_functiondef(p.oid) into strict f from pg_proc p where p.pronamespace='tazmany'::regnamespace and proname=t;
  execute replace(replace(f,'tazmany.','pg_temp.'),'SECURITY DEFINER','SECURITY INVOKER');
 end loop;
 create trigger entitlements after update of status on pg_temp.orders for each row execute function pg_temp.issue_test_entitlements();
end $fixture$;
do $test$
declare
 buyer uuid:=gen_random_uuid(); owner_id uuid:=gen_random_uuid(); mid uuid:=gen_random_uuid(); cid uuid:=gen_random_uuid();
 bid uuid:=gen_random_uuid(); vid uuid:=gen_random_uuid(); req jsonb; p jsonb; d jsonb; oid uuid; oid2 uuid; cp text;
 wk date:=date_trunc('week',now() at time zone 'America/Lima')::date-7; sid uuid;
begin
 insert into pg_temp.fixture_actor values(buyer);
 insert into pg_temp.admin_roles values(buyer,'SUPERADMIN');
 insert into pg_temp.customer_details(user_id,first_name,last_name,phone_e164,phone_country_iso) values(buyer,'Test','Test','+51900000000','PE');
 insert into pg_temp.legal_acceptances(user_id,terms_version,privacy_version) values(buyer,'2026-08-27','2026-08-27');
 insert into pg_temp.commercial_policy(checkout_enabled,sandbox_checkout_enabled) values(false,true);
 insert into pg_temp.payment_providers values('MERCADO_PAGO',true,true);
 insert into pg_temp.merchants(id,trade_name,legal_name,city_id,onboarding_status) values(mid,'Test','Test','city-cusco','APROBADO');
 insert into pg_temp.merchant_members(merchant_id,user_id,role) values(mid,owner_id,'MERCHANT_OWNER');
 insert into pg_temp.branches(id,merchant_id,city_id,name,address) values(bid,mid,'city-cusco','Prueba','Prueba');
 insert into pg_temp.campaigns(id,merchant_id,city_id,category_id,currency,title,status,sales_start_at,sales_end_at,redemption_start_at,redemption_end_at,published_version_id,sandbox_only)
 values(cid,mid,'city-cusco','cat-fun','PEN','Test','ACTIVA',now()-interval '14 days',now()+interval '2 days',now()-interval '14 days',now()+interval '3 days',vid,true);
 insert into pg_temp.campaign_versions(id,campaign_id,version_number,snapshot,status,approved_by,approved_at)
 values(vid,cid,1,'{"conditions":{}}','APPROVED',buyer,now());
 insert into pg_temp.campaign_options(campaign_id,name,regular_minor,public_minor,club_minor,stock_total,max_per_customer) values(cid,'Test',400,300,300,20,10);
 insert into pg_temp.campaign_branches(campaign_id,branch_id,merchant_id) values(cid,bid,mid);
 req:=jsonb_build_object('campaignId',cid,'quantity',1,'requestId',gen_random_uuid());
 oid:=(pg_temp.checkout_test('reserve',req)->>'id')::uuid;
 p:=jsonb_build_object('orderId',oid,'liveMode',false,'paymentId','100','status','approved','currency','PEN','amountMinor',300,'eventId','e1','payloadHash',repeat('a',64),'updatedAt',now());
 begin perform pg_temp.payment_test_ops('reconcile',p||'{"liveMode":true}');raise exception 'LIVE_ACCEPTED';
 exception when others then if sqlerrm<>'LIVE_PAYMENT_FORBIDDEN' then raise;end if;end;
 perform pg_temp.payment_test_ops('reconcile',p);
 perform pg_temp.payment_test_ops('reconcile',p);
 if (select count(*) from pg_temp.coupons)<>1 or pg_temp.test_balance(buyer)<>3 then raise exception 'ISSUANCE';end if;
 select public_code into strict cp from pg_temp.coupons;
 update pg_temp.fixture_actor set id=owner_id;
 begin perform pg_temp.test_finance('report','{}');raise exception 'MERCHANT_FINANCE';
 exception when insufficient_privilege then null;end;
 perform pg_temp.test_coupon_ops('redeem',jsonb_build_object('code',cp,'branchId',bid));
 begin perform pg_temp.test_coupon_ops('redeem',jsonb_build_object('code',cp,'branchId',bid));raise exception 'DOUBLE_REDEEM';
 exception when others then if sqlerrm<>'COUPON_NOT_VALID' then raise;end if;end;
 update pg_temp.fixture_actor set id=buyer;
 update pg_temp.coupon_redemptions set redeemed_at=(wk+1)::timestamp at time zone 'America/Lima';
 d:=pg_temp.test_settlement_ops('generate',jsonb_build_object('weekStart',wk))->'settlements'->0;
 if d->>'netMinor' is distinct from '265' or d->>'igvMinor' is distinct from '5' or d->>'commissionMinor' is distinct from '30' then raise exception 'SETTLEMENT %',d;end if;
 sid:=(d->>'id')::uuid;
 perform pg_temp.test_settlement_ops('review',jsonb_build_object('id',sid));
 perform pg_temp.test_settlement_ops('simulate_paid',jsonb_build_object('id',sid));
 req:=req||jsonb_build_object('requestId',gen_random_uuid(),'cashbackMinor',3);
 perform pg_temp.checkout_test('intent',req);
 d:=pg_temp.checkout_test('reserve',req);
 if d->>'unitMinor' is distinct from '297' or pg_temp.test_balance(buyer)<>0 then raise exception 'WALLET';end if;
 perform pg_temp.checkout_test('cancel',d);
 if pg_temp.test_balance(buyer)<>3 then raise exception 'CANCEL';end if;
 req:=req||jsonb_build_object('requestId',gen_random_uuid());
 perform pg_temp.checkout_test('intent',req);
 oid2:=(pg_temp.checkout_test('reserve',req)->>'id')::uuid;
 perform pg_temp.payment_test_ops('reconcile',p||jsonb_build_object('orderId',oid2,'eventId','e2','paymentId','101','amountMinor',297));
 if pg_temp.test_balance(buyer)<>2 then raise exception 'CREDIT_NET';end if;
 req:=jsonb_build_object('id',oid2,'requestId',gen_random_uuid(),'units',1,'reason','test credit');
 perform pg_temp.test_finance('refund',req);
 perform pg_temp.test_finance('refund',req);
 if pg_temp.test_balance(buyer)<>3 then raise exception 'RESTORE';end if;
 oid2:=(pg_temp.checkout_test('reserve',jsonb_build_object('campaignId',cid,'quantity',2,'requestId',gen_random_uuid()))->>'id')::uuid;
 perform pg_temp.payment_test_ops('reconcile',p||jsonb_build_object('orderId',oid2,'eventId','e3','paymentId','102','amountMinor',600));
 perform pg_temp.test_finance('refund',req||jsonb_build_object('id',oid2,'requestId',gen_random_uuid()));
 if pg_temp.test_balance(buyer)<>6 then raise exception 'PARTIAL';end if;
 perform pg_temp.test_finance('chargeback',req||jsonb_build_object('id',oid,'requestId',gen_random_uuid()));
 if pg_temp.test_balance(buyer)<>0 then raise exception 'FREEZE';end if;
 d:=pg_temp.test_finance('report','{}');
 if jsonb_array_length(d->'orders')<>4 then raise exception 'REPORT';end if;
end $test$;
select 'ok' as result;
rollback;
