-- ShowMitra centralized event payments foundation.
-- Provider-neutral schema. This migration does NOT connect a live gateway or mark payments as successful.
-- Existing direct-UPI bookings remain supported; centralized payments are opt-in per event.

ALTER TABLE public.events
  ADD COLUMN IF NOT EXISTS centralized_payments_enabled boolean NOT NULL DEFAULT false,
  ADD COLUMN IF NOT EXISTS platform_fee_per_ticket numeric(10,2) NOT NULL DEFAULT 0;

ALTER TABLE public.events
  DROP CONSTRAINT IF EXISTS events_platform_fee_per_ticket_check;
ALTER TABLE public.events
  ADD CONSTRAINT events_platform_fee_per_ticket_check
  CHECK (platform_fee_per_ticket >= 0);

ALTER TABLE public.event_ticket_types
  ADD COLUMN IF NOT EXISTS quantity_reserved integer NOT NULL DEFAULT 0;

ALTER TABLE public.event_ticket_types
  DROP CONSTRAINT IF EXISTS event_ticket_types_quantity_reserved_check;
ALTER TABLE public.event_ticket_types
  ADD CONSTRAINT event_ticket_types_quantity_reserved_check
  CHECK (quantity_reserved >= 0 AND quantity_sold + quantity_reserved <= quantity_total);

ALTER TABLE public.event_bookings
  ALTER COLUMN upi_transaction_id DROP NOT NULL,
  ALTER COLUMN payment_proof_path DROP NOT NULL,
  ADD COLUMN IF NOT EXISTS ticket_type_id uuid REFERENCES public.event_ticket_types(id) ON DELETE RESTRICT,
  ADD COLUMN IF NOT EXISTS payment_flow text NOT NULL DEFAULT 'manual_upi',
  ADD COLUMN IF NOT EXISTS platform_fee_amount numeric(10,2) NOT NULL DEFAULT 0,
  ADD COLUMN IF NOT EXISTS organizer_net_amount numeric(10,2) NOT NULL DEFAULT 0,
  ADD COLUMN IF NOT EXISTS total_amount numeric(10,2) NOT NULL DEFAULT 0;

ALTER TABLE public.event_bookings
  DROP CONSTRAINT IF EXISTS event_bookings_payment_flow_check;
ALTER TABLE public.event_bookings
  ADD CONSTRAINT event_bookings_payment_flow_check
  CHECK (payment_flow IN ('manual_upi','centralized'));

-- Allow the existing booking trigger to accept events configured for centralized payments,
-- while preserving the existing direct-UPI eligibility rules.
CREATE OR REPLACE FUNCTION public.prepare_showmitra_event_booking()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  ev public.events%ROWTYPE;
BEGIN
  SELECT * INTO ev FROM public.events WHERE id = NEW.event_id;

  IF NOT FOUND
     OR ev.status <> 'published'
     OR ev.starts_at <= now()
     OR NOT (
       coalesce(ev.centralized_payments_enabled, false)
       OR (
         coalesce(ev.event_payment_enabled, false)
         AND coalesce(ev.organizer_upi_id, '') <> ''
         AND coalesce(ev.organizer_qr_url, '') <> ''
       )
     ) THEN
    RAISE EXCEPTION 'This event is not accepting bookings.';
  END IF;

  IF NEW.ticket_quantity < 1 OR NEW.ticket_quantity > 10 THEN
    RAISE EXCEPTION 'Ticket quantity must be between 1 and 10.';
  END IF;

  IF NEW.payment_status <> 'pending' THEN
    RAISE EXCEPTION 'New bookings must start as pending.';
  END IF;

  NEW.unit_price := ev.price_from;
  NEW.ticket_amount := ev.price_from * NEW.ticket_quantity;
  NEW.organizer_commission_due := 15 * NEW.ticket_quantity;
  NEW.ticket_code := NULL;
  NEW.reviewed_at := NULL;
  NEW.admin_note := NULL;
  RETURN NEW;
END;
$$;

CREATE TABLE IF NOT EXISTS public.event_payment_orders (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  booking_id uuid NOT NULL UNIQUE REFERENCES public.event_bookings(id) ON DELETE RESTRICT,
  event_id uuid NOT NULL REFERENCES public.events(id) ON DELETE RESTRICT,
  ticket_type_id uuid NOT NULL REFERENCES public.event_ticket_types(id) ON DELETE RESTRICT,
  organizer_user_id uuid NOT NULL REFERENCES auth.users(id) ON DELETE RESTRICT,
  customer_user_id uuid NOT NULL REFERENCES auth.users(id) ON DELETE RESTRICT,
  ticket_quantity integer NOT NULL CHECK (ticket_quantity BETWEEN 1 AND 10),
  currency text NOT NULL DEFAULT 'INR' CHECK (currency = 'INR'),
  ticket_amount_paise bigint NOT NULL CHECK (ticket_amount_paise >= 0),
  platform_fee_paise bigint NOT NULL DEFAULT 0 CHECK (platform_fee_paise >= 0),
  gateway_fee_paise bigint NOT NULL DEFAULT 0 CHECK (gateway_fee_paise >= 0),
  total_amount_paise bigint NOT NULL CHECK (total_amount_paise >= 0),
  organizer_net_paise bigint NOT NULL CHECK (organizer_net_paise >= 0),
  payment_provider text NOT NULL DEFAULT 'unconfigured'
    CHECK (payment_provider IN ('unconfigured','sandbox','razorpay','cashfree','payu','phonepe','ccavenue')),
  environment text NOT NULL DEFAULT 'preintegration'
    CHECK (environment IN ('preintegration','sandbox','live')),
  status text NOT NULL DEFAULT 'created'
    CHECK (status IN ('created','pending','paid','failed','cancelled','refunded','expired')),
  idempotency_key text NOT NULL UNIQUE,
  provider_order_id text,
  provider_payment_id text,
  provider_reference text,
  expires_at timestamptz NOT NULL DEFAULT (now() + interval '10 minutes'),
  paid_at timestamptz,
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now(),
  CHECK (total_amount_paise = ticket_amount_paise + platform_fee_paise),
  CHECK (organizer_net_paise <= ticket_amount_paise)
);

