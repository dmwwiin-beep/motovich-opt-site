create schema if not exists extensions;
create extension if not exists pgcrypto with schema extensions;

-- MOTOVICH OPT: one-time setup for shared company access and employee permissions.
-- Run this entire file once in Supabase SQL Editor after confirming public.mo_app_state exists.
-- Safe to re-run: tables/indexes/functions/policies/triggers are created idempotently.
create extension if not exists pgcrypto;

-- Shared company workspace for separate owner and employee logins.
create table if not exists public.mo_companies (
 id uuid primary key default gen_random_uuid(),
 name text not null default 'MOTOVICH OPT',
 created_by uuid not null references auth.users(id),
 created_at timestamptz not null default now()
);
create table if not exists public.mo_company_members (
 company_id uuid not null references public.mo_companies(id) on delete cascade,
 user_id uuid not null references auth.users(id) on delete cascade,
 role text not null default 'cashier' check(role in ('owner','admin','cashier','warehouse')),
 created_at timestamptz not null default now(),
 primary key(company_id,user_id),
 unique(user_id)
);
create table if not exists public.mo_company_invites (
 code_hash text primary key,
 company_id uuid not null references public.mo_companies(id) on delete cascade,
 role text not null default 'cashier' check(role in ('admin','cashier','warehouse')),
 created_by uuid not null references auth.users(id),
 created_at timestamptz not null default now(),
 expires_at timestamptz not null,
 used_at timestamptz,
 used_by uuid references auth.users(id)
);
alter table public.mo_app_state add column if not exists company_id uuid references public.mo_companies(id);
create unique index if not exists mo_app_state_company_id_uidx on public.mo_app_state(company_id) where company_id is not null;

alter table public.mo_companies enable row level security;
alter table public.mo_company_members enable row level security;
alter table public.mo_company_invites enable row level security;
drop policy if exists mo_companies_member_read on public.mo_companies;
create policy mo_companies_member_read on public.mo_companies for select to authenticated
 using (exists(select 1 from public.mo_company_members m where m.company_id=id and m.user_id=auth.uid()));
drop policy if exists mo_company_members_self_read on public.mo_company_members;
create policy mo_company_members_self_read on public.mo_company_members for select to authenticated using(user_id=auth.uid());
drop policy if exists mo_state_read_own on public.mo_app_state;
drop policy if exists mo_state_insert_own on public.mo_app_state;
drop policy if exists mo_state_update_own on public.mo_app_state;
drop policy if exists mo_state_company_read on public.mo_app_state;
drop policy if exists mo_state_company_insert on public.mo_app_state;
drop policy if exists mo_state_company_update on public.mo_app_state;
create policy mo_state_company_read on public.mo_app_state for select to authenticated
 using(exists(select 1 from public.mo_company_members m where m.company_id=mo_app_state.company_id and m.user_id=auth.uid()));
create policy mo_state_company_insert on public.mo_app_state for insert to authenticated
 with check(user_id=auth.uid() and exists(select 1 from public.mo_company_members m where m.company_id=mo_app_state.company_id and m.user_id=auth.uid() and m.role in ('owner','admin')));
create policy mo_state_company_update on public.mo_app_state for update to authenticated
 using(exists(select 1 from public.mo_company_members m where m.company_id=mo_app_state.company_id and m.user_id=auth.uid()))
 with check(exists(select 1 from public.mo_company_members m where m.company_id=mo_app_state.company_id and m.user_id=auth.uid()));
grant select on public.mo_companies,public.mo_company_members to authenticated;
grant select,insert,update on public.mo_app_state to authenticated;

create or replace function public.mo_ensure_company()
returns table(company_id uuid, role text)
language plpgsql security definer set search_path=public,pg_temp as $$
declare v_uid uuid:=auth.uid(); v_company uuid; v_role text; v_state public.mo_app_state;
begin
 if v_uid is null then raise exception 'Требуется вход'; end if;
 select m.company_id,m.role into v_company,v_role from public.mo_company_members m where m.user_id=v_uid limit 1;
 if found then return query select v_company,v_role; return; end if;
 select * into v_state from public.mo_app_state s where s.user_id=v_uid for update;
 if not found then return; end if;
 v_company:=v_state.company_id;
 if v_company is null then
  insert into public.mo_companies(name,created_by) values('MOTOVICH OPT',v_uid) returning id into v_company;
  update public.mo_app_state set company_id=v_company where user_id=v_uid;
 end if;
 insert into public.mo_company_members(company_id,user_id,role) values(v_company,v_uid,'owner')
 on conflict(user_id) do nothing;
 select m.company_id,m.role into v_company,v_role from public.mo_company_members m where m.user_id=v_uid;
 return query select v_company,v_role;
