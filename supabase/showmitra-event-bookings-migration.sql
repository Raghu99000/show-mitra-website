-- ShowMitra event bookings and manual UPI proof verification
-- Safe to run after the event UPI columns and event-payment-qr bucket are configured.

create table if not exists public.event_bookings (
  id uuid primary key,
  event_id uuid not null references public.events(id) on delete restrict,
  customer_name text not null,
  customer_mobile text not null,
  customer_email text not null,
  ticket_quantity integer not null check (ticket_quantity between 1 and 10),
  unit_price numeric(10,2) not null default 0,
  ticket_amount numeric(10,2) not null default 0,
  organizer_commission_due numeric(10,2) not null default 0,
  upi_transaction_id text not null,
  payment_proof_path text not null,
  payment_status text not null default 'pending'
    check (payment_status in ('pending','approved','rejected')),
  ticket_code uuid unique,
  admin_note text,
  created_at timestamptz not null default now(),
  reviewed_at timestamptz,
  constraint event_bookings_mobile_check check (customer_mobile ~ '^[0-9]{10}$'),
  constraint event_bookings_email_check check (customer_email ~* '^[^@[:space:]]+@[^@[:space:]]+\.[^@[:space:]]+$'),
  constraint event_bookings_txn_check check (length(trim(upi_transaction_id)) between 6 and 120)
);

create index if not exists event_bookings_event_created_idx
  on public.event_bookings(event_id, created_at desc);
create index if not exists event_bookings_status_created_idx
  on public.event_bookings(payment_status, created_at desc);

alter table public.event_bookings enable row level security;
revoke all on public.event_bookings from anon, authenticated;
grant insert on public.event_bookings to anon, authenticated;
grant select, update on public.event_bookings to authenticated;

create or replace function public.prepare_showmitra_event_booking()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
declare
  ev public.events%rowtype;
begin
  select * into ev from public.events where id = new.event_id;
  if not found or ev.status <> 'published' or ev.starts_at <= now()
     or coalesce(ev.event_payment_enabled,false) is not true
     or coalesce(ev.organizer_upi_id,'') = ''
     or coalesce(ev.organizer_qr_url,'') = '' then
    raise exception 'This event is not accepting direct UPI bookings.';
  end if;
  if new.ticket_quantity < 1 or new.ticket_quantity > 10 then
    raise exception 'Ticket quantity must be between 1 and 10.';
  end if;
  if new.payment_status <> 'pending' then
    raise exception 'New bookings must start as pending.';
  end if;
  new.unit_price := ev.price_from;
  new.ticket_amount := ev.price_from * new.ticket_quantity;
  new.organizer_commission_due := 15 * new.ticket_quantity;
  new.ticket_code := null;
  new.reviewed_at := null;
  new.admin_note := null;
  return new;
end;
$$;

drop trigger if exists trg_prepare_showmitra_event_booking on public.event_bookings;
create trigger trg_prepare_showmitra_event_booking
before insert on public.event_bookings
for each row execute function public.prepare_showmitra_event_booking();

drop policy if exists "Admins can view event bookings" on public.event_bookings;
create policy "Admins can view event bookings"
on public.event_bookings for select to authenticated
using (exists (select 1 from public.user_roles ur where ur.user_id = auth.uid() and ur.role = 'admin'));

drop policy if exists "Customers can submit pending event bookings" on public.event_bookings;
create policy "Customers can submit pending event bookings"
on public.event_bookings for insert to anon, authenticated
with check (
  payment_status = 'pending'
  and ticket_code is null
  and reviewed_at is null
  and admin_note is null
  and payment_proof_path = id::text || '/payment-proof'
);

drop policy if exists "Admins can review event bookings" on public.event_bookings;
create policy "Admins can review event bookings"
on public.event_bookings for update to authenticated
using (exists (select 1 from public.user_roles ur where ur.user_id = auth.uid() and ur.role = 'admin'))
with check (exists (select 1 from public.user_roles ur where ur.user_id = auth.uid() and ur.role = 'admin'));

-- Private bucket: customers may upload proof, only admins may read it.
insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
values ('event-payment-proofs', 'event-payment-proofs', false, 5242880,
        array['image/png','image/jpeg','image/webp'])
on conflict (id) do update set public = false, file_size_limit = 5242880,
  allowed_mime_types = array['image/png','image/jpeg','image/webp'];

drop policy if exists "Customers upload event payment proof" on storage.objects;
create policy "Customers upload event payment proof"
on storage.objects for insert to anon, authenticated
with check (
  bucket_id = 'event-payment-proofs'
  and name ~ '^[0-9a-fA-F-]{36}/payment-proof$'
);

drop policy if exists "Admins read event payment proof" on storage.objects;
create policy "Admins read event payment proof"
on storage.objects for select to authenticated
using (
  bucket_id = 'event-payment-proofs'
  and exists (select 1 from public.user_roles ur where ur.user_id = auth.uid() and ur.role = 'admin')
);

drop policy if exists "Admins delete event payment proof" on storage.objects;
create policy "Admins delete event payment proof"
on storage.objects for delete to authenticated
using (
  bucket_id = 'event-payment-proofs'
  and exists (select 1 from public.user_roles ur where ur.user_id = auth.uid() and ur.role = 'admin')
);

-- Admins alone may approve/reject and assign the ticket_code.
comment on table public.event_bookings is
'Customer event bookings paid directly to organiser UPI. Admin manually verifies payment proof before issuing ticket_code. Organiser commission is ₹15 per ticket, collected separately.';
