-- MOTOVICH OPT: repair cloud snapshot table
-- Safe to run more than once. Does not delete existing rows.
alter table public.mo_app_state
  add column if not exists state jsonb not null default '{}'::jsonb;

alter table public.mo_app_state enable row level security;

drop policy if exists "mo_state_read_own" on public.mo_app_state;
drop policy if exists "mo_state_insert_own" on public.mo_app_state;
drop policy if exists "mo_state_update_own" on public.mo_app_state;

create policy "mo_state_read_own"
  on public.mo_app_state for select to authenticated
  using (auth.uid() = user_id);

create policy "mo_state_insert_own"
  on public.mo_app_state for insert to authenticated
  with check (auth.uid() = user_id);

create policy "mo_state_update_own"
  on public.mo_app_state for update to authenticated
  using (auth.uid() = user_id)
  with check (auth.uid() = user_id);

grant select, insert, update on public.mo_app_state to authenticated;
