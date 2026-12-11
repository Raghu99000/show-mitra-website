-- ShowMitra platform fee update: Rs 20 + 18% GST per ticket.
-- Ticket price is treated as GST-inclusive; this migration taxes only the platform fee.
-- Run this script in Supabase SQL Editor. It updates the server-side booking calculation.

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
  v_fee numeric(10,2) := 20;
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

  if p_customer_email !~* '^[A-Z0-9._%+-]+@[A-Z0-9.-]+\.[A-Z]{2,}' then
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
  -- Ticket price is treated as GST-inclusive; GST here applies only to ShowMitra's platform fee.
  v_gst := round(v_fee * 0.18, 2);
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
