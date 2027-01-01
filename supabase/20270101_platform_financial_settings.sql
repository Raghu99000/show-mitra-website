-- ShowMitra: Admin-editable event financial settings
CREATE TABLE IF NOT EXISTS public.platform_financial_settings (
  id integer PRIMARY KEY CHECK (id = 1),
  platform_fee numeric(12,2) NOT NULL DEFAULT 25 CHECK (platform_fee >= 0),
  gst_rate numeric(5,2) NOT NULL DEFAULT 18 CHECK (gst_rate >= 0 AND gst_rate <= 100),
  updated_at timestamptz NOT NULL DEFAULT now()
);

INSERT INTO public.platform_financial_settings (id, platform_fee, gst_rate)
VALUES (1, 25, 18)
ON CONFLICT (id) DO NOTHING;

ALTER TABLE public.platform_financial_settings ENABLE ROW LEVEL SECURITY;

DROP POLICY IF EXISTS "ShowMitra admins can read financial settings" ON public.platform_financial_settings;
CREATE POLICY "ShowMitra admins can read financial settings"
ON public.platform_financial_settings FOR SELECT TO authenticated
USING (EXISTS (
  SELECT 1 FROM public.user_roles ur
  WHERE ur.user_id = auth.uid() AND ur.role = 'admin'
));

DROP POLICY IF EXISTS "ShowMitra admins can update financial settings" ON public.platform_financial_settings;
CREATE POLICY "ShowMitra admins can update financial settings"
ON public.platform_financial_settings FOR UPDATE TO authenticated
USING (EXISTS (
  SELECT 1 FROM public.user_roles ur
  WHERE ur.user_id = auth.uid() AND ur.role = 'admin'
))
WITH CHECK (EXISTS (
  SELECT 1 FROM public.user_roles ur
  WHERE ur.user_id = auth.uid() AND ur.role = 'admin'
));
