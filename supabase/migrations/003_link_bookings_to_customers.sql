-- ShowMitra: link movie bookings to signed-in customers.
-- Guest bookings remain supported; user_id is NULL for guests.
-- Run this migration once in Supabase SQL Editor.

alter table public.bookings
  add column if not exists user_id uuid references auth.users(id) on delete set null;

create index if not exists bookings_user_created_idx
  on public.bookings (user_id, created_at desc);

-- Customers can read only their own bookings.
drop policy if exists "Customers can view their own bookings" on public.bookings;
create policy "Customers can view their own bookings"
  on public.bookings
  for select
  to authenticated
  using (auth.uid() = user_id);

grant select on public.bookings to authenticated;

-- Replace the existing booking function while retaining its current signature.
-- The customer identity is taken from the verified Supabase session, never
-- from a browser-supplied user ID.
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

  if p_customer_email !~* '^[A-Z0-9._%+-]+@[A-Z0-9.-]+\\.[A-Z]{2,}$' then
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
    user_id, showtime_id, customer_name, customer_mobile, customer_email,
    seat_count, ticket_price, booking_fee, gst_amount, total_amount
  ) values (
    auth.uid(), p_showtime_id, trim(p_customer_name), trim(p_customer_mobile),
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
