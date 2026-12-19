-- ShowMitra fixed ticket packages with organiser-owned Razorpay Payment Links.
-- Run in Supabase SQL Editor. Links are intended to be public checkout URLs;
-- do NOT put bank account numbers, IFSCs, GSTINs, API secrets or private keys here.

create table if not exists public.event_ticket_types (
  id uuid primary key default gen_random_uuid(),
  event_id uuid not null references public.events(id) on delete cascade,
  ticket_name text not null,
  price numeric(10,2) not null check (price > 0),
  payment_url text not null,
  sort_order integer not null default 0,
  is_active boolean not null default true,
  created_at timestamptz not null default now(),
  constraint event_ticket_payment_url_check check (
    payment_url ~* '^https://(rzp\.io|razorpay\.com)/'
  )
);

create index if not exists event_ticket_types_event_idx
  on public.event_ticket_types(event_id, sort_order);

alter table public.event_ticket_types enable row level security;
grant select on public.event_ticket_types to anon, authenticated;
grant insert, update, delete on public.event_ticket_types to authenticated;

drop policy if exists "Public can view tickets for published events" on public.event_ticket_types;
create policy "Public can view tickets for published events"
on public.event_ticket_types for select to anon, authenticated
using (
  is_active = true
  and exists (
    select 1 from public.events e
    where e.id = event_id and e.status = 'published'
  )
);

drop policy if exists "Admins manage event ticket types" on public.event_ticket_types;
create policy "Admins manage event ticket types"
on public.event_ticket_types for all to authenticated
using (
  exists (select 1 from public.user_roles ur where ur.user_id = auth.uid() and ur.role = 'admin')
)
with check (
  exists (select 1 from public.user_roles ur where ur.user_id = auth.uid() and ur.role = 'admin')
);
