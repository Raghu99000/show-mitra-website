-- ShowMitra: organizer-managed PayU payment links
-- Run this once in Supabase SQL Editor before deploying the updated website.
alter table public.event_submissions
  add column if not exists payment_options jsonb not null default '[]'::jsonb;

alter table public.events
  add column if not exists payment_options jsonb not null default '[]'::jsonb;

comment on column public.event_submissions.payment_options is
  'Organizer-entered external PayU payment links awaiting admin review; JSON array of {label, amount, url}.';

comment on column public.events.payment_options is
  'Admin-approved organizer PayU payment options shown on the public event detail page; JSON array of {label, amount, url}.';
