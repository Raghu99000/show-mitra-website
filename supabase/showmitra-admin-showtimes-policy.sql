drop policy if exists "Admins can view all showtimes" on public.showtimes;
create policy "Admins can view all showtimes"
on public.showtimes for select
to authenticated
using (
  exists (
    select 1 from public.user_roles
    where user_roles.user_id = auth.uid()
      and user_roles.role = 'admin'
  )
);

-- ShowMitra: allow verified platform administrators to manage movie showtimes.
-- Run this file once in Supabase SQL Editor after committing the website changes.

drop policy if exists "Admins can insert showtimes" on public.showtimes;
create policy "Admins can insert showtimes"
on public.showtimes for insert
to authenticated
with check (
  exists (
    select 1 from public.user_roles
    where user_roles.user_id = auth.uid()
      and user_roles.role = 'admin'
  )
);

drop policy if exists "Admins can update showtimes" on public.showtimes;
create policy "Admins can update showtimes"
on public.showtimes for update
to authenticated
using (
  exists (
    select 1 from public.user_roles
    where user_roles.user_id = auth.uid()
      and user_roles.role = 'admin'
  )
)
with check (
  exists (
    select 1 from public.user_roles
    where user_roles.user_id = auth.uid()
      and user_roles.role = 'admin'
  )
);

-- Table privileges are separate from RLS policies; grant the authenticated
-- role the SQL privileges needed to reach the RLS-protected table.
grant select, insert, update on table public.showtimes to authenticated;
