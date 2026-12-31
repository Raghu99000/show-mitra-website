-- Allow the trusted server-side payment API to create event bookings while
-- retaining the authenticated-user binding for browser-originated inserts.
CREATE OR REPLACE FUNCTION public.set_event_booking_customer()
RETURNS trigger
LANGUAGE plpgsql
SECURITY INVOKER
SET search_path = public
AS $$
BEGIN
  IF current_user = 'service_role' THEN
    IF NEW.user_id IS NULL THEN
      RAISE EXCEPTION 'A customer account is required.';
    END IF;
    RETURN NEW;
  END IF;
  IF auth.uid() IS NULL THEN
    RAISE EXCEPTION 'Please log in to book an event.';
  END IF;
  NEW.user_id := auth.uid();
  RETURN NEW;
END;
$$;
NOTIFY pgrst, 'reload schema';
