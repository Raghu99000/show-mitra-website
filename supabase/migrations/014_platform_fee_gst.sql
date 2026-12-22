-- ShowMitra centralized event payments: GST on platform fee.
-- Applies 18% GST to the platform fee only. Does not enable centralized checkout on any event.

ALTER TABLE public.events
  ADD COLUMN IF NOT EXISTS platform_fee_gst_rate numeric(5,2) NOT NULL DEFAULT 18;

ALTER TABLE public.events
  DROP CONSTRAINT IF EXISTS events_platform_fee_gst_rate_check;
ALTER TABLE public.events
  ADD CONSTRAINT events_platform_fee_gst_rate_check
  CHECK (platform_fee_gst_rate >= 0 AND platform_fee_gst_rate <= 100);

ALTER TABLE public.events
  ALTER COLUMN platform_fee_per_ticket SET DEFAULT 25;

-- Apply the agreed fee to existing events that still have the previous zero default.
UPDATE public.events
SET platform_fee_per_ticket = 25,
    platform_fee_gst_rate = 18
WHERE platform_fee_per_ticket = 0;

ALTER TABLE public.event_bookings
  ADD COLUMN IF NOT EXISTS platform_fee_gst_amount numeric(10,2) NOT NULL DEFAULT 0;

ALTER TABLE public.event_payment_orders
  ADD COLUMN IF NOT EXISTS platform_fee_gst_paise bigint NOT NULL DEFAULT 0
  CHECK (platform_fee_gst_paise >= 0);

-- Replace the original total check so GST on the platform fee is included.
ALTER TABLE public.event_payment_orders
  DROP CONSTRAINT IF EXISTS event_payment_orders_check;
ALTER TABLE public.event_payment_orders
  DROP CONSTRAINT IF EXISTS event_payment_orders_total_includes_fee_gst_check;
ALTER TABLE public.event_payment_orders
  ADD CONSTRAINT event_payment_orders_total_includes_fee_gst_check
  CHECK (total_amount_paise = ticket_amount_paise + platform_fee_paise + platform_fee_gst_paise);

