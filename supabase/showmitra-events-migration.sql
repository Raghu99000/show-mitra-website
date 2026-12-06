-- ShowMitra Events: Bengaluru-first event listings
create table if not exists public.events (
  id uuid primary key default gen_random_uuid(),
  title text not null,
  description text,
  category text not null default 'Other',
  city text not null default 'Bengaluru',
  venue_name text not null,
  address text,
  starts_at timestamptz not null,
  ends_at timestamptz,
  price_from numeric(10,2) not null default 0,
  poster_url text,
  booking_url text,
  status text not null default 'draft'
    check (status in ('draft', 'published', 'cancelled')),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

create index if not exists events_city_start_idx
  on public.events (city, starts_at);

alter table public.events enable row level security;

grant select on public.events to anon, authenticated;
grant insert, update, delete on public.events to authenticated;

drop policy if exists "Public can view published future events" on public.events;
create policy "Public can view published future events"
on public.events for select
to anon, authenticated
using (status = 'published' and starts_at >= now());

drop policy if exists "Admins can manage events" on public.events;
create policy "Admins can manage events"
on public.events for all
to authenticated
using (
  exists (
    select 1 from public.user_roles ur
    where ur.user_id = auth.uid() and ur.role = 'admin'
  )
)
with check (
  exists (
    select 1 from public.user_roles ur
    where ur.user_id = auth.uid() and ur.role = 'admin'
  )
);
