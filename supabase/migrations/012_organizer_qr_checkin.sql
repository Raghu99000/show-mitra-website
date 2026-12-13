-- ShowMitra organizer QR check-in: one-time, event-scoped ticket validation.
ALTER TABLE public.event_bookings
  ADD COLUMN IF NOT EXISTS checked_in_at timestamptz,
  ADD COLUMN IF NOT EXISTS checked_in_by uuid REFERENCES auth.users(id) ON DELETE SET NULL;

CREATE INDEX IF NOT EXISTS event_bookings_event_checked_in_idx
  ON public.event_bookings(event_id, checked_in_at);

CREATE OR REPLACE FUNCTION public.organizer_check_in_event_ticket(
  p_ticket_code text,
  p_event_id uuid
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_booking public.event_bookings%ROWTYPE;
  v_event_title text;
BEGIN
  IF auth.uid() IS NULL THEN
    RETURN jsonb_build_object('status','unauthorized','message','Please log in as the event organizer.');
  END IF;

  SELECT title INTO v_event_title
  FROM public.events
  WHERE id = p_event_id AND organizer_user_id = auth.uid();

  IF v_event_title IS NULL THEN
    RETURN jsonb_build_object('status','forbidden','message','This event does not belong to your organizer account.');
  END IF;

  SELECT * INTO v_booking
  FROM public.event_bookings
  WHERE ticket_code = trim(p_ticket_code)
    AND event_id = p_event_id
  LIMIT 1;

  IF NOT FOUND THEN
    RETURN jsonb_build_object('status','invalid','message','Ticket not found for this event.');
  END IF;

  IF v_booking.payment_status IS DISTINCT FROM 'approved' THEN
    RETURN jsonb_build_object('status','unpaid','message','Payment is not approved. Do not allow entry.');
  END IF;

  UPDATE public.event_bookings
  SET checked_in_at = now(), checked_in_by = auth.uid()
  WHERE id = v_booking.id AND checked_in_at IS NULL
  RETURNING * INTO v_booking;

  IF NOT FOUND THEN
    RETURN jsonb_build_object(
      'status','already_used',
      'message','This ticket has already been scanned.',
      'checked_in_at',(SELECT checked_in_at FROM public.event_bookings WHERE id = v_booking.id),
      'customer_name',v_booking.customer_name,
      'ticket_quantity',v_booking.ticket_quantity
    );
  END IF;

  RETURN jsonb_build_object(
    'status','checked_in',
    'message','Valid ticket. Entry approved.',
    'event_title',v_event_title,
    'customer_name',v_booking.customer_name,
    'ticket_quantity',v_booking.ticket_quantity,
    'checked_in_at',v_booking.checked_in_at
  );
END;
$$;

REVOKE ALL ON FUNCTION public.organizer_check_in_event_ticket(text, uuid) FROM PUBLIC;
REVOKE ALL ON FUNCTION public.organizer_check_in_event_ticket(text, uuid) FROM anon;
GRANT EXECUTE ON FUNCTION public.organizer_check_in_event_ticket(text, uuid) TO authenticated;

NOTIFY pgrst, 'reload schema';
