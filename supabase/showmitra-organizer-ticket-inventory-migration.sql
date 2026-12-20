-- ShowMitra: organizer-managed event ticket inventory
-- Run this migration in the Supabase SQL Editor.

alter table public.event_ticket_types
  drop constraint if exists event_ticket_payment_url_check;

alter table public.event_ticket_types
  alter column payment_url drop not null;

alter table public.event_ticket_types
  add column if not exists quantity_total integer not null default 0;

alter table public.event_ticket_types
  add column if not exists quantity_sold integer not null default 0;

alter table public.event_ticket_types
  drop constraint if exists event_ticket_types_quantity_total_check;

alter table public.event_ticket_types
  add constraint event_ticket_types_quantity_total_check
  check (quantity_total >= 0);

alter table public.event_ticket_types
  drop constraint if exists event_ticket_types_quantity_sold_check;

alter table public.event_ticket_types
  add constraint event_ticket_types_quantity_sold_check
  check (quantity_sold >= 0 and quantity_sold <= quantity_total);

drop policy if exists "Organizers manage tickets for own events" on public.event_ticket_types;

create policy "Organizers manage tickets for own events"
on public.event_ticket_types
for all
to authenticated
using (
  exists (
    select 1
    from public.events e
    where e.id = event_ticket_types.event_id
      and e.organizer_user_id = auth.uid()
  )
)
with check (
  exists (
    select 1
    from public.events e
    where e.id = event_ticket_types.event_id
      and e.organizer_user_id = auth.uid()
  )
);

create index if not exists event_ticket_types_event_sort_idx
  on public.event_ticket_types (event_id, sort_order);
