begin;
-- Only the RPC wrappers are exposed. No client has direct table access.
create table tazmany.offer_subscribers (
  email text primary key, city_id text not null references tazmany.cities,
  source text not null, consent_version text not null, consented_at timestamptz not null default now()
);
create table tazmany.offer_consent_events (
  id uuid primary key default gen_random_uuid(), email text not null references tazmany.offer_subscribers,
  city_id text not null, source text not null, consent_version text not null, recorded_at timestamptz not null default now()
);
create table tazmany.framework_contracts (
  id uuid primary key default gen_random_uuid(), merchant_id uuid not null references tazmany.merchants,
  version text not null, document text not null, issued_by uuid not null references tazmany.profiles,
  issued_at timestamptz not null default now(), unique(merchant_id,version)
);
create table tazmany.framework_acceptances (
  contract_id uuid primary key references tazmany.framework_contracts,
  accepted_by uuid not null references tazmany.profiles, accepted_at timestamptz not null default now(),
  document_hash text not null, device_label text not null
);
alter table tazmany.offer_subscribers enable row level security;
alter table tazmany.offer_consent_events enable row level security;
alter table tazmany.framework_contracts enable row level security;
alter table tazmany.framework_acceptances enable row level security;
revoke all on tazmany.offer_subscribers,tazmany.offer_consent_events,tazmany.framework_contracts,
  tazmany.framework_acceptances from public,anon,authenticated;

create function tazmany.subscribe_offers(payload jsonb) returns jsonb
language plpgsql security definer set search_path='' as $$
declare
  addr text:=lower(btrim(payload->>'email'));
  city text:=payload->>'cityId';
  origin text:=payload->>'source';
  ver constant text:='marketing-2026-08-25';
begin
  if payload->'marketingConsent' is distinct from 'true'::jsonb
     or payload->>'consentVersion' is distinct from ver
     or not coalesce(origin in ('WEB_MODAL','FOOTER'),false)
     or addr is null or length(addr)>254 or addr !~ '^[^@[:space:]]+@[^@[:space:]]+[.][^@[:space:]]+$'
     or not exists(select from tazmany.cities c join tazmany.countries k on k.code=c.country_code
                   where c.id=city and k.code=payload->>'countryCode' and c.enabled and k.enabled)
  then raise exception 'INVALID_SUBSCRIPTION'; end if;
  insert into tazmany.offer_subscribers as s(email,city_id,source,consent_version)
    values(addr,city,origin,ver)
    on conflict(email) do update set city_id=city,source=origin,consent_version=ver,consented_at=now()
    where (s.city_id,s.source,s.consent_version) is distinct from (city,origin,ver);
  if found then
    insert into tazmany.offer_consent_events(email,city_id,source,consent_version) values(addr,city,origin,ver);
  end if;
  return '{"subscribed":true}'::jsonb;
end $$;

create function tazmany.framework_ops(action text,payload jsonb) returns jsonb
language plpgsql security definer set search_path='' as $$
declare
  u uuid:=tazmany.require_user();
  m tazmany.merchants%rowtype;
  d tazmany.merchant_details%rowtype;
  c tazmany.framework_contracts%rowtype;
  ver constant text:='MARCO-S11-v1';
  body text;
  digest_hex text;
  accepted_time timestamptz;
