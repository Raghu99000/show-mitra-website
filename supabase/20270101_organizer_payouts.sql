-- Organizer payout and settlement records.
-- Admin/service-role workflows should insert and update these records.
-- Organizers can only read records belonging to their own account.

create table if not exists public.organizer_payouts (
  id uuid primary key default gen_random_uuid(),
  organizer_user_id uuid not null references auth.users(id) on delete cascade,
  event_id uuid references public.events(id) on delete set null,
  gross_amount numeric(12,2) not null default 0 check (gross_amount >= 0),
  platform_fee numeric(12,2) not null default 0 check (platform_fee >= 0),
  adjustments numeric(12,2) not null default 0,
  net_amount numeric(12,2) not null default 0 check (net_amount >= 0),
  status text not null default 'pending'
    check (status in ('pending','processing','paid','failed','on_hold')),
  payment_reference text,
  payout_date timestamptz,
  admin_note text,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

create index if not exists organizer_payouts_owner_created_idx
  on public.organizer_payouts (organizer_user_id, created_at desc);

alter table public.organizer_payouts enable row level security;

drop policy if exists "Organisers can view their own payout records"
  on public.organizer_payouts;

create policy "Organisers can view their own payout records"
  on public.organizer_payouts
  for select
  to authenticated
  using (organizer_user_id = auth.uid());

-- No organiser INSERT, UPDATE, or DELETE policy is created.
-- Admin/server workflows using the Supabase service role can manage records.
