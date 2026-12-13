-- Hide expired ShowMitra events from public pages without deleting records.
-- Events remain available to admins, preserving event and booking history.
-- If no end time is supplied, the event remains visible until midnight IST
-- at the end of its start date.
drop policy if exists "Public can view published future events" on public.events;
drop policy if exists "Public can view published active events" on public.events;
create policy "Public can view published active events"
on public.events for select
to anon, authenticated
using (
  status = 'published'
  and coalesce(
    ends_at,
    ((date_trunc('day', starts_at at time zone 'Asia/Kolkata') + interval '1 day') at time zone 'Asia/Kolkata')
  ) >= now()
);
