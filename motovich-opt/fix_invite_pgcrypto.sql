-- MOTOVICH OPT: fix pgcrypto lookup for invitation RPC functions.
-- Safe, non-destructive patch: no tables or business records are changed.

create schema if not exists extensions;
create extension if not exists pgcrypto with schema extensions;

do $$
declare
  v_crypto_schema text;
begin
  select n.nspname
    into v_crypto_schema
  from pg_catalog.pg_extension e
  join pg_catalog.pg_namespace n on n.oid = e.extnamespace
  where e.extname = 'pgcrypto';

  if v_crypto_schema is null then
    raise exception 'pgcrypto extension is not installed';
  end if;

  execute format(
    'alter function public.mo_create_invite(text) set search_path = public, %I, pg_temp',
    v_crypto_schema
  );

  execute format(
    'alter function public.mo_join_company(text) set search_path = public, %I, pg_temp',
    v_crypto_schema
  );
end;
$$;
