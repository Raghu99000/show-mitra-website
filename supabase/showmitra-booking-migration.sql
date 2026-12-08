-- ShowMitra booking system migration
-- Compatible with the original ShowMitra bookings table in 001_initial_schema.sql.
-- Safe to run again: creates missing booking objects and adds missing columns.

create table if not exists public.bookings (
  id uuid primary key default gen_random_uuid(),
  booking_reference text unique not null,
  customer_name text not null,
  customer_email text not null,
  customer_phone text,
  booking_type text not null check (booking_type in ('movie','event')),
  showtime_id uuid references public.showtimes(id),
  event_ticket_id uuid references public.event_tickets(id),
  quantity integer not null check (quantity > 0),
  total_amount numeric(10,2) not null check (total_amount >= 0),
  payment_status text not null default 'pending'
    check (payment_status in ('pending','paid','failed','refunded')),
  booking_status text not null default 'pending'
    check (booking_status in ('pending','confirmed','cancelled')),
  payment_reference text,
  created_at timestamptz default now(),
  check (
    (booking_type = 'movie' and showtime_id is not null and event_ticket_id is null)
    or
    (booking_type = 'event' and event_ticket_id is not null and showtime_id is null)
  )
);

-- Add booking breakdown fields used by the checkout/confirmation flow.
alter table public.bookings
  add column if not exists user_id uuid references auth.users(id) on delete set null,
  add column if not exists seat_count integer,
  add column if not exists ticket_price numeric(10,2),
  add column if not exists booking_fee numeric(10,2) default 30,
  add column if not exists gst_amount numeric(10,2);

-- Use the original schema's customer_phone column (not customer_mobile).
create table if not exists public.booked_seats (
  id uuid primary key default gen_random_uuid(),
  booking_id uuid not null references public.bookings(id) on delete cascade,
  showtime_id uuid not null references public.showtimes(id) on delete restrict,
  seat_label text not null,
  created_at timestamptz not null default now(),
  constraint booked_seats_showtime_seat_unique unique(showtime_id, seat_label)
);

-- A seat is held for 10 minutes while payment is pending. Paid seats have no expiry.
alter table public.booked_seats
  add column if not exists expires_at timestamptz;

update public.booked_seats bs
set expires_at = case
  when b.payment_status = 'paid' then null
  else coalesce(b.created_at, now()) + interval '10 minutes'
end
from public.bookings b
where b.id = bs.booking_id
  and bs.expires_at is null
  and b.payment_status <> 'paid';

create index if not exists booked_seats_expiry_idx
on public.booked_seats(showtime_id, expires_at);

-- Attach older bookings to matching authenticated accounts for booking history.
update public.bookings b
set user_id = u.id
from auth.users u
where b.user_id is null
  and lower(b.customer_email) = lower(u.email)
  and b.booking_type = 'movie';

create index if not exists bookings_showtime_idx on public.bookings(showtime_id);
create index if not exists booked_seats_booking_idx on public.booked_seats(booking_id);

alter table public.bookings enable row level security;
alter table public.booked_seats enable row level security;

drop policy if exists "Public can view booked seats" on public.booked_seats;
create policy "Public can view booked seats"
on public.booked_seats for select to anon, authenticated
using (true);

revoke all on public.bookings from anon, authenticated;
grant select on public.bookings to authenticated;
drop policy if exists "Customers can view their own bookings" on public.bookings;
create policy "Customers can view their own bookings"
on public.bookings for select to authenticated
using (user_id = auth.uid());
revoke insert, update, delete on public.booked_seats from anon, authenticated;
grant select on public.booked_seats to anon, authenticated;

-- The server-side payment API uses the Supabase secret key (service_role).
-- Explicit table grants are required in addition to bypassing RLS.
grant select, insert, update, delete on public.bookings to service_role;
grant select, insert, update, delete on public.booked_seats to service_role;

create or replace function public.create_showmitra_booking(
  p_showtime_id uuid,
  p_customer_name text,
  p_customer_mobile text,
  p_customer_email text,
  p_seats text[]
)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_show public.showtimes%rowtype;
  v_booking_id uuid;
  v_booking_reference text;
  v_count integer;
  v_ticket_price numeric(10,2);
  v_fee numeric(10,2) := 30;
  v_gst numeric(10,2);
  v_total numeric(10,2);
  v_expired_count integer := 0;
