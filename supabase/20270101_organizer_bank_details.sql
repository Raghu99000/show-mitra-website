-- Organizer bank details and admin verification
CREATE TABLE IF NOT EXISTS public.organizer_bank_details (
 id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
 organizer_user_id UUID NOT NULL UNIQUE REFERENCES auth.users(id) ON DELETE CASCADE,
 account_holder_name TEXT NOT NULL,
 bank_name TEXT NOT NULL,
 account_number TEXT NOT NULL,
 ifsc_code TEXT NOT NULL,
 branch_name TEXT NOT NULL,
 upi_id TEXT,
 verification_status TEXT NOT NULL DEFAULT 'pending' CHECK (verification_status IN ('pending','approved','rejected')),
 admin_note TEXT,
 verified_at TIMESTAMPTZ,
 verified_by UUID REFERENCES auth.users(id),
 created_at TIMESTAMPTZ NOT NULL DEFAULT now(),
 updated_at TIMESTAMPTZ NOT NULL DEFAULT now()
);
ALTER TABLE public.organizer_bank_details ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.organizer_bank_details FROM anon;
GRANT SELECT, INSERT, UPDATE ON public.organizer_bank_details TO authenticated;
DROP POLICY IF EXISTS "Organizers can view own bank details" ON public.organizer_bank_details;
CREATE POLICY "Organizers can view own bank details" ON public.organizer_bank_details FOR SELECT TO authenticated USING (organizer_user_id = auth.uid() OR EXISTS (SELECT 1 FROM public.user_roles ur WHERE ur.user_id=auth.uid() AND ur.role='admin'));
DROP POLICY IF EXISTS "Organizers can insert own bank details" ON public.organizer_bank_details;
CREATE POLICY "Organizers can insert own bank details" ON public.organizer_bank_details FOR INSERT TO authenticated WITH CHECK (organizer_user_id = auth.uid() AND verification_status='pending');
DROP POLICY IF EXISTS "Organizers and admins can update bank details" ON public.organizer_bank_details;
CREATE POLICY "Organizers and admins can update bank details" ON public.organizer_bank_details FOR UPDATE TO authenticated USING (organizer_user_id=auth.uid() OR EXISTS (SELECT 1 FROM public.user_roles ur WHERE ur.user_id=auth.uid() AND ur.role='admin')) WITH CHECK (organizer_user_id=auth.uid() OR EXISTS (SELECT 1 FROM public.user_roles ur WHERE ur.user_id=auth.uid() AND ur.role='admin'));
CREATE OR REPLACE FUNCTION public.guard_organizer_bank_details()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path=public AS $$
DECLARE is_admin boolean;
BEGIN
 is_admin := EXISTS (SELECT 1 FROM public.user_roles ur WHERE ur.user_id=auth.uid() AND ur.role='admin');
 IF TG_OP='UPDATE' AND NOT is_admin THEN
  IF NEW.organizer_user_id IS DISTINCT FROM OLD.organizer_user_id OR NEW.verification_status IS DISTINCT FROM OLD.verification_status OR NEW.admin_note IS DISTINCT FROM OLD.admin_note OR NEW.verified_at IS DISTINCT FROM OLD.verified_at OR NEW.verified_by IS DISTINCT FROM OLD.verified_by THEN
   RAISE EXCEPTION 'Only ShowMitra admins can change bank verification fields';
  END IF;
  NEW.verification_status := 'pending'; NEW.admin_note := NULL; NEW.verified_at := NULL; NEW.verified_by := NULL;
 END IF;
 NEW.updated_at := now();
 RETURN NEW;
END; $$;
DROP TRIGGER IF EXISTS guard_organizer_bank_details_trigger ON public.organizer_bank_details;
CREATE TRIGGER guard_organizer_bank_details_trigger BEFORE INSERT OR UPDATE ON public.organizer_bank_details FOR EACH ROW EXECUTE FUNCTION public.guard_organizer_bank_details();
CREATE INDEX IF NOT EXISTS organizer_bank_details_status_updated_idx ON public.organizer_bank_details(verification_status,updated_at DESC);
