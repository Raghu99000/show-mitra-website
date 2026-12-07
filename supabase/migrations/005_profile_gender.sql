-- ShowMitra: optional gender field in customer profiles.
-- Run once in Supabase SQL Editor after migrations 002 and 004.

alter table public.profiles
  add column if not exists gender text
  check (gender is null or gender in ('Male', 'Female', 'Prefer not to say'));

grant update (full_name, phone_number, gender)
on public.profiles
to authenticated;
