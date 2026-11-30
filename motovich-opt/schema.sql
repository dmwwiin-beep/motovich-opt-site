-- MOTOVICH OPT accounting foundation for a dedicated Supabase project
create extension if not exists pgcrypto;
create table if not exists public.mo_profiles(user_id uuid primary key references auth.users(id) on delete cascade,role text not null default 'cashier' check(role in ('owner','admin','cashier','warehouse')),display_name text,created_at timestamptz not null default now());
create table if not exists public.mo_products(id uuid primary key default gen_random_uuid(),name text not null,sku text,category text,sale_price numeric(14,2) not null default 0 check(sale_price>=0),price_tiers jsonb not null default '[]'::jsonb,active boolean not null default true,created_at timestamptz not null default now());
create table if not exists public.mo_clients(id uuid primary key default gen_random_uuid(),name text not null,phone text,note text,created_at timestamptz not null default now());
create table if not exists public.mo_purchase_batches(id uuid primary key default gen_random_uuid(),product_id uuid not null references public.mo_products(id),supplier text,qty_received integer not null check(qty_received>0),qty_remaining integer not null check(qty_remaining>=0 and qty_remaining<=qty_received),unit_cost numeric(14,2) not null check(unit_cost>=0),created_at timestamptz not null default now());
create table if not exists public.mo_invoices(id uuid primary key default gen_random_uuid(),invoice_no bigint generated always as identity unique,client_id uuid references public.mo_clients(id),client_name text not null,status text not null default 'draft' check(status in ('draft','reserved','closed','cancelled')),payment_method text,total numeric(14,2) not null default 0,cogs numeric(14,2) not null default 0,paid numeric(14,2) not null default 0,note text,created_by uuid references auth.users(id),created_at timestamptz not null default now(),closed_at timestamptz);
create table if not exists public.mo_invoice_items(id uuid primary key default gen_random_uuid(),invoice_id uuid not null references public.mo_invoices(id) on delete cascade,product_id uuid not null references public.mo_products(id),qty integer not null check(qty>0),unit_price numeric(14,2) not null check(unit_price>=0),fifo_cogs numeric(14,2) not null default 0);
create table if not exists public.mo_stock_movements(id uuid primary key default gen_random_uuid(),product_id uuid not null references public.mo_products(id),batch_id uuid references public.mo_purchase_batches(id),invoice_id uuid references public.mo_invoices(id),movement_type text not null check(movement_type in ('receipt','sale','return','adjustment')),qty_delta integer not null,unit_cost numeric(14,2),created_at timestamptz not null default now());
create table if not exists public.mo_expenses(id uuid primary key default gen_random_uuid(),category text not null,amount numeric(14,2) not null check(amount>0),note text,created_at timestamptz not null default now(),created_by uuid references auth.users(id));
create or replace function public.mo_close_invoice(p_invoice_id uuid) returns public.mo_invoices language plpgsql security definer set search_path=public as $$
declare inv public.mo_invoices; line record; b public.mo_purchase_batches; remaining integer; take_qty integer; line_cogs numeric(14,2); total_cogs numeric(14,2):=0;
begin
 select * into inv from public.mo_invoices where id=p_invoice_id for update;
 if not found then raise exception 'Накладная не найдена'; end if;
 if inv.status='closed' then return inv; end if;
 if inv.status not in ('draft','reserved') then raise exception 'Нельзя закрыть накладную'; end if;
 for line in select * from public.mo_invoice_items where invoice_id=p_invoice_id order by id loop
  remaining:=line.qty; line_cogs:=0;
  for b in select * from public.mo_purchase_batches where product_id=line.product_id and qty_remaining>0 order by created_at,id for update loop
   exit when remaining=0; take_qty:=least(remaining,b.qty_remaining);
   update public.mo_purchase_batches set qty_remaining=qty_remaining-take_qty where id=b.id;
   line_cogs:=line_cogs+(take_qty*b.unit_cost);
   insert into public.mo_stock_movements(product_id,batch_id,invoice_id,movement_type,qty_delta,unit_cost) values(line.product_id,b.id,p_invoice_id,'sale',-take_qty,b.unit_cost);
   remaining:=remaining-take_qty;
  end loop;
  if remaining>0 then raise exception 'Недостаточно остатка товара %',line.product_id; end if;
  update public.mo_invoice_items set fifo_cogs=line_cogs where id=line.id; total_cogs:=total_cogs+line_cogs;
 end loop;
 update public.mo_invoices set status='closed',cogs=total_cogs,closed_at=now() where id=p_invoice_id returning * into inv;
 return inv;
end; $$;
alter table public.mo_profiles enable row level security;
alter table public.mo_products enable row level security;
alter table public.mo_clients enable row level security;
alter table public.mo_purchase_batches enable row level security;
alter table public.mo_invoices enable row level security;
alter table public.mo_invoice_items enable row level security;
alter table public.mo_stock_movements enable row level security;
alter table public.mo_expenses enable row level security;
create policy "mo_profiles_self_read" on public.mo_profiles for select using(user_id=auth.uid());
-- Add company/tenant membership and restrictive RLS policies before inviting staff.

-- Keep the privileged close RPC unavailable until tenant membership and authorization checks are installed.
revoke all on function public.mo_close_invoice(uuid) from public;
revoke all on function public.mo_close_invoice(uuid) from anon;
revoke all on function public.mo_close_invoice(uuid) from authenticated;


-- Private per-user cloud snapshot used by the MOTOVICH OPT web app
create table if not exists public.mo_app_state (
 user_id uuid primary key references auth.users(id) on delete cascade,
 state jsonb not null default '{}'::jsonb,
 updated_at timestamptz not null default now()
);
-- Upgrade an already-existing snapshot table created by an earlier version.
alter table public.mo_app_state add column if not exists state jsonb not null default '{}'::jsonb;
alter table public.mo_app_state enable row level security;
drop policy if exists "mo_state_read_own" on public.mo_app_state;
drop policy if exists "mo_state_insert_own" on public.mo_app_state;
drop policy if exists "mo_state_update_own" on public.mo_app_state;
create policy "mo_state_read_own" on public.mo_app_state for select to authenticated using (auth.uid() = user_id);
create policy "mo_state_insert_own" on public.mo_app_state for insert to authenticated with check (auth.uid() = user_id);
create policy "mo_state_update_own" on public.mo_app_state for update to authenticated using (auth.uid() = user_id) with check (auth.uid() = user_id);
grant select, insert, update on public.mo_app_state to authenticated;
