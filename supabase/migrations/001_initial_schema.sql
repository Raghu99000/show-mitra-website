
-- SHOWMITRA DATABASE - INITIAL SETUP

create extension if not exists pgcrypto;

-- 1. MOVIES
create table if not exists public.movies (
    id uuid primary key default gen_random_uuid(),
    title text not null,
    description text,
    language text,
    genre text,
    poster_url text,
    trailer_url text,
    release_date date,
    duration_minutes integer,
    status text not null default 'upcoming'
        check (status in ('now_showing', 'upcoming', 'inactive')),
    created_at timestamptz default now()
);

-- 2. THEATRES
create table if not exists public.theatres (
    id uuid primary key default gen_random_uuid(),
    name text not null,
    city text not null,
    address text,
    created_at timestamptz default now()
);

-- 3. MOVIE SHOWTIMES
create table if not exists public.showtimes (
    id uuid primary key default gen_random_uuid(),
    movie_id uuid not null references public.movies(id),
    theatre_id uuid not null references public.theatres(id),
    starts_at timestamptz not null,
    language text,
    screen_name text,
    ticket_price numeric(10,2) not null check (ticket_price >= 0),
    total_seats integer not null check (total_seats > 0),
    available_seats integer not null check (
        available_seats >= 0 and available_seats <= total_seats
    ),
    status text not null default 'active'
        check (status in ('active', 'cancelled', 'completed')),
    created_at timestamptz default now()
);

-- 4. EVENTS
create table if not exists public.events (
    id uuid primary key default gen_random_uuid(),
    title text not null,
    description text,
    category text,
    city text,
    venue text,
    address text,
    poster_url text,
    starts_at timestamptz,
    ends_at timestamptz,
    status text not null default 'upcoming'
        check (status in ('upcoming', 'live', 'completed', 'cancelled')),
    created_at timestamptz default now()
);

-- 5. EVENT TICKET TYPES
create table if not exists public.event_tickets (
    id uuid primary key default gen_random_uuid(),
    event_id uuid not null references public.events(id),
    ticket_name text not null,
    price numeric(10,2) not null check (price >= 0),
    total_quantity integer not null check (total_quantity >= 0),
    available_quantity integer not null check (
        available_quantity >= 0 and available_quantity <= total_quantity
    ),
    created_at timestamptz default now()
);

-- 6. BOOKINGS
create table if not exists public.bookings (
    id uuid primary key default gen_random_uuid(),
    booking_reference text unique not null,
    customer_name text not null,
    customer_email text not null,
    customer_phone text,
    booking_type text not null
        check (booking_type in ('movie', 'event')),
    showtime_id uuid references public.showtimes(id),
    event_ticket_id uuid references public.event_tickets(id),
    quantity integer not null check (quantity > 0),
    total_amount numeric(10,2) not null check (total_amount >= 0),
    payment_status text not null default 'pending'
        check (payment_status in ('pending', 'paid', 'failed', 'refunded')),
    booking_status text not null default 'pending'
        check (booking_status in ('pending', 'confirmed', 'cancelled')),
    payment_reference text,
    created_at timestamptz default now(),
    check (
        (booking_type = 'movie' and showtime_id is not null and event_ticket_id is null)
        or
        (booking_type = 'event' and event_ticket_id is not null and showtime_id is null)
    )
);

-- INDEXES
create index if not exists idx_movies_status
on public.movies(status);

create index if not exists idx_showtimes_movie
on public.showtimes(movie_id);

create index if not exists idx_showtimes_theatre
on public.showtimes(theatre_id);

create index if not exists idx_showtimes_starts
on public.showtimes(starts_at);

create index if not exists idx_events_city
on public.events(city);

create index if not exists idx_events_status
on public.events(status);

create index if not exists idx_event_tickets_event
on public.event_tickets(event_id);

create index if not exists idx_bookings_reference
on public.bookings(booking_reference);

-- ENABLE ROW LEVEL SECURITY
alter table public.movies enable row level security;
alter table public.theatres enable row level security;
alter table public.showtimes enable row level security;
alter table public.events enable row level security;
alter table public.event_tickets enable row level security;
alter table public.bookings enable row level security;

-- PUBLIC USERS CAN VIEW PUBLISHED CATALOG DATA
create policy "Public can view active movies"
on public.movies for select
to anon, authenticated
using (status in ('now_showing', 'upcoming'));

create policy "Public can view theatres"
on public.theatres for select
to anon, authenticated
using (true);

create policy "Public can view active showtimes"
on public.showtimes for select
to anon, authenticated
using (status = 'active');

create policy "Public can view published events"
on public.events for select
to anon, authenticated
using (status in ('upcoming', 'live'));

create policy "Public can view event tickets"
on public.event_tickets for select
to anon, authenticated
using (
    exists (
        select 1 from public.events
        where events.id = event_tickets.event_id
        and events.status in ('upcoming', 'live')
    )
);

-- BOOKINGS HAVE NO PUBLIC ACCESS POLICY.
-- Booking creation and payment verification
-- must be handled securely by server-side functions.
