-- Run this migration in Supabase SQL Editor.
ALTER TABLE public.events
ADD COLUMN IF NOT EXISTS exclude_from_financial_reports boolean NOT NULL DEFAULT false;

DROP POLICY IF EXISTS "ShowMitra admins can update financial report exclusion" ON public.events;
CREATE POLICY "ShowMitra admins can update financial report exclusion"
ON public.events
FOR UPDATE TO authenticated
USING (
  EXISTS (
    SELECT 1 FROM public.user_roles ur
    WHERE ur.user_id = auth.uid() AND ur.role = 'admin'
  )
)
WITH CHECK (
  EXISTS (
    SELECT 1 FROM public.user_roles ur
    WHERE ur.user_id = auth.uid() AND ur.role = 'admin'
  )
);
