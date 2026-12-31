-- ShowMitra automatic Razorpay event checkout. Additive: preserves historical UPI bookings.
ALTER TABLE public.event_bookings
  ALTER COLUMN upi_transaction_id DROP NOT NULL,
  ALTER COLUMN payment_proof_path DROP NOT NULL,
  ADD COLUMN IF NOT EXISTS ticket_type_id uuid REFERENCES public.event_ticket_types(id) ON DELETE RESTRICT,
  ADD COLUMN IF NOT EXISTS razorpay_order_id text,
  ADD COLUMN IF NOT EXISTS razorpay_payment_id text,
  ADD COLUMN IF NOT EXISTS razorpay_signature text;

CREATE UNIQUE INDEX IF NOT EXISTS event_bookings_razorpay_payment_uidx
  ON public.event_bookings(razorpay_payment_id) WHERE razorpay_payment_id IS NOT NULL;

CREATE OR REPLACE FUNCTION public.prepare_showmitra_event_booking()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path=public AS $$
DECLARE ev public.events%ROWTYPE; tt public.event_ticket_types%ROWTYPE;
BEGIN
  SELECT * INTO ev FROM public.events WHERE id=NEW.event_id;
  IF NOT FOUND OR ev.status <> 'published' OR ev.starts_at <= now() THEN
    RAISE EXCEPTION 'This event is not accepting bookings.';
  END IF;
  IF NEW.ticket_quantity < 1 OR NEW.ticket_quantity > 10 THEN
    RAISE EXCEPTION 'Ticket quantity must be between 1 and 10.';
  END IF;
  IF NEW.ticket_type_id IS NOT NULL THEN
    SELECT * INTO tt FROM public.event_ticket_types
    WHERE id=NEW.ticket_type_id AND event_id=NEW.event_id AND is_active=true;
    IF NOT FOUND THEN RAISE EXCEPTION 'Selected ticket type is unavailable.'; END IF;
    NEW.unit_price := tt.price;
  ELSE
    NEW.unit_price := ev.price_from;
  END IF;
  IF NEW.unit_price IS NULL OR NEW.unit_price <= 0 THEN RAISE EXCEPTION 'Ticket price is invalid.'; END IF;
  NEW.ticket_amount := NEW.unit_price * NEW.ticket_quantity;
  NEW.organizer_commission_due := 15 * NEW.ticket_quantity;
  NEW.ticket_code := NULL; NEW.reviewed_at := NULL; NEW.admin_note := NULL;
  RETURN NEW;
END; $$;

-- Server-only finalization: payment verification occurs in the API before this RPC.
CREATE OR REPLACE FUNCTION public.finalize_showmitra_event_razorpay(
 p_booking_id uuid, p_order_id text, p_payment_id text, p_signature text
) RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=public AS $$
DECLARE b public.event_bookings%ROWTYPE; tt public.event_ticket_types%ROWTYPE;
BEGIN
 SELECT * INTO b FROM public.event_bookings WHERE id=p_booking_id FOR UPDATE;
 IF NOT FOUND THEN RAISE EXCEPTION 'Booking not found.'; END IF;
 IF b.payment_status='approved' AND b.razorpay_payment_id=p_payment_id THEN
   RETURN jsonb_build_object('success',true,'ticket_code',b.ticket_code);
 END IF;
 IF b.payment_status <> 'pending' OR b.razorpay_order_id IS DISTINCT FROM p_order_id THEN
   RAISE EXCEPTION 'Booking/order mismatch or already processed.';
 END IF;
 IF b.ticket_type_id IS NOT NULL THEN
   SELECT * INTO tt FROM public.event_ticket_types WHERE id=b.ticket_type_id FOR UPDATE;
   IF NOT FOUND OR NOT tt.is_active THEN RAISE EXCEPTION 'Ticket type is unavailable.'; END IF;
   IF tt.quantity_total > 0 AND tt.quantity_sold + b.ticket_quantity > tt.quantity_total THEN
     RAISE EXCEPTION 'Tickets sold out. Contact ShowMitra support for your payment.';
   END IF;
   IF tt.quantity_total > 0 THEN
     UPDATE public.event_ticket_types SET quantity_sold=quantity_sold+b.ticket_quantity WHERE id=tt.id;
   END IF;
 END IF;
 UPDATE public.event_bookings SET payment_status='approved',
   ticket_code=gen_random_uuid(), razorpay_payment_id=p_payment_id,
   razorpay_signature=p_signature, reviewed_at=now()
 WHERE id=p_booking_id RETURNING * INTO b;
 RETURN jsonb_build_object('success',true,'ticket_code',b.ticket_code);
END; $$;
REVOKE ALL ON FUNCTION public.finalize_showmitra_event_razorpay(uuid,text,text,text) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.finalize_showmitra_event_razorpay(uuid,text,text,text) TO service_role;

-- Service-role API creates bookings; browser clients may no longer insert or update payment rows.
DROP POLICY IF EXISTS "Customers can submit pending event bookings" ON public.event_bookings;
REVOKE INSERT, UPDATE ON public.event_bookings FROM anon, authenticated;
GRANT SELECT ON public.event_bookings TO authenticated;
NOTIFY pgrst, 'reload schema';
