-- Automatically hide expired ShowMitra events from public pages without deleting records.
-- Events remain visible to admins, preserving event and booking history.
drop policy if exists "Public can view published future events" on public.events;
create policy "Public can view published active events"
on public.events for select
to anon, authenticated
using (status = 'published' and (starts_at >= now() or ends_at >= now()));
