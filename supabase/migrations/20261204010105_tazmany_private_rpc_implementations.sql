begin;
-- Keep elevated implementations in the private schema; expose only invoker wrappers.
alter function public.tazmany_account(text,jsonb) set schema tazmany;
alter function public.tazmany_catalog() set schema tazmany;
grant usage on schema tazmany to anon,authenticated;
revoke all on function tazmany.tazmany_account(text,jsonb) from public,anon,authenticated;
grant execute on function tazmany.tazmany_account(text,jsonb) to authenticated;
revoke all on function tazmany.tazmany_catalog() from public,anon,authenticated;
grant execute on function tazmany.tazmany_catalog() to anon,authenticated;
create function public.tazmany_account(action text,payload jsonb default '{}'::jsonb) returns jsonb language sql security invoker set search_path='' as $$select tazmany.tazmany_account(action,payload)$$;
create function public.tazmany_catalog() returns jsonb language sql stable security invoker set search_path='' as $$select tazmany.tazmany_catalog()$$;
revoke all on function public.tazmany_account(text,jsonb) from public,anon,authenticated;
grant execute on function public.tazmany_account(text,jsonb) to authenticated;
revoke all on function public.tazmany_catalog() from public,anon,authenticated;
grant execute on function public.tazmany_catalog() to anon,authenticated;
commit;
