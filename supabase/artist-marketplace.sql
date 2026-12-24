-- ShowMitra Artist Marketplace (additive migration; does not alter existing tables)
create extension if not exists pgcrypto;

create table if not exists public.artist_categories (
 id uuid primary key default gen_random_uuid(),
 name text not null unique,
 slug text not null unique,
 created_at timestamptz not null default now()
);
insert into public.artist_categories(name,slug) values
 ('Singers','singers'),('DJs','djs'),('Live Bands','live-bands'),
 ('Musicians','musicians'),('Dancers','dancers'),('Comedians','comedians'),
 ('Hosts & Anchors','hosts-anchors'),('Magicians','magicians')
on conflict (slug) do nothing;

create table if not exists public.artists (
 id uuid primary key default gen_random_uuid(),
 user_id uuid not null unique references auth.users(id) on delete cascade,
 stage_name text not null,
 category_id uuid not null references public.artist_categories(id),
 bio text not null,
 city text not null default 'Bengaluru',
 languages text[] not null default '{}',
 contact_email text,
 contact_phone text,
 instagram_url text,
 youtube_url text,
 portfolio_url text,
 profile_image_url text,
 pricing_mode text not null default 'contact_for_price' check (pricing_mode='contact_for_price'),
 status text not null default 'pending' check (status in ('pending','approved','rejected','suspended')),
 admin_note text,
 reviewed_by uuid references auth.users(id),
 reviewed_at timestamptz,
 created_at timestamptz not null default now(),
 updated_at timestamptz not null default now()
);
create index if not exists artists_status_city_idx on public.artists(status,city);
create index if not exists artists_category_idx on public.artists(category_id);

create table if not exists public.artist_portfolio (
 id uuid primary key default gen_random_uuid(),
 artist_id uuid not null references public.artists(id) on delete cascade,
 media_type text not null default 'image' check (media_type in ('image','video')),
 media_url text not null,
 caption text,
 sort_order int not null default 0,
 created_at timestamptz not null default now()
);

create table if not exists public.artist_enquiries (
 id uuid primary key default gen_random_uuid(),
 artist_id uuid not null references public.artists(id) on delete cascade,
 organizer_id uuid not null references auth.users(id) on delete cascade,
 organizer_name text not null,
 organizer_email text not null,
 organizer_phone text,
 event_name text not null,
 event_type text,
 event_date date not null,
 venue text not null,
 city text not null,
 audience_size int,
 message text,
 status text not null default 'new' check(status in ('new','responded','accepted','declined','closed')),
 artist_response text,
 created_at timestamptz not null default now(),
 updated_at timestamptz not null default now()
);
create index if not exists artist_enquiries_artist_idx on public.artist_enquiries(artist_id,created_at desc);
create index if not exists artist_enquiries_organizer_idx on public.artist_enquiries(organizer_id,created_at desc);

alter table public.artist_categories enable row level security;
alter table public.artists enable row level security;
alter table public.artist_portfolio enable row level security;
alter table public.artist_enquiries enable row level security;

drop policy if exists "Artist categories are public" on public.artist_categories;
create policy "Artist categories are public" on public.artist_categories for select using (true);
drop policy if exists "Approved artists are public" on public.artists;
create policy "Approved artists are public" on public.artists for select using (status='approved' or user_id=auth.uid());
drop policy if exists "Users can apply as artists" on public.artists;
create policy "Users can apply as artists" on public.artists for insert to authenticated with check (user_id=auth.uid() and status='pending' and pricing_mode='contact_for_price');
drop policy if exists "Artists can update own pending profile" on public.artists;
create policy "Artists can update own pending profile" on public.artists for update to authenticated using (user_id=auth.uid() and status in ('pending','rejected')) with check (user_id=auth.uid() and status in ('pending','rejected') and pricing_mode='contact_for_price');
drop policy if exists "Portfolio is visible for approved artists or owner" on public.artist_portfolio;
create policy "Portfolio is visible for approved artists or owner" on public.artist_portfolio for select using (exists(select 1 from public.artists a where a.id=artist_id and (a.status='approved' or a.user_id=auth.uid())));
drop policy if exists "Artist manages own portfolio" on public.artist_portfolio;
create policy "Artist manages own portfolio" on public.artist_portfolio for all to authenticated using (exists(select 1 from public.artists a where a.id=artist_id and a.user_id=auth.uid() and a.status in ('pending','approved','rejected'))) with check (exists(select 1 from public.artists a where a.id=artist_id and a.user_id=auth.uid()));
drop policy if exists "Organizer creates enquiries" on public.artist_enquiries;
create policy "Organizer creates enquiries" on public.artist_enquiries for insert to authenticated with check (organizer_id=auth.uid() and exists(select 1 from public.artists a where a.id=artist_id and a.status='approved'));
drop policy if exists "Organizer and artist read enquiries" on public.artist_enquiries;
create policy "Organizer and artist read enquiries" on public.artist_enquiries for select to authenticated using (organizer_id=auth.uid() or exists(select 1 from public.artists a where a.id=artist_id and a.user_id=auth.uid()));
drop policy if exists "Artist responds to own enquiries" on public.artist_enquiries;
create policy "Artist responds to own enquiries" on public.artist_enquiries for update to authenticated using (exists(select 1 from public.artists a where a.id=artist_id and a.user_id=auth.uid())) with check (exists(select 1 from public.artists a where a.id=artist_id and a.user_id=auth.uid()));
-- IMPORTANT: approve/reject artists only from a trusted admin backend or Supabase SQL editor.
