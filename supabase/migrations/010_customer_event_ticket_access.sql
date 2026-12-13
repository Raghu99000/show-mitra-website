-- ShowMitra: link event bookings to the authenticated customer account.
-- Run once in the Supabase SQL Editor before deploying the customer ticket UI.
-- Existing guest bookings remain unlinked; do not auto-claim by an unverified mobile number.

ALTER TABLE public.event_bookings
  ADD COLUMN IF NOT EXISTS user_id uuid REFERENCES auth.users(id) ON DELETE SET NULL;

CREATE INDEX IF NOT EXISTS event_bookings_user_created_idx
  ON public.event_bookings (user_id, created_at DESC);

-- Safely attach older bookings only when their stored email matches a
-- Supabase account with a confirmed email address. Never claim by mobile alone.
UPDATE public.event_bookings AS b
SET user_id = u.id
FROM auth.users AS u
WHERE b.user_id IS NULL
  AND b.customer_email IS NOT NULL
  AND btrim(b.customer_email) <> ''
  AND lower(btrim(b.customer_email)) = lower(u.email)
  AND u.email_confirmed_at IS NOT NULL;

-- Bind every browser-created event booking to the verified Supabase session.
-- This prevents a client from assigning a booking to another customer's user ID.
CREATE OR REPLACE FUNCTION public.set_event_booking_customer()
RETURNS trigger
LANGUAGE plpgsql
SECURITY INVOKER
SET search_path = public
AS $$
BEGIN
  IF auth.uid() IS NULL THEN
    RAISE EXCEPTION 'Please log in to book an event.';
  END IF;

  NEW.user_id := auth.uid();
  RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS set_event_booking_customer_before_insert
  ON public.event_bookings;

CREATE TRIGGER set_event_booking_customer_before_insert
BEFORE INSERT ON public.event_bookings
FOR EACH ROW
EXECUTE FUNCTION public.set_event_booking_customer();

-- Customer account reads are scoped to the signed-in user's own bookings.
DO $$
BEGIN
  IF NOT EXISTS (
    SELECT 1 FROM pg_policies
    WHERE schemaname = 'public'
      AND tablename = 'event_bookings'
      AND policyname = 'Customers can view their own event bookings'
  ) THEN
    CREATE POLICY "Customers can view their own event bookings"
      ON public.event_bookings
      FOR SELECT
      TO authenticated
      USING (auth.uid() = user_id);
  END IF;
END;
$$;

GRANT SELECT ON public.event_bookings TO authenticated;
