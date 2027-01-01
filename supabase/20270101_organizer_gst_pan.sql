-- Optional GSTIN and PAN for organiser settlement records
ALTER TABLE public.organizer_bank_details
  ADD COLUMN IF NOT EXISTS gst_number TEXT,
  ADD COLUMN IF NOT EXISTS pan_number TEXT;

COMMENT ON COLUMN public.organizer_bank_details.gst_number IS 'Optional organiser GSTIN';
COMMENT ON COLUMN public.organizer_bank_details.pan_number IS 'Optional organiser PAN';