begin
  if nullif(trim(p_customer_name),'') is null
     or nullif(trim(p_customer_mobile),'') is null
     or nullif(trim(p_customer_email),'') is null then
    raise exception 'Please enter your name, mobile number and email.';
  end if;

  if p_customer_mobile !~ '^[0-9]{10}$' then
    raise exception 'Enter a valid 10-digit mobile number.';
  end if;

  if p_customer_email !~* '^[A-Z0-9._%+-]+@[A-Z0-9.-]+\.[A-Z]{2,} then
    raise exception 'Enter a valid email address.';
  end if;

  if p_seats is null or cardinality(p_seats) < 1 or cardinality(p_seats) > 10 then
    raise exception 'Select between 1 and 10 seats.';
  end if;

  if cardinality(p_seats) <> (select count(distinct s) from unnest(p_seats) s) then
    raise exception 'Duplicate seats were selected.';
  end if;

  if exists (select 1 from unnest(p_seats) s where s !~ '^S[0-9]{3}$') then
    raise exception 'Invalid seat selection. Refresh and select seats again.';
  end if;

  select * into v_show
  from public.showtimes
  where id = p_showtime_id
  for update;

  if not found then
    raise exception 'This show is no longer available.';
  end if;

  if coalesce(v_show.status,'active') <> 'active' then
    raise exception 'This show is not available for booking.';
  end if;

  if v_show.starts_at <= now() then
    raise exception 'This show has already started.';
  end if;

  v_count := cardinality(p_seats);

  -- Release expired unpaid seat holds before checking availability.
  with expired as (
    delete from public.booked_seats bs
    using public.bookings b
    where bs.booking_id = b.id
      and bs.showtime_id = p_showtime_id
      and bs.expires_at is not null
      and bs.expires_at <= now()
      and b.payment_status <> 'paid'
    returning bs.id
  )
  select count(*)::integer into v_expired_count from expired;

  if v_expired_count > 0 then
    update public.showtimes
    set available_seats = least(total_seats, available_seats + v_expired_count)
    where id = p_showtime_id;

    update public.bookings
    set booking_status = 'cancelled'
    where showtime_id = p_showtime_id
      and payment_status <> 'paid'
      and booking_status = 'pending'
      and created_at <= now() - interval '10 minutes';
  end if;

  if v_show.available_seats + v_expired_count < v_count then
    raise exception 'Not enough seats are available.';
  end if;

  if exists (
    select 1 from public.booked_seats
    where showtime_id = p_showtime_id
      and seat_label = any(p_seats)
  ) then
    raise exception 'One or more selected seats have just been booked. Please choose different seats.';
  end if;

  v_ticket_price := v_show.ticket_price * v_count;
  v_gst := round((v_ticket_price + v_fee) * 0.18, 2);
  v_total := v_ticket_price + v_fee + v_gst;
  v_booking_reference := 'SM-' || upper(substr(replace(gen_random_uuid()::text,'-',''),1,12));

  -- Populate both the original booking columns and checkout breakdown columns.
  insert into public.bookings(
    user_id, booking_reference, customer_name, customer_email, customer_phone,
    booking_type, showtime_id, quantity, total_amount,
    payment_status, booking_status, seat_count, ticket_price,
    booking_fee, gst_amount
  ) values (
    auth.uid(), v_booking_reference, trim(p_customer_name), lower(trim(p_customer_email)),
    trim(p_customer_mobile), 'movie', p_showtime_id, v_count, v_total,
    'pending', 'pending', v_count, v_ticket_price, v_fee, v_gst
  ) returning id into v_booking_id;

  insert into public.booked_seats(booking_id, showtime_id, seat_label, expires_at)
  select v_booking_id, p_showtime_id, s, now() + interval '10 minutes'
  from unnest(p_seats) s;

  update public.showtimes
  set available_seats = available_seats - v_count
  where id = p_showtime_id;

  return jsonb_build_object(
    'booking_id', v_booking_id,
    'booking_reference', v_booking_reference,
    'ticket_price', v_ticket_price,
    'booking_fee', v_fee,
    'gst_amount', v_gst,
    'total_amount', v_total,
    'seats', to_jsonb(p_seats)
  );