end; $$;

create or replace function public.mo_create_company(p_name text default 'MOTOVICH OPT')
returns table(company_id uuid, role text)
language plpgsql security definer set search_path=public,pg_temp as $$
declare v_uid uuid:=auth.uid(); v_company uuid;
begin
 if v_uid is null then raise exception 'Требуется вход'; end if;
 if exists(select 1 from public.mo_company_members where user_id=v_uid) then raise exception 'У тебя уже есть компания'; end if;
 if exists(select 1 from public.mo_app_state where user_id=v_uid) then raise exception 'Для этого аккаунта уже существует рабочее пространство. Обнови страницу.'; end if;
 insert into public.mo_companies(name,created_by) values(coalesce(nullif(trim(p_name),''),'MOTOVICH OPT'),v_uid) returning id into v_company;
 insert into public.mo_company_members(company_id,user_id,role) values(v_company,v_uid,'owner');
 return query select v_company,'owner'::text;
end; $$;

create or replace function public.mo_create_invite(p_role text default 'cashier')
returns text
language plpgsql security definer set search_path=public,extensions,pg_temp as $$
declare v_uid uuid:=auth.uid(); v_company uuid; v_code text;
begin
 if v_uid is null then raise exception 'Требуется вход'; end if;
 if p_role not in ('admin','cashier','warehouse') then raise exception 'Недопустимая роль'; end if;
 select m.company_id into v_company from public.mo_company_members m where m.user_id=v_uid and m.role in ('owner','admin') limit 1;
 if v_company is null then raise exception 'Создавать приглашения может только владелец или администратор'; end if;
 v_code:=upper(substr(encode(gen_random_bytes(8),'hex'),1,10));
 insert into public.mo_company_invites(code_hash,company_id,role,created_by,expires_at)
 values(encode(digest(v_code,'sha256'),'hex'),v_company,p_role,v_uid,now()+interval '7 days');
 return v_code;
end; $$;

create or replace function public.mo_join_company(p_code text)
returns table(company_id uuid, role text)
language plpgsql security definer set search_path=public,extensions,pg_temp as $$
declare v_uid uuid:=auth.uid(); v_inv public.mo_company_invites;
begin
 if v_uid is null then raise exception 'Требуется вход'; end if;
 if exists(select 1 from public.mo_company_members where user_id=v_uid) then raise exception 'Этот аккаунт уже состоит в компании'; end if;
 select * into v_inv from public.mo_company_invites
 where code_hash=encode(digest(upper(trim(p_code)),'sha256'),'hex')
 and used_at is null and expires_at>now() for update;
 if not found then raise exception 'Код приглашения неверный или срок его действия истёк'; end if;
 insert into public.mo_company_members(company_id,user_id,role) values(v_inv.company_id,v_uid,v_inv.role);
 update public.mo_company_invites set used_at=now(),used_by=v_uid where code_hash=v_inv.code_hash;
 return query select v_inv.company_id,v_inv.role;
end; $$;

revoke all on function public.mo_ensure_company() from public,anon;
revoke all on function public.mo_create_company(text) from public,anon;
revoke all on function public.mo_create_invite(text) from public,anon;
revoke all on function public.mo_join_company(text) from public,anon;
grant execute on function public.mo_ensure_company() to authenticated;
grant execute on function public.mo_create_company(text) to authenticated;
grant execute on function public.mo_create_invite(text) to authenticated;
grant execute on function public.mo_join_company(text) to authenticated;

-- Enable Supabase Realtime notifications for the shared snapshot table.
do $$ begin
 alter publication supabase_realtime add table public.mo_app_state;
exception when duplicate_object then null;
 when undefined_object then null;
end $$;


-- MOTOVICH OPT: employee permissions for the shared JSON workspace.
-- Run after team_access.sql in Supabase SQL Editor.
create or replace function public.mo_guard_employee_snapshot()
returns trigger
language plpgsql security definer set search_path=public,pg_temp as $$
declare v_role text;
begin
 select m.role into v_role
 from public.mo_company_members m
 where m.company_id=new.company_id and m.user_id=auth.uid();
 if v_role is null then raise exception 'Нет доступа к рабочему пространству'; end if;
 if v_role='cashier' then
  if new.state->'expenses' is distinct from old.state->'expenses' then
   raise exception 'Сотруднику запрещено добавлять, изменять или удалять расходы';
  end if;
 end if;
 return new;
end; $$;
drop trigger if exists mo_guard_employee_snapshot on public.mo_app_state;
create trigger mo_guard_employee_snapshot
before update of state on public.mo_app_state
for each row execute function public.mo_guard_employee_snapshot();
revoke all on function public.mo_guard_employee_snapshot() from public,anon,authenticated;
