-- Allow verified ShowMitra admins to manage payout records.
-- Organisers retain read-only access to their own records.

DROP POLICY IF EXISTS "ShowMitra admins can manage organizer payouts"
ON public.organizer_payouts;

CREATE POLICY "ShowMitra admins can manage organizer payouts"
ON public.organizer_payouts
FOR ALL
TO authenticated
USING (
  EXISTS (
    SELECT 1
    FROM public.user_roles ur
    WHERE ur.user_id = auth.uid()
      AND ur.role = 'admin'
  )
)
WITH CHECK (
  EXISTS (
    SELECT 1
    FROM public.user_roles ur
    WHERE ur.user_id = auth.uid()
      AND ur.role = 'admin'
  )
);
