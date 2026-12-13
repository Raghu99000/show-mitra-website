-- ShowMitra event ticket issuance and duplicate payment-proof protection
-- Run this file in Supabase SQL Editor after reviewing the duplicate pre-check below.

ALTER TABLE public.event_bookings
  ADD COLUMN IF NOT EXISTS payment_proof_sha256 text;

-- Prevent a UPI transaction reference from being reused across bookings.
CREATE UNIQUE INDEX IF NOT EXISTS event_bookings_unique_utr
ON public.event_bookings (upper(regexp_replace(trim(upi_transaction_id), '\\s+', '', 'g')))
WHERE upi_transaction_id IS NOT NULL AND trim(upi_transaction_id) <> '';

-- Prevent the exact same uploaded image bytes from being reused.
CREATE UNIQUE INDEX IF NOT EXISTS event_bookings_unique_proof_sha256
ON public.event_bookings (payment_proof_sha256)
WHERE payment_proof_sha256 IS NOT NULL AND payment_proof_sha256 <> '';

-- Public ticket lookup is restricted to a valid, approved ticket code.
CREATE OR REPLACE FUNCTION public.get_public_event_ticket(p_ticket_code text)
RETURNS TABLE (
  id uuid,
  ticket_code text,
  customer_mobile text,
  ticket_quantity integer,
  ticket_amount numeric,
  created_at timestamptz,
  event_title text,
  event_starts_at timestamptz,
  event_ends_at timestamptz,
  event_venue text,
  event_city text,
  event_address text
)
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public
AS $$
  SELECT
    b.id,
    b.ticket_code,
    b.customer_mobile,
    b.ticket_quantity,
    b.ticket_amount,
    b.created_at,
    e.title,
    e.starts_at,
    e.ends_at,
    e.venue_name,
    e.city,
    e.address
  FROM public.event_bookings b
  JOIN public.events e ON e.id = b.event_id
  WHERE b.ticket_code = p_ticket_code
    AND b.payment_status = 'approved'
    AND b.ticket_code IS NOT NULL
  LIMIT 1;
$$;

REVOKE ALL ON FUNCTION public.get_public_event_ticket(text) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.get_public_event_ticket(text) TO anon, authenticated;
