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
