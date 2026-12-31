-- Allow organisers to edit the public details of their own events only.
-- Admin policies remain in force. Organisers cannot change ownership, approval status,
-- payment configuration, or other protected columns through this grant.
ALTER TABLE public.events ENABLE ROW LEVEL SECURITY;

DROP POLICY IF EXISTS "Organizers can update their own event details" ON public.events;
CREATE POLICY "Organizers can update their own event details"
ON public.events
FOR UPDATE
TO authenticated
USING (organizer_user_id = auth.uid())
WITH CHECK (organizer_user_id = auth.uid());

REVOKE UPDATE ON public.events FROM authenticated;
GRANT UPDATE (
  title, description, category, city, venue_name, address,
  starts_at, ends_at, price_from, poster_url, booking_url
) ON public.events TO authenticated;
