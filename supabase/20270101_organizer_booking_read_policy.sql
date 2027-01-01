-- Allow each signed-in organiser to read bookings only for events they own.
-- Does not grant organisers permission to approve, reject or modify bookings.
drop policy if exists "Organisers can view bookings for their own events" on public.event_bookings;
create policy "Organisers can view bookings for their own events"
on public.event_bookings
for select
to authenticated
using (
  exists (
    select 1
    from public.events e
    where e.id = event_bookings.event_id
      and e.organizer_user_id = auth.uid()
  )
);
