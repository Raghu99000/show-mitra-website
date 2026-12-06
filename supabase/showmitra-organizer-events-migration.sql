-- ShowMitra organiser event submissions
CREATE TABLE IF NOT EXISTS public.event_submissions (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  organizer_user_id UUID NOT NULL REFERENCES auth.users(id) ON DELETE CASCADE,
  organizer_name TEXT NOT NULL,
  organizer_phone TEXT NOT NULL,
  organizer_email TEXT NOT NULL,
  title TEXT NOT NULL,
  description TEXT,
  category TEXT NOT NULL DEFAULT 'Other',
  city TEXT NOT NULL,
  venue_name TEXT NOT NULL,
  address TEXT,
  starts_at TIMESTAMPTZ NOT NULL,
  ends_at TIMESTAMPTZ,
  price_from NUMERIC(10,2) NOT NULL DEFAULT 0,
  poster_url TEXT,
  booking_url TEXT,
  review_status TEXT NOT NULL DEFAULT 'pending'
    CHECK (review_status IN ('pending','approved','rejected')),
  admin_notes TEXT,
  created_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);
ALTER TABLE public.event_submissions ENABLE ROW LEVEL SECURITY;
GRANT SELECT, INSERT, UPDATE, DELETE ON public.event_submissions TO authenticated;
DROP POLICY IF EXISTS "Organisers can submit their own events" ON public.event_submissions;
CREATE POLICY "Organisers can submit their own events"
ON public.event_submissions FOR INSERT TO authenticated
WITH CHECK (organizer_user_id = auth.uid());
DROP POLICY IF EXISTS "Organisers can view their own submissions" ON public.event_submissions;
CREATE POLICY "Organisers can view their own submissions"
ON public.event_submissions FOR SELECT TO authenticated
USING (organizer_user_id = auth.uid());
DROP POLICY IF EXISTS "Admins can manage event submissions" ON public.event_submissions;
CREATE POLICY "Admins can manage event submissions"
ON public.event_submissions FOR ALL TO authenticated
USING (EXISTS (SELECT 1 FROM public.user_roles ur WHERE ur.user_id = auth.uid() AND ur.role = 'admin'))
WITH CHECK (EXISTS (SELECT 1 FROM public.user_roles ur WHERE ur.user_id = auth.uid() AND ur.role = 'admin'));
CREATE INDEX IF NOT EXISTS event_submissions_owner_created_idx
ON public.event_submissions (organizer_user_id, created_at DESC);