CREATE OR REPLACE FUNCTION public.create_event_marketplace_order(
  p_event_id uuid,
  p_ticket_type_id uuid,
  p_ticket_quantity integer,
  p_customer_name text,
  p_customer_mobile text,
  p_customer_email text,
  p_idempotency_key text
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_event public.events%ROWTYPE;
  v_ticket public.event_ticket_types%ROWTYPE;
  v_booking_id uuid;
  v_order_id uuid;
  v_unit_price numeric(10,2);
  v_ticket_amount numeric(10,2);
  v_platform_fee numeric(10,2);
  v_platform_fee_gst numeric(10,2);
  v_ticket_paise bigint;
  v_fee_paise bigint;
  v_fee_gst_paise bigint;
  v_total_paise bigint;
  v_existing public.event_payment_orders%ROWTYPE;
BEGIN
  IF auth.uid() IS NULL THEN
    RAISE EXCEPTION 'Please log in before booking.';
  END IF;
  IF p_ticket_quantity IS NULL OR p_ticket_quantity < 1 OR p_ticket_quantity > 10 THEN
    RAISE EXCEPTION 'Select between 1 and 10 tickets.';
  END IF;
  IF nullif(trim(p_customer_name), '') IS NULL
     OR coalesce(p_customer_mobile, '') !~ '^[0-9]{10}$'
     OR coalesce(p_customer_email, '') !~* '^[A-Z0-9._%+-]+@[A-Z0-9.-]+\.[A-Z]{2,}$'
     OR length(coalesce(p_idempotency_key, '')) < 12 THEN
    RAISE EXCEPTION 'Enter valid customer details and retry the booking.';
  END IF;

  SELECT * INTO v_existing
  FROM public.event_payment_orders
  WHERE idempotency_key = p_idempotency_key;

  IF FOUND THEN
    IF v_existing.customer_user_id <> auth.uid() THEN
      RAISE EXCEPTION 'This booking request key has already been used.';
    END IF;
    RETURN jsonb_build_object(
      'booking_id', v_existing.booking_id,
      'payment_order_id', v_existing.id,
      'status', v_existing.status,
      'total_amount_paise', v_existing.total_amount_paise,
      'currency', v_existing.currency
    );
  END IF;

  SELECT * INTO v_event
  FROM public.events
  WHERE id = p_event_id
  FOR SHARE;

  IF NOT FOUND
     OR v_event.status <> 'published'
     OR v_event.starts_at <= now()
     OR NOT coalesce(v_event.centralized_payments_enabled, false)
     OR v_event.organizer_user_id IS NULL THEN
    RAISE EXCEPTION 'This event is not accepting ShowMitra checkout bookings.';
  END IF;

  SELECT * INTO v_ticket
  FROM public.event_ticket_types
  WHERE id = p_ticket_type_id
    AND event_id = p_event_id
    AND is_active = true
  FOR UPDATE;

  IF NOT FOUND THEN
    RAISE EXCEPTION 'The selected ticket category is unavailable.';
  END IF;
  IF v_ticket.quantity_total <= 0
     OR v_ticket.quantity_sold + v_ticket.quantity_reserved + p_ticket_quantity > v_ticket.quantity_total THEN
    RAISE EXCEPTION 'Not enough tickets are available in this category.';
  END IF;

  v_unit_price := v_ticket.price;
  v_ticket_amount := round(v_unit_price * p_ticket_quantity, 2);
  v_platform_fee := round(v_event.platform_fee_per_ticket * p_ticket_quantity, 2);
  v_platform_fee_gst := round(v_platform_fee * v_event.platform_fee_gst_rate / 100, 2);
  v_ticket_paise := round(v_ticket_amount * 100)::bigint;
  v_fee_paise := round(v_platform_fee * 100)::bigint;
  v_fee_gst_paise := round(v_platform_fee_gst * 100)::bigint;
  v_total_paise := v_ticket_paise + v_fee_paise + v_fee_gst_paise;

  INSERT INTO public.event_bookings (
    id, event_id, customer_name, customer_mobile, customer_email,
    ticket_quantity, upi_transaction_id, payment_proof_path, payment_status
  ) VALUES (
    gen_random_uuid(), p_event_id, trim(p_customer_name), trim(p_customer_mobile),
    lower(trim(p_customer_email)), p_ticket_quantity, NULL, NULL, 'pending'
  ) RETURNING id INTO v_booking_id;

  UPDATE public.event_bookings
  SET ticket_type_id = p_ticket_type_id,
      unit_price = v_unit_price,
      ticket_amount = v_ticket_amount,
      organizer_commission_due = 0,
      platform_fee_amount = v_platform_fee,
      platform_fee_gst_amount = v_platform_fee_gst,
      organizer_net_amount = v_ticket_amount,
      total_amount = v_total_paise / 100.0,
      payment_flow = 'centralized'
  WHERE id = v_booking_id;

  UPDATE public.event_ticket_types
  SET quantity_reserved = quantity_reserved + p_ticket_quantity
  WHERE id = p_ticket_type_id;

  INSERT INTO public.event_payment_orders (
    booking_id, event_id, ticket_type_id, organizer_user_id, customer_user_id,
    ticket_quantity, ticket_amount_paise, platform_fee_paise, platform_fee_gst_paise,
    total_amount_paise, organizer_net_paise, idempotency_key
  ) VALUES (
    v_booking_id, p_event_id, p_ticket_type_id, v_event.organizer_user_id, auth.uid(),
    p_ticket_quantity, v_ticket_paise, v_fee_paise, v_fee_gst_paise,
    v_total_paise, v_ticket_paise, p_idempotency_key
  ) RETURNING id INTO v_order_id;

  INSERT INTO public.organizer_settlements (
    payment_order_id, event_id, organizer_user_id, amount_paise, status
  ) VALUES (
    v_order_id, p_event_id, v_event.organizer_user_id, v_ticket_paise, 'awaiting_payment'
  );

  RETURN jsonb_build_object(
    'booking_id', v_booking_id,
    'payment_order_id', v_order_id,
    'status', 'created',
    'ticket_amount_paise', v_ticket_paise,
    'platform_fee_paise', v_fee_paise,
    'platform_fee_gst_paise', v_fee_gst_paise,
    'total_amount_paise', v_total_paise,
    'organizer_net_paise', v_ticket_paise,
    'currency', 'INR'
  );
END;
$$;

REVOKE ALL ON FUNCTION public.create_event_marketplace_order(uuid,uuid,integer,text,text,text,text) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.create_event_marketplace_order(uuid,uuid,integer,text,text,text,text) TO authenticated;

COMMENT ON COLUMN public.events.platform_fee_per_ticket IS
'ShowMitra platform fee per ticket in INR, before GST. Default is INR 25.';
COMMENT ON COLUMN public.events.platform_fee_gst_rate IS
'GST percentage applied to the ShowMitra platform fee only. Default is 18 percent.';

NOTIFY pgrst, 'reload schema';
