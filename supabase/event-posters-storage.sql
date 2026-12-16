-- Run this once in Supabase SQL Editor.
-- Creates a public-read bucket for event poster images.
insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
values ('event-posters', 'event-posters', true, 5242880, array['image/jpeg','image/png','image/webp'])
on conflict (id) do update
set public = true, file_size_limit = 5242880,
    allowed_mime_types = array['image/jpeg','image/png','image/webp'];

drop policy if exists "Public can view event posters" on storage.objects;
create policy "Public can view event posters"
on storage.objects for select
to public
using (bucket_id = 'event-posters');

drop policy if exists "Organizers upload own event posters" on storage.objects;
create policy "Organizers upload own event posters"
on storage.objects for insert
to authenticated
with check (
  bucket_id = 'event-posters'
  and (storage.foldername(name))[1] = auth.uid()::text
);
