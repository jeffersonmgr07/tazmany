-- Draft foundation for a NEW dedicated Tazmany project only.
-- Not applied. Do not run against Pacha Eats or the existing production backend.
begin;
create schema tazmany;
revoke all on schema tazmany from public, anon, authenticated;
grant usage on schema tazmany to service_role;
set local search_path = tazmany, pg_catalog;
create table currencies (
 code text primary key check(code ~ '^[A-Z]{3}$'),
 minor_units smallint not null check(minor_units between 0 and 4)
);
create table countries (
 code text primary key check(code ~ '^[A-Z]{2}$'), name text not null,
 currency text not null references currencies, locale text not null,
 time_zone text not null, enabled boolean not null default false
);
create table cities (
 id text primary key, country_code text not null references countries,
 name text not null, department text, latitude numeric check(latitude between -90 and 90),
 longitude numeric check(longitude between -180 and 180), enabled boolean not null default true
);
create table districts (
 id text primary key, city_id text not null references cities, name text not null, ubigeo text unique
);
create table profiles (
 id uuid primary key references auth.users(id) on delete restrict,
 legacy_id text unique, display_name text not null default '',
 primary_city_id text references cities, locale text not null default 'es-PE',
 created_at timestamptz not null default now()
);
create table admin_roles (
 user_id uuid references profiles on delete restrict, role text not null check(role in ('SUPERADMIN','ADMIN','KYC_REVIEWER','MODERATOR','FINANCE','SUPPORT','AUDITOR')),
 primary key(user_id,role)
);
create table city_preferences (
 user_id uuid references profiles, city_id text references cities,
 priority integer not null check(priority between 0 and 29),
 primary key(user_id,city_id), unique(user_id,priority)
);
create table categories (
 id text primary key, name text not null, slug text not null unique,
 icon text not null default 'all', sort_order integer not null default 0, enabled boolean not null default true
);
create table merchants (
 id uuid primary key default gen_random_uuid(), legacy_id text unique,
 trade_name text not null, legal_name text not null, city_id text not null references cities,
 category_id text references categories, description text not null default '',
 onboarding_status text not null default 'BORRADOR' check(onboarding_status in ('BORRADOR','PENDIENTE_VERIFICACION','OBSERVADO','APROBADO','ACTIVO','SUSPENDIDO','DADO_DE_BAJA')),
 reviewed_by uuid references profiles, reviewed_at timestamptz,
 created_at timestamptz not null default now()
);
create table merchant_members (
 merchant_id uuid references merchants, user_id uuid references profiles,
 role text not null check(role in ('MERCHANT_OWNER','MERCHANT_ADMIN','CAMPAIGN_MANAGER','BRANCH_ADMIN','CASHIER','MERCHANT_FINANCE_READ')),
 enabled boolean not null default true, primary key(merchant_id,user_id)
);
create table branches (
 id uuid primary key default gen_random_uuid(), legacy_id text unique,
 merchant_id uuid not null references merchants, city_id text not null references cities,
 district_id text references districts, name text not null, address text not null,
 enabled boolean not null default true, unique(id,merchant_id)
);
create table merchant_documents (
 id uuid primary key default gen_random_uuid(), merchant_id uuid not null references merchants,
 document_type text not null, storage_path text not null unique, document_hash text,
 review_status text not null default 'PENDING', created_at timestamptz not null default now()
);
create table campaigns (
 id uuid primary key default gen_random_uuid(), legacy_id text unique,
 merchant_id uuid not null references merchants, city_id text not null references cities,
 category_id text not null references categories, currency text not null references currencies,
 title text not null, summary text not null default '', description text not null default '', image_url text,
 status text not null default 'BORRADOR' check(status in ('BORRADOR','ENVIADA_A_REVISION','CAMBIOS_SOLICITADOS','RECHAZADA','PROGRAMADA','ACTIVA','PAUSADA','AGOTADA','FINALIZADA','ARCHIVADA')),
 pause_source text check(pause_source in ('MERCHANT','ADMIN')),
 sales_start_at timestamptz not null, sales_end_at timestamptz not null,
 redemption_start_at timestamptz not null, redemption_end_at timestamptz not null,
 commission_basis_points integer not null default 1000 check(commission_basis_points between 0 and 10000),
 created_at timestamptz not null default now(),
 check(sales_end_at > sales_start_at and redemption_end_at > redemption_start_at and redemption_end_at >= sales_end_at),
 unique(id,merchant_id), unique(id,currency)
);
create table campaign_versions (
 id uuid primary key default gen_random_uuid(), campaign_id uuid not null references campaigns,
 version_number integer not null check(version_number > 0), snapshot jsonb not null,
 status text not null check(status in ('DRAFT','SUBMITTED','APPROVED','REJECTED')),
 approved_by uuid references profiles, approved_at timestamptz,
 unique(campaign_id,version_number), unique(id,campaign_id),
 check(status <> 'APPROVED' or (approved_by is not null and approved_at is not null))
);
alter table campaigns add column published_version_id uuid;
alter table campaigns add foreign key(published_version_id,id) references campaign_versions(id,campaign_id);
create table campaign_options (
 id uuid primary key default gen_random_uuid(), campaign_id uuid not null references campaigns,
 name text not null, regular_minor bigint not null check(regular_minor > 0),
 public_minor bigint not null check(public_minor > 0), club_minor bigint not null check(club_minor > 0),
 stock_total integer not null check(stock_total >= 0), stock_sold integer not null default 0,
 max_per_customer integer not null default 1 check(max_per_customer > 0),
 enabled boolean not null default true, unique(id,campaign_id),
 check(club_minor <= public_minor and public_minor < regular_minor and stock_sold between 0 and stock_total)
);
create table campaign_branches (
 campaign_id uuid not null, branch_id uuid not null, merchant_id uuid not null,
 primary key(campaign_id,branch_id),
 foreign key(campaign_id,merchant_id) references campaigns(id,merchant_id),
 foreign key(branch_id,merchant_id) references branches(id,merchant_id)
);
create table orders (
 id uuid primary key default gen_random_uuid(), legacy_id text unique,
 customer_id uuid not null references profiles, currency text not null references currencies,
 total_minor bigint not null check(total_minor >= 0),
 cashback_used_minor bigint not null default 0 check(cashback_used_minor >= 0),
 status text not null default 'PENDING_PAYMENT' check(status in ('PENDING_PAYMENT','PAID','CANCELLED','EXPIRED','REFUNDED','REVIEW_REQUIRED')),
 reservation_expires_at timestamptz not null, created_at timestamptz not null default now(),
 unique(id,currency), unique(id,customer_id)
);
create table order_items (
 id uuid primary key default gen_random_uuid(), order_id uuid not null references orders,
 campaign_id uuid not null references campaigns, version_id uuid not null, option_id uuid not null,
 quantity integer not null check(quantity > 0), unit_minor bigint not null check(unit_minor > 0),
 commission_basis_points integer not null check(commission_basis_points between 0 and 10000),
 cashback_basis_points integer not null check(cashback_basis_points between 0 and 10000),
 conditions_snapshot jsonb not null,
 foreign key(version_id,campaign_id) references campaign_versions(id,campaign_id),
 foreign key(option_id,campaign_id) references campaign_options(id,campaign_id)
);
create table inventory_reservations (
 id uuid primary key default gen_random_uuid(), order_item_id uuid not null unique references order_items,
 expires_at timestamptz not null, status text not null default 'ACTIVE' check(status in ('ACTIVE','CONFIRMED','RELEASED'))
);
create table payment_providers (
 code text primary key, enabled boolean not null default false, sandbox boolean not null default true
);
create table payments (
 id uuid primary key default gen_random_uuid(), order_id uuid not null,
 provider text not null references payment_providers, external_payment_id text not null,
 currency text not null references currencies, amount_minor bigint not null check(amount_minor >= 0),
 status text not null, approved_at timestamptz,
 foreign key(order_id,currency) references orders(id,currency), unique(provider,external_payment_id)
);
create table payment_webhooks (
 provider text references payment_providers, event_id text not null, payload_hash text not null,
 received_at timestamptz not null default now(), processed_at timestamptz, primary key(provider,event_id)
);
create table coupons (
 id uuid primary key default gen_random_uuid(), order_item_id uuid not null references order_items,
 unit_number integer not null check(unit_number > 0), public_code text not null unique,
 valid_from timestamptz not null, expires_at timestamptz not null,
 status text not null default 'AVAILABLE' check(status in ('AVAILABLE','REDEEMED','EXPIRED','REFUNDED','CANCELLED')),
 unique(order_item_id,unit_number), check(expires_at > valid_from)
);
create table coupon_redemptions (
 id uuid primary key default gen_random_uuid(), coupon_id uuid not null unique references coupons,
 branch_id uuid not null references branches, actor_id uuid not null references profiles,
 redeemed_at timestamptz not null default now(), reversed_at timestamptz
);
create table cashback_ledger (
 id uuid primary key default gen_random_uuid(), customer_id uuid not null references profiles,
 order_id uuid references orders, currency text not null references currencies,
 movement text not null check(movement in ('CREDIT','SPEND','REVERSAL','EXPIRATION')),
 amount_minor bigint not null check(amount_minor <> 0),
 available_at timestamptz not null default now(), expires_at timestamptz,
 idempotency_key text not null unique,
 check((movement='CREDIT' and amount_minor>0 and expires_at is not null and expires_at>available_at) or (movement<>'CREDIT' and amount_minor<0))
);
create table settlements (
 id uuid primary key default gen_random_uuid(), merchant_id uuid not null references merchants,
 currency text not null references currencies, period_start date not null, period_end date not null,
 status text not null default 'DRAFT' check(status in ('DRAFT','REVIEWED','PAID','CANCELLED')),
 unique(merchant_id,currency,period_start), check(period_end=period_start+7)
);
create table settlement_items (
 settlement_id uuid references settlements, redemption_id uuid references coupon_redemptions,
 gross_minor bigint not null check(gross_minor>=0), commission_minor bigint not null check(commission_minor between 0 and gross_minor),
 primary key(settlement_id,redemption_id), unique(redemption_id)
);
create table audit_log (
 id bigint generated always as identity primary key, actor_id uuid references profiles,
 action text not null, entity_type text not null, entity_id text not null,
 metadata jsonb not null default '{}', occurred_at timestamptz not null default now()
);
create table commercial_policy (
 singleton boolean primary key default true check(singleton), commission_basis_points integer not null default 1000,
 public_cashback_basis_points integer not null default 100, club_cashback_basis_points integer not null default 300,
 cashback_validity_days integer not null default 180, settlement_cadence text not null default 'WEEKLY',
 settlement_eligibility text not null default 'REDEEMED', cashback_credit_event text not null default 'PAYMENT_APPROVED',
 cashback_use text not null default 'PURCHASE_ONLY', approval_mode text not null default 'MANUAL',
 expired_coupon_policy text not null default 'TERMS_AND_REFUNDS',
 checkout_enabled boolean not null default false
);
insert into commercial_policy(singleton) values(true);
insert into currencies values ('PEN',2),('USD',2),('COP',2),('CLP',0);
insert into countries values ('PE','Perú','PEN','es-PE','America/Lima',true);
insert into cities(id,country_code,name,department) values
 ('city-lima','PE','Lima','Lima'),('city-arequipa','PE','Arequipa','Arequipa'),
 ('city-cusco','PE','Cusco','Cusco'),('city-trujillo','PE','Trujillo','La Libertad'),('city-piura','PE','Piura','Piura');
insert into payment_providers(code) values ('MERCADO_PAGO'),('BOLD');
create index campaign_discovery_idx on campaigns(city_id,status,sales_end_at);
create index merchant_members_user_idx on merchant_members(user_id);
create index order_customer_idx on orders(customer_id,created_at desc);
create index reservations_active_idx on inventory_reservations(expires_at) where status='ACTIVE';
create index cashback_owner_idx on cashback_ledger(customer_id,currency,expires_at);
-- No client grants or policies yet. All access denied to anon/authenticated by default.
-- Future RPC/Edge Functions must authenticate and enforce ownership, state transitions and atomic financial operations.
do $$
declare r record;
begin
 for r in select tablename from pg_tables where schemaname='tazmany' loop
  execute format('alter table tazmany.%I enable row level security',r.tablename);
 end loop;
end $$;
revoke all on all tables in schema tazmany from public,anon,authenticated;
revoke all on all sequences in schema tazmany from public,anon,authenticated;
grant select,insert,update,delete on all tables in schema tazmany to service_role;
grant usage,select on all sequences in schema tazmany to service_role;
commit;
