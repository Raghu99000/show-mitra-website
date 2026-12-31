-- ShowMitra movie platform fee alignment.
-- Movie checkout displays ₹20 per ticket; keep the database amount authoritative.
ALTER TABLE public.bookings
  ALTER COLUMN booking_fee SET DEFAULT 20;

CREATE OR REPLACE FUNCTION public.create_showmitra_booking(
  p_showtime_id uuid,
  p_customer_name text,
  p_customer_mobile text,
  p_customer_email text,
  p_seats text[]
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_show public.showtimes%ROWTYPE;
  v_booking_id uuid;
  v_booking_reference text;
  v_count integer;
  v_ticket_price numeric(10,2);
  v_fee numeric(10,2) := 20;
  v_gst numeric(10,2);
  v_total numeric(10,2);
  v_expired_count integer := 0;
BEGIN
  IF nullif(trim(p_customer_name),'') IS NULL
     OR nullif(trim(p_customer_mobile),'') IS NULL
     OR nullif(trim(p_customer_email),'') IS NULL THEN
    RAISE EXCEPTION 'Please enter your name, mobile number and email.';
  END IF;
  IF p_customer_mobile !~ '^[0-9]{10}$' THEN
    RAISE EXCEPTION 'Enter a valid 10-digit mobile number.';
  END IF;
  IF p_customer_email !~* '^[A-Z0-9._%+-]+@[A-Z0-9.-]+\.[A-Z]{2,}$' THEN
    RAISE EXCEPTION 'Enter a valid email address.';
  END IF;
  IF p_seats IS NULL OR cardinality(p_seats) < 1 OR cardinality(p_seats) > 10 THEN
    RAISE EXCEPTION 'Select between 1 and 10 seats.';
  END IF;
  IF cardinality(p_seats) <> (SELECT count(DISTINCT s) FROM unnest(p_seats) s) THEN
    RAISE EXCEPTION 'Duplicate seats were selected.';
  END IF;
  IF EXISTS (SELECT 1 FROM unnest(p_seats) s WHERE s !~ '^S[0-9]{3}$') THEN
    RAISE EXCEPTION 'Invalid seat selection. Refresh and select seats again.';
  END IF;

  SELECT * INTO v_show
  FROM public.showtimes
  WHERE id = p_showtime_id
  FOR UPDATE;
  IF NOT FOUND OR coalesce(v_show.status,'active') <> 'active' OR v_show.starts_at <= now() THEN
    RAISE EXCEPTION 'This show is no longer available.';
  END IF;

  v_count := cardinality(p_seats);

  WITH expired AS (
    DELETE FROM public.booked_seats bs
    USING public.bookings b
    WHERE bs.booking_id = b.id
      AND bs.showtime_id = p_showtime_id
      AND bs.expires_at IS NOT NULL
      AND bs.expires_at <= now()
      AND b.payment_status <> 'paid'
    RETURNING bs.id
  )
  SELECT count(*)::integer INTO v_expired_count FROM expired;

  IF v_expired_count > 0 THEN
    UPDATE public.showtimes
    SET available_seats = least(total_seats, available_seats + v_expired_count)
    WHERE id = p_showtime_id;
    UPDATE public.bookings
    SET booking_status = 'cancelled'
    WHERE showtime_id = p_showtime_id
      AND payment_status <> 'paid'
      AND booking_status = 'pending'
      AND created_at <= now() - interval '10 minutes';
  END IF;

  IF v_show.available_seats + v_expired_count < v_count THEN
    RAISE EXCEPTION 'Not enough seats are available.';
  END IF;
  IF EXISTS (
    SELECT 1 FROM public.booked_seats
    WHERE showtime_id = p_showtime_id AND seat_label = ANY(p_seats)
  ) THEN
    RAISE EXCEPTION 'One or more selected seats have just been booked. Please choose different seats.';
  END IF;

  v_ticket_price := v_show.ticket_price * v_count;
  v_gst := round((v_ticket_price + v_fee) * 0.18, 2);
  v_total := v_ticket_price + v_fee + v_gst;
  v_booking_reference := 'SM-' || upper(substr(replace(gen_random_uuid()::text,'-',''),1,12));

  INSERT INTO public.bookings(
    user_id, booking_reference, customer_name, customer_email, customer_phone,
    booking_type, showtime_id, quantity, total_amount,
    payment_status, booking_status, seat_count, ticket_price, booking_fee, gst_amount
  ) VALUES (
    auth.uid(), v_booking_reference, trim(p_customer_name), lower(trim(p_customer_email)),
    trim(p_customer_mobile), 'movie', p_showtime_id, v_count, v_total,
    'pending', 'pending', v_count, v_ticket_price, v_fee, v_gst
  ) RETURNING id INTO v_booking_id;

  INSERT INTO public.booked_seats(booking_id, showtime_id, seat_label, expires_at)
  SELECT v_booking_id, p_showtime_id, s, now() + interval '10 minutes'
  FROM unnest(p_seats) s;

  UPDATE public.showtimes
  SET available_seats = available_seats - v_count
  WHERE id = p_showtime_id;

  RETURN jsonb_build_object(
    'booking_id', v_booking_id,
    'booking_reference', v_booking_reference,
    'ticket_price', v_ticket_price,
    'booking_fee', v_fee,
    'gst_amount', v_gst,
    'total_amount', v_total,
    'seats', to_jsonb(p_seats)
  );
END;
$$;

REVOKE ALL ON FUNCTION public.create_showmitra_booking(uuid,text,text,text,text[]) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.create_showmitra_booking(uuid,text,text,text,text[]) TO anon, authenticated;
NOTIFY pgrst, 'reload schema';