end;
$$;

revoke all on function public.create_showmitra_booking(uuid,text,text,text,text[]) from public;
grant execute on function public.create_showmitra_booking(uuid,text,text,text,text[]) to anon, authenticated;
 then
    raise exception 'Enter a valid email address.';
  end if;

  if p_seats is null or cardinality(p_seats) < 1 or cardinality(p_seats) > 10 then
    raise exception 'Select between 1 and 10 seats.';
  end if;

  if cardinality(p_seats) <> (select count(distinct s) from unnest(p_seats) s) then
    raise exception 'Duplicate seats were selected.';
  end if;

  if exists (select 1 from unnest(p_seats) s where s !~ '^S[0-9]{3}$') then
    raise exception 'Invalid seat selection. Refresh and select seats again.';
  end if;

  select * into v_show
  from public.showtimes
  where id = p_showtime_id
  for update;

  if not found then
    raise exception 'This show is no longer available.';
  end if;

  if coalesce(v_show.status,'active') <> 'active' then
    raise exception 'This show is not available for booking.';
  end if;

  if v_show.starts_at <= now() then
    raise exception 'This show has already started.';
  end if;

  v_count := cardinality(p_seats);

  -- Release expired unpaid seat holds before checking availability.
  with expired as (
    delete from public.booked_seats bs
    using public.bookings b
    where bs.booking_id = b.id
      and bs.showtime_id = p_showtime_id
      and bs.expires_at is not null
      and bs.expires_at <= now()
      and b.payment_status <> 'paid'
    returning bs.id
  )
  select count(*)::integer into v_expired_count from expired;

  if v_expired_count > 0 then
    update public.showtimes
    set available_seats = least(total_seats, available_seats + v_expired_count)
    where id = p_showtime_id;

    update public.bookings
    set booking_status = 'cancelled'
    where showtime_id = p_showtime_id
      and payment_status <> 'paid'
      and booking_status = 'pending'
      and created_at <= now() - interval '10 minutes';
  end if;

  if v_show.available_seats + v_expired_count < v_count then
    raise exception 'Not enough seats are available.';
  end if;

  if exists (
    select 1 from public.booked_seats
    where showtime_id = p_showtime_id
      and seat_label = any(p_seats)
  ) then
    raise exception 'One or more selected seats have just been booked. Please choose different seats.';
  end if;

  v_ticket_price := v_show.ticket_price * v_count;
  v_gst := round((v_ticket_price + v_fee) * 0.18, 2);
  v_total := v_ticket_price + v_fee + v_gst;
  v_booking_reference := 'SM-' || upper(substr(replace(gen_random_uuid()::text,'-',''),1,12));

  -- Populate both the original booking columns and checkout breakdown columns.
  insert into public.bookings(
    booking_reference, customer_name, customer_email, customer_phone,
    booking_type, showtime_id, quantity, total_amount,
    payment_status, booking_status, seat_count, ticket_price,
    booking_fee, gst_amount
  ) values (
    v_booking_reference, trim(p_customer_name), lower(trim(p_customer_email)),
    trim(p_customer_mobile), 'movie', p_showtime_id, v_count, v_total,
    'pending', 'pending', v_count, v_ticket_price, v_fee, v_gst
  ) returning id into v_booking_id;

  insert into public.booked_seats(booking_id, showtime_id, seat_label, expires_at)
  select v_booking_id, p_showtime_id, s, now() + interval '10 minutes'
  from unnest(p_seats) s;

  update public.showtimes
  set available_seats = available_seats - v_count
  where id = p_showtime_id;

  return jsonb_build_object(
    'booking_id', v_booking_id,
    'booking_reference', v_booking_reference,
    'ticket_price', v_ticket_price,
    'booking_fee', v_fee,
    'gst_amount', v_gst,
    'total_amount', v_total,
    'seats', to_jsonb(p_seats)
  );
end;
$$;

revoke all on function public.create_showmitra_booking(uuid,text,text,text,text[]) from public;
grant execute on function public.create_showmitra_booking(uuid,text,text,text,text[]) to anon, authenticated;
