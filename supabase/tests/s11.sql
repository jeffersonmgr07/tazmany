-- Smoke test after S11 in an isolated Supabase test project. All sample writes roll back.
begin;
do $$
declare p jsonb; addr text:=gen_random_uuid()::text||'@example.invalid';
begin
  if has_function_privilege('anon','public.tazmany_framework_ops(text,jsonb)','EXECUTE')
     or has_function_privilege('anon','public.tazmany_my_sessions(text,uuid)','EXECUTE')
     or has_table_privilege('anon','tazmany.offer_subscribers','SELECT')
     or not has_function_privilege('anon','public.tazmany_subscribe_offers(jsonb)','EXECUTE')
     or not has_function_privilege('authenticated','public.tazmany_my_sessions(text,uuid)','EXECUTE')
     then raise exception 'Unexpected grants'; end if;
  if not has_table_privilege((select proowner from pg_proc where oid='tazmany.my_sessions(text,uuid)'::regprocedure),
    'auth.sessions','DELETE') then raise exception 'Session management unavailable'; end if;
  select jsonb_build_object('email',addr,'cityId',c.id,'countryCode',c.country_code,
    'source','FOOTER','consentVersion','marketing-2026-08-25') into strict p
    from tazmany.cities c join tazmany.countries k on k.code=c.country_code where c.enabled and k.enabled limit 1;
  begin
    perform public.tazmany_subscribe_offers(p);
    raise exception 'Consent not checked';
  exception when raise_exception then
    if sqlerrm<>'INVALID_SUBSCRIPTION' then raise; end if;
  end;
  p:=p||'{"marketingConsent":true}'::jsonb;
  perform public.tazmany_subscribe_offers(p);
  perform public.tazmany_subscribe_offers(p);
  if (select count(*) from tazmany.offer_consent_events where email=addr)<>1 then
    raise exception 'Unexpected subscription event count'; end if;
end $$;
rollback;
