-- ShowMitra: optional customer phone number in profile.
-- Run once in Supabase SQL Editor after migration 002.

alter table public.profiles
  add column if not exists phone_number text;

grant update (full_name, phone_number) on public.profiles to authenticated;