CREATE INDEX IF NOT EXISTS event_payment_orders_event_created_idx
  ON public.event_payment_orders(event_id, created_at DESC);
CREATE INDEX IF NOT EXISTS event_payment_orders_organizer_created_idx
  ON public.event_payment_orders(organizer_user_id, created_at DESC);
CREATE INDEX IF NOT EXISTS event_payment_orders_status_created_idx
  ON public.event_payment_orders(status, created_at DESC);

CREATE TABLE IF NOT EXISTS public.organizer_settlements (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  payment_order_id uuid NOT NULL UNIQUE REFERENCES public.event_payment_orders(id) ON DELETE RESTRICT,
  event_id uuid NOT NULL REFERENCES public.events(id) ON DELETE RESTRICT,
  organizer_user_id uuid NOT NULL REFERENCES auth.users(id) ON DELETE RESTRICT,
  amount_paise bigint NOT NULL CHECK (amount_paise >= 0),
  currency text NOT NULL DEFAULT 'INR' CHECK (currency = 'INR'),
  status text NOT NULL DEFAULT 'awaiting_payment'
    CHECK (status IN ('awaiting_payment','pending','processing','paid','failed','on_hold','cancelled')),
  scheduled_for timestamptz,
  provider text,
  provider_transfer_id text,
  failure_reason text,
  paid_at timestamptz,
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now()
);

CREATE INDEX IF NOT EXISTS organizer_settlements_organizer_created_idx
  ON public.organizer_settlements(organizer_user_id, created_at DESC);
CREATE INDEX IF NOT EXISTS organizer_settlements_status_created_idx
  ON public.organizer_settlements(status, created_at DESC);

-- Store only the payment provider's beneficiary/account reference here.
-- Bank account numbers, IFSC details and KYC documents should be collected by the approved provider.
CREATE TABLE IF NOT EXISTS public.organizer_payment_profiles (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  organizer_user_id uuid NOT NULL REFERENCES auth.users(id) ON DELETE CASCADE,
  provider text NOT NULL
    CHECK (provider IN ('razorpay','cashfree','payu','phonepe','ccavenue')),
  provider_account_ref text,
  onboarding_status text NOT NULL DEFAULT 'not_started'
    CHECK (onboarding_status IN ('not_started','pending','verified','rejected','restricted')),
  verified_at timestamptz,
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now(),
  UNIQUE (organizer_user_id, provider)
);

CREATE TABLE IF NOT EXISTS public.payment_webhook_events (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  provider text NOT NULL,
  provider_event_id text NOT NULL,
  event_type text NOT NULL,
  payload jsonb NOT NULL DEFAULT '{}'::jsonb,
  received_at timestamptz NOT NULL DEFAULT now(),
  processed_at timestamptz,
  processing_error text,
  UNIQUE (provider, provider_event_id)
);

ALTER TABLE public.event_payment_orders ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.organizer_settlements ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.organizer_payment_profiles ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.payment_webhook_events ENABLE ROW LEVEL SECURITY;

REVOKE ALL ON public.event_payment_orders FROM anon, authenticated;
REVOKE ALL ON public.organizer_settlements FROM anon, authenticated;
REVOKE ALL ON public.organizer_payment_profiles FROM anon, authenticated;
REVOKE ALL ON public.payment_webhook_events FROM anon, authenticated;

GRANT SELECT ON public.event_payment_orders TO authenticated;
GRANT SELECT ON public.organizer_settlements TO authenticated;
GRANT SELECT ON public.organizer_payment_profiles TO authenticated;

DROP POLICY IF EXISTS "Customers and organizers view related payment orders" ON public.event_payment_orders;
CREATE POLICY "Customers and organizers view related payment orders"
ON public.event_payment_orders FOR SELECT TO authenticated
USING (
  customer_user_id = auth.uid()
  OR organizer_user_id = auth.uid()
  OR EXISTS (SELECT 1 FROM public.user_roles ur WHERE ur.user_id = auth.uid() AND ur.role = 'admin')
);