begin
  if u is null then raise exception 'AUTH_REQUIRED'; end if;
  select mm.* into m from tazmany.merchants mm join tazmany.merchant_members a on a.merchant_id=mm.id
    where a.user_id=u and a.enabled and a.role='MERCHANT_OWNER'
    order by mm.created_at,mm.id limit 1 for update of mm,a;
  if m.id is null or m.onboarding_status not in ('APROBADO','ACTIVO')
     or m.id::text is distinct from payload->>'merchantId' then raise exception 'MERCHANT_NOT_APPROVED'; end if;
  if action='generate' then
    select * into strict d from tazmany.merchant_details where merchant_id=m.id;
    body:=concat_ws(chr(10),'TAZMANY · CONTRATO MARCO PARA COMERCIOS',ver,
      'Emisión UTC: '||to_char(now() at time zone 'UTC','YYYY-MM-DD HH24:MI:SS'),
      'Comercio: '||m.trade_name,'Razón social: '||m.legal_name,
      'RUC: '||coalesce('*******'||right(d.ruc,4),'Sin registrar'),
      'Representante: '||coalesce(d.representative_name,'Sin registrar'),'',
      'Objeto','Este documento registra las condiciones preliminares para que el comercio proponga campañas y atienda cupones dentro de Tazmany. Cada campaña aprobada requerirá condiciones y anexos versionados.','',
      'Trazabilidad y responsabilidades','El comercio declara que los precios, stock, sedes, restricciones y vigencias enviados son verificables. Tazmany conserva auditoría de versiones y no elimina operaciones históricas.','',
      'PENDIENTE DE VALIDACIÓN LEGAL, TRIBUTARIA Y CONTABLE. La aceptación electrónica registrada por la plataforma constituye evidencia operativa, pero no se presenta automáticamente como firma digital regulada.');
    insert into tazmany.framework_contracts(merchant_id,version,document,issued_by)
      values(m.id,ver,body,u) on conflict(merchant_id,version) do nothing;
  elsif action is null or action not in ('read','accept') then raise exception 'INVALID_ACTION'; end if;
  select * into c from tazmany.framework_contracts where merchant_id=m.id and version=ver;
  if c.id is null then
    if action='read' then return 'null'::jsonb; end if;
    raise exception 'INVALID_CONTRACT';
  end if;
  digest_hex:=encode(sha256(convert_to(c.document,'UTF8')),'hex');
  if action='accept' then
    if payload->'accepted' is distinct from 'true'::jsonb or payload->>'contractId' is distinct from c.id::text
      or payload->>'hash' is distinct from digest_hex then raise exception 'INVALID_CONTRACT'; end if;
    insert into tazmany.framework_acceptances(contract_id,accepted_by,document_hash,device_label)
      values(c.id,u,digest_hex,left(coalesce(payload->>'deviceLabel',''),100))
      on conflict(contract_id) do nothing;
  end if;
  select accepted_at into accepted_time from tazmany.framework_acceptances where contract_id=c.id;
  return jsonb_build_object('id',c.id,'version',ver,'document',c.document,'hash',digest_hex,
    'accepted',accepted_time is not null,'acceptedAt',accepted_time,'issuedAt',c.issued_at);
end $$;

-- Only self-service metadata. Never return auth secrets or allow revoking the caller.
create function tazmany.my_sessions(action text,target uuid) returns jsonb
language plpgsql security definer set search_path='' as $$
declare
  u uuid:=tazmany.require_user();
  current_id uuid:=(auth.jwt()->>'session_id')::uuid;
begin
  if u is null or current_id is null or not exists(
    select from auth.sessions where user_id=u and id=current_id and (not_after is null or not_after>now())
  ) then raise exception 'AUTH_REQUIRED'; end if;
  if action='list' then
    return (select coalesce(jsonb_agg(jsonb_build_object('id',s.id,'current',s.id=current_id,
      'deviceLabel',coalesce(nullif(left(s.user_agent,120),''),'Dispositivo'),
      'createdAt',s.created_at,'expiresAt',s.not_after) order by s.created_at desc),'[]'::jsonb)
      from auth.sessions s where s.user_id=u and (s.not_after is null or s.not_after>now()));
  elsif action='revoke' and target<>current_id then
    delete from auth.sessions where id=target and user_id=u and id<>current_id;
    if found then return '{"revoked":true}'::jsonb; end if;
  end if;
  raise exception 'INVALID_SESSION';
end $$;

create function public.tazmany_subscribe_offers(payload jsonb) returns jsonb
language sql security invoker set search_path='' as $$select tazmany.subscribe_offers(payload)$$;
create function public.tazmany_framework_ops(action text,payload jsonb) returns jsonb
language sql security invoker set search_path='' as $$select tazmany.framework_ops(action,payload)$$;
create function public.tazmany_my_sessions(action text,target uuid default null) returns jsonb
language sql security invoker set search_path='' as $$select tazmany.my_sessions(action,target)$$;
revoke all on function tazmany.subscribe_offers(jsonb),public.tazmany_subscribe_offers(jsonb),
  tazmany.framework_ops(text,jsonb),public.tazmany_framework_ops(text,jsonb),
  tazmany.my_sessions(text,uuid),public.tazmany_my_sessions(text,uuid) from public,anon,authenticated;
grant execute on function tazmany.subscribe_offers(jsonb),public.tazmany_subscribe_offers(jsonb) to anon,authenticated;
grant execute on function tazmany.framework_ops(text,jsonb),public.tazmany_framework_ops(text,jsonb),
  tazmany.my_sessions(text,uuid),public.tazmany_my_sessions(text,uuid) to authenticated;
commit;
