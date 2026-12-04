
import { createClient } from
  "https://esm.sh/@supabase/supabase-js@2";

const SUPABASE_URL =
  "https://pbtageddfdpnxgbhcdiw.supabase.co";

const SUPABASE_PUBLISHABLE_KEY =
  "sb_publishable_dBZQucklR1U4aR7oLVR-Jw__UPxqbJL";

export const supabase = createClient(
  SUPABASE_URL,
  SUPABASE_PUBLISHABLE_KEY
);