DROP POLICY IF EXISTS "Organizers and admins view settlements" ON public.organizer_settlements;
CREATE POLICY "Organizers and admins view settlements"
ON public.organizer_settlements FOR SELECT TO authenticated
USING (
  organizer_user_id = auth.uid()
  OR EXISTS (SELECT 1 FROM public.user_roles ur WHERE ur.user_id = auth.uid() AND ur.role = 'admin')
);

DROP POLICY IF EXISTS "Organizers and admins view payment profiles" ON public.organizer_payment_profiles;
CREATE POLICY "Organizers and admins view payment profiles"
ON public.organizer_payment_profiles FOR SELECT TO authenticated
USING (
  organizer_user_id = auth.uid()
  OR EXISTS (SELECT 1 FROM public.user_roles ur WHERE ur.user_id = auth.uid() AND ur.role = 'admin')
);

-- Creates a pending marketplace order and reserves ticket inventory.
-- No payment is collected here. A provider adapter/webhook must later confirm payment.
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
  v_ticket_paise bigint;
  v_fee_paise bigint;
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
     OR coalesce(p_customer_mobile, '') !~ '^[0-9]{10} '^[A-Z0-9._%+-]+@[A-Z0-9.-]+\.[A-Z]{2,}$'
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
  v_ticket_paise := round(v_ticket_amount * 100)::bigint;
  v_fee_paise := round(v_platform_fee * 100)::bigint;
  v_total_paise := v_ticket_paise + v_fee_paise;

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
      organizer_net_amount = v_ticket_amount,
      total_amount = v_total_paise / 100.0,
      payment_flow = 'centralized'
  WHERE id = v_booking_id;

  UPDATE public.event_ticket_types
  SET quantity_reserved = quantity_reserved + p_ticket_quantity
  WHERE id = p_ticket_type_id;

  INSERT INTO public.event_payment_orders (
    booking_id, event_id, ticket_type_id, organizer_user_id, customer_user_id,
    ticket_quantity, ticket_amount_paise, platform_fee_paise,
    total_amount_paise, organizer_net_paise, idempotency_key
  ) VALUES (
    v_booking_id, p_event_id, p_ticket_type_id, v_event.organizer_user_id, auth.uid(),
    p_ticket_quantity, v_ticket_paise, v_fee_paise,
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
    'total_amount_paise', v_total_paise,
    'organizer_net_paise', v_ticket_paise,
    'currency', 'INR'
  );
END;
$$;

REVOKE ALL ON FUNCTION public.create_event_marketplace_order(uuid,uuid,integer,text,text,text,text) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.create_event_marketplace_order(uuid,uuid,integer,text,text,text,text) TO authenticated;

COMMENT ON TABLE public.event_payment_orders IS
'Provider-neutral marketplace payment orders. Orders remain unpaid until a verified provider callback marks them paid.';
COMMENT ON TABLE public.organizer_settlements IS
'Organizer payout ledger. Rows begin awaiting_payment and must only become payable after a verified successful payment.';
COMMENT ON TABLE public.organizer_payment_profiles IS
'Stores provider beneficiary references and onboarding status only; sensitive bank/KYC data is held by the payment provider.';

NOTIFY pgrst, 'reload schema';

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
  v_ticket_paise := round(v_ticket_amount * 100)::bigint;
  v_fee_paise := round(v_platform_fee * 100)::bigint;
  v_total_paise := v_ticket_paise + v_fee_paise;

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
      organizer_net_amount = v_ticket_amount,
      total_amount = v_total_paise / 100.0,
      payment_flow = 'centralized'
  WHERE id = v_booking_id;

  UPDATE public.event_ticket_types
  SET quantity_reserved = quantity_reserved + p_ticket_quantity
  WHERE id = p_ticket_type_id;

  INSERT INTO public.event_payment_orders (
    booking_id, event_id, ticket_type_id, organizer_user_id, customer_user_id,
    ticket_quantity, ticket_amount_paise, platform_fee_paise,
    total_amount_paise, organizer_net_paise, idempotency_key
  ) VALUES (
    v_booking_id, p_event_id, p_ticket_type_id, v_event.organizer_user_id, auth.uid(),
    p_ticket_quantity, v_ticket_paise, v_fee_paise,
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
    'total_amount_paise', v_total_paise,
    'organizer_net_paise', v_ticket_paise,
    'currency', 'INR'
  );
END;
$$;

REVOKE ALL ON FUNCTION public.create_event_marketplace_order(uuid,uuid,integer,text,text,text,text) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.create_event_marketplace_order(uuid,uuid,integer,text,text,text,text) TO authenticated;

COMMENT ON TABLE public.event_payment_orders IS
'Provider-neutral marketplace payment orders. Orders remain unpaid until a verified provider callback marks them paid.';
COMMENT ON TABLE public.organizer_settlements IS
'Organizer payout ledger. Rows begin awaiting_payment and must only become payable after a verified successful payment.';
COMMENT ON TABLE public.organizer_payment_profiles IS
'Stores provider beneficiary references and onboarding status only; sensitive bank/KYC data is held by the payment provider.';

NOTIFY pgrst, 'reload schema';
