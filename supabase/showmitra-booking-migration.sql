-- ShowMitra booking system migration
-- Run once in Supabase SQL Editor.

create table if not exists public.bookings (
  id uuid primary key default gen_random_uuid(),
  showtime_id uuid not null references public.showtimes(id) on delete restrict,
  customer_name text not null,
  customer_mobile text not null,
  customer_email text not null,
  seat_count integer not null check (seat_count > 0),
  ticket_price numeric(10,2) not null,
  booking_fee numeric(10,2) not null default 30,
  gst_amount numeric(10,2) not null,
  total_amount numeric(10,2) not null,
  booking_status text not null default 'pending_payment'
    check (booking_status in ('pending_payment','confirmed','cancelled')),
  payment_status text not null default 'demo_pending'
    check (payment_status in ('demo_pending','paid','failed','refunded')),
  created_at timestamptz not null default now()
);

create table if not exists public.booked_seats (
  id uuid primary key default gen_random_uuid(),
  booking_id uuid not null references public.bookings(id) on delete cascade,
  showtime_id uuid not null references public.showtimes(id) on delete restrict,
  seat_label text not null,
  created_at timestamptz not null default now(),
  constraint booked_seats_showtime_seat_unique unique(showtime_id, seat_label)
);

create index if not exists bookings_showtime_idx on public.bookings(showtime_id);
create index if not exists booked_seats_booking_idx on public.booked_seats(booking_id);

alter table public.bookings enable row level security;
alter table public.booked_seats enable row level security;

drop policy if exists "Public can view booked seats" on public.booked_seats;
create policy "Public can view booked seats"
on public.booked_seats for select to anon, authenticated
using (true);

revoke all on public.bookings from anon, authenticated;
revoke insert, update, delete on public.booked_seats from anon, authenticated;
grant select on public.booked_seats to anon, authenticated;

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
  v_count integer;
  v_ticket_price numeric(10,2);
  v_fee numeric(10,2) := 30;
  v_gst numeric(10,2);
  v_total numeric(10,2);
begin
  if nullif(trim(p_customer_name),'') is null
     or nullif(trim(p_customer_mobile),'') is null
     or nullif(trim(p_customer_email),'') is null then
    raise exception 'Please enter your name, mobile number and email.';
  end if;

  if p_customer_mobile !~ '^[0-9]{10}$' then
    raise exception 'Enter a valid 10-digit mobile number.';
  end if;

  if p_customer_email !~* '^[A-Z0-9._%+-]+@[A-Z0-9.-]+\.[A-Z]{2,}$' then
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

  if v_show.available_seats < v_count then
    raise exception 'Not enough seats are available.';
  end if;

  if (select count(*) from public.booked_seats
      where showtime_id = p_showtime_id
        and seat_label = any(p_seats)) > 0 then
    raise exception 'One or more selected seats have just been booked. Please choose different seats.';
  end if;

  v_ticket_price := v_show.ticket_price * v_count;
  v_gst := round((v_ticket_price + v_fee) * 0.18, 2);
  v_total := v_ticket_price + v_fee + v_gst;

  insert into public.bookings(
    showtime_id, customer_name, customer_mobile, customer_email,
    seat_count, ticket_price, booking_fee, gst_amount, total_amount
  ) values (
    p_showtime_id, trim(p_customer_name), trim(p_customer_mobile),
    lower(trim(p_customer_email)), v_count, v_ticket_price,
    v_fee, v_gst, v_total
  ) returning id into v_booking_id;

  insert into public.booked_seats(booking_id, showtime_id, seat_label)
  select v_booking_id, p_showtime_id, s
  from unnest(p_seats) s;

  update public.showtimes
  set available_seats = available_seats - v_count
  where id = p_showtime_id;

  return jsonb_build_object(
    'booking_id', v_booking_id,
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
