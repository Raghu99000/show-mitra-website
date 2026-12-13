-- ShowMitra organizer ownership: link approved events and customer bookings to the
-- authenticated organizer account identified by the same confirmed email address.
ALTER TABLE public.event_submissions
  ADD COLUMN IF NOT EXISTS organizer_user_id uuid REFERENCES auth.users(id) ON DELETE SET NULL;
ALTER TABLE public.events
  ADD COLUMN IF NOT EXISTS organizer_user_id uuid REFERENCES auth.users(id) ON DELETE SET NULL;

UPDATE public.event_submissions s
SET organizer_user_id=u.id
FROM auth.users u
WHERE s.organizer_user_id IS NULL
  AND s.organizer_email IS NOT NULL
  AND lower(trim(s.organizer_email))=lower(u.email)
  AND u.email_confirmed_at IS NOT NULL;

UPDATE public.events e
SET organizer_user_id=s.organizer_user_id
FROM public.event_submissions s
WHERE e.organizer_user_id IS NULL
  AND s.organizer_user_id IS NOT NULL
  AND e.title=s.title
  AND e.starts_at=s.starts_at
  AND s.review_status='approved';

CREATE INDEX IF NOT EXISTS events_organizer_user_idx
  ON public.events(organizer_user_id);
CREATE INDEX IF NOT EXISTS event_submissions_organizer_user_idx
  ON public.event_submissions(organizer_user_id);

ALTER TABLE public.events ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.event_bookings ENABLE ROW LEVEL SECURITY;

DROP POLICY IF EXISTS "Organizers can view their own events" ON public.events;
CREATE POLICY "Organizers can view their own events"
  ON public.events FOR SELECT TO authenticated
  USING (organizer_user_id=auth.uid());

DROP POLICY IF EXISTS "Organizers can view bookings for their events" ON public.event_bookings;
CREATE POLICY "Organizers can view bookings for their events"
  ON public.event_bookings FOR SELECT TO authenticated
  USING (EXISTS (
    SELECT 1 FROM public.events e
    WHERE e.id=event_bookings.event_id
      AND e.organizer_user_id=auth.uid()
  ));

GRANT SELECT ON public.events TO authenticated;
GRANT SELECT ON public.event_bookings TO authenticated;
