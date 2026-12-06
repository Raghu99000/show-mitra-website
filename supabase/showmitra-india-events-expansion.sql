-- ShowMitra India-wide event expansion
-- Prepared 6 Dec 2026. Includes only events with dates supported by organiser/official ticketing sources.
-- Run once in Supabase SQL Editor. Existing matching events are not duplicated.

-- Allow public visitors to see published events that are upcoming OR already running.
DROP POLICY IF EXISTS "Public can view published future events" ON public.events;
CREATE POLICY "Public can view published future events"
ON public.events FOR SELECT
TO anon, authenticated
USING (
  status = 'published'
  AND (
    starts_at >= NOW()
    OR (ends_at IS NOT NULL AND ends_at >= NOW())
  )
);

WITH seed(title, description, category, city, venue_name, address, starts_at, ends_at, price_from, booking_url) AS (
  VALUES
  (
    'Hornbill Festival 2026',
    'Nagaland cultural festival featuring traditional music, dance, crafts and food. The festival runs through 10 December.',
    'Festival','Kohima','Naga Heritage Village, Kisama',
    'Kisama, near Kohima, Nagaland, India',
    '2026-12-01 09:00:00+05:30'::timestamptz,
    '2026-12-10 22:00:00+05:30'::timestamptz,
    0,'https://tourism.nagaland.gov.in/'
  ),
  (
    'Rann Utsav 2026–27',
    'Season-long cultural experience in the White Rann with Kutchi folk music, crafts, food and desert experiences. Check official packages and availability.',
    'Festival','Kutch','Tent City, Dhordo',
    'Dhordo, Kutch, Gujarat, India',
    '2026-11-01 09:00:00+05:30'::timestamptz,
    '2027-03-07 22:00:00+05:30'::timestamptz,
    0,'https://rannutsav.net/'
  ),
  (
    'Hyderabad Comic Con 2026 + India Joy',
    'Pop-culture convention with comics, cosplay, gaming and India Joy experiences.',
    'Comic Con','Hyderabad','Bharat Future City',
    'Bharat Future City, Hyderabad, Telangana, India',
    '2026-12-07 11:00:00+05:30'::timestamptz,
    '2026-12-13 20:30:00+05:30'::timestamptz,
    0,'https://shop.comicconindia.com/events/hyderabad-comic-con-2026'
  ),
  (
    'Indore Comic Con 2026',
    'Comic Con India city edition featuring comics, cosplay, gaming and pop-culture experiences.',
    'Comic Con','Indore','Brilliant Convention Centre',
    'Brilliant Convention Centre, Indore, Madhya Pradesh, India',
    '2026-12-19 10:00:00+05:30'::timestamptz,
    '2026-12-20 20:00:00+05:30'::timestamptz,
    499,'https://tickets.comicconindia.com/'
  ),
  (
    'Sunburn Festival 2026',
    'Two-day electronic dance music festival at Mahalaxmi Race Course.',
    'Music Festival','Mumbai','Mahalaxmi Race Course',
    'Mahalaxmi Race Course, Mumbai, Maharashtra, India',
    '2026-12-18 16:00:00+05:30'::timestamptz,
    '2026-12-19 22:00:00+05:30'::timestamptz,
    0,'https://sunburn.in/event/sunburn-festival-2026/'
  ),
  (
    'Sunburn Arena ft. DJ Snake – Bengaluru',
    'Sunburn Arena live electronic music event featuring DJ Snake.',
    'Concert','Bengaluru','Venue details on organiser page',
    'Bengaluru, Karnataka, India',
    '2026-12-18 16:00:00+05:30'::timestamptz,
    '2026-12-18 22:00:00+05:30'::timestamptz,
    0,'https://sunburn.in/events/'
  ),
  (
    'Sunburn Arena ft. The Chainsmokers – Bengaluru',
    'Sunburn Arena live electronic music event featuring The Chainsmokers.',
    'Concert','Bengaluru','Venue details on organiser page',
    'Bengaluru, Karnataka, India',
    '2026-12-20 16:00:00+05:30'::timestamptz,
    '2026-12-20 22:00:00+05:30'::timestamptz,
    0,'https://sunburn.in/events/'
  ),
  (
    'Tansen Samaroh 2026',
    'Gwalior classical music festival featuring vocal and instrumental performances by Indian and international artists.',
    'Music Festival','Gwalior','Gwalior – venue details on organiser page',
    'Gwalior, Madhya Pradesh, India',
    '2026-12-15 09:00:00+05:30'::timestamptz,
    '2026-12-19 22:00:00+05:30'::timestamptz,
    0,'https://www.tansensamaroh.com/'
  ),
  (
    'Music Academy 100th Annual Concerts 2026',
    'Centenary season of Carnatic music concerts and conference sessions at The Music Academy.',
    'Classical Music','Chennai','The Music Academy',
    'The Music Academy, TTK Road, Chennai, Tamil Nadu, India',
    '2026-12-15 09:00:00+05:30'::timestamptz,
    '2027-01-01 21:00:00+05:30'::timestamptz,
    0,'https://musicacademymadras.in/100th-annual-concerts-2026/'
  ),
  (
    'Chennai Book Fair 2027 – 50th Golden Jubilee',
    'Golden Jubilee edition of the Chennai Book Fair organised by BAPASI, bringing together publishers, authors and readers.',
    'Book Fair','Chennai','YMCA Nandanam',
    'YMCA Nandanam, Chennai, Tamil Nadu, India',
    '2027-01-07 11:00:00+05:30'::timestamptz,
    '2027-01-19 21:00:00+05:30'::timestamptz,
    0,'https://www.chennaibookfair.com/'
  ),
  (
    'Japan Habba 2027',
    'Japanese culture festival with performances, exhibitors, cosplay, food, anime and live entertainment.',
    'Culture Festival','Bengaluru','Chamara Vajra',
    'Chamara Vajra, Jayamahal Main Road, Bengaluru, Karnataka, India',
    '2027-01-09 09:00:00+05:30'::timestamptz,
    '2027-01-10 22:00:00+05:30'::timestamptz,
    0,'https://japanhabba.org/'
  ),
  (
    'International Kite Festival 2027',
    'International kite-flying festival with giant kites, global participants and cultural programmes.',
    'Festival','Ahmedabad','Sabarmati Riverfront',
    'Sabarmati Riverfront, Ahmedabad, Gujarat, India',
    '2027-01-10 09:00:00+05:30'::timestamptz,
    '2027-01-14 18:00:00+05:30'::timestamptz,
    0,'https://www.incredibleindia.gov.in/en/festivals-and-events/gujarat/International-Kite-Festival0'
  ),
  (
    'Foo Fighters India Tour 2027 – Bengaluru',
    'Foo Fighters live in India for their Bengaluru show at Bengaluru LIVE.',
    'Concert','Bengaluru','Bengaluru LIVE',
    'Bengaluru LIVE, Bengaluru, Karnataka, India',
    '2027-01-29 17:00:00+05:30'::timestamptz,
    '2027-01-29 23:00:00+05:30'::timestamptz,
    4500,'https://in.bookmyshow.com/events/foo-fighters-india-tour-2027/ET00502946'
  ),
  (
    'Foo Fighters India Tour 2027 – Mumbai',
    'Foo Fighters live in India for their Mumbai show at Mahalaxmi Race Course.',
    'Concert','Mumbai','Mahalaxmi Race Course',
    'Mahalaxmi Race Course, Mumbai, Maharashtra, India',
    '2027-01-31 17:00:00+05:30'::timestamptz,
    '2027-01-31 23:00:00+05:30'::timestamptz,
    4500,'https://in.bookmyshow.com/events/foo-fighters-india-tour-2027/ET00502946'
  ),
  (
    'Chennai Comic Con 2027',
    'Comic Con India city edition featuring comics, cosplay, gaming and pop-culture experiences.',
    'Comic Con','Chennai','Chennai Trade Centre, Nandambakkam',
    'Chennai Trade Centre, Nandambakkam, Chennai, Tamil Nadu, India',
    '2027-01-16 10:00:00+05:30'::timestamptz,
    '2027-01-17 20:00:00+05:30'::timestamptz,
    1099,'https://tickets.comicconindia.com/'
  ),
  (
    'New Delhi World Book Fair 2027',
    '54th New Delhi World Book Fair organised by National Book Trust, India, with publishers, authors and cultural programmes.',
    'Book Fair','New Delhi','Bharat Mandapam',
    'Bharat Mandapam, New Delhi, India',
    '2027-01-16 11:00:00+05:30'::timestamptz,
    '2027-01-24 20:00:00+05:30'::timestamptz,
    0,'https://www.nbtindia.gov.in/ndwbf2027/'
  ),
  (
    'Kochi Comic Con 2027',
    'Comic Con India city edition featuring comics, cosplay, gaming and pop-culture experiences.',
    'Comic Con','Kochi','Adlux International Convention Center, Angamaly',
    'Adlux International Convention Center, Angamaly, Kerala, India',
    '2027-01-30 10:00:00+05:30'::timestamptz,
    '2027-01-31 20:00:00+05:30'::timestamptz,
    899,'https://tickets.comicconindia.com/'
  ),
  (
    'Pune Comic Con 2027',
    'Comic Con India city edition featuring comics, cosplay, gaming and pop-culture experiences.',
    'Comic Con','Pune','Messe Global Laxmi Lawns & Convention Center',
    'Messe Global Laxmi Lawns & Convention Center, Pune, Maharashtra, India',
    '2027-02-06 10:00:00+05:30'::timestamptz,
    '2027-02-07 20:00:00+05:30'::timestamptz,
    899,'https://tickets.comicconindia.com/'
  ),
  (
    'Bengaluru Comic Con 2027',
    'Comic Con India city edition featuring comics, cosplay, gaming and pop-culture experiences.',
    'Comic Con','Bengaluru','KTPO Convention Centre, Whitefield',
    'KTPO Convention Centre, Whitefield, Bengaluru, Karnataka, India',
    '2027-02-13 10:00:00+05:30'::timestamptz,
    '2027-02-14 20:00:00+05:30'::timestamptz,
    1199,'https://tickets.comicconindia.com/'
  ),
  (
    'Kolkata Comic Con 2027',
    'Comic Con India city edition featuring comics, cosplay, gaming and pop-culture experiences.',
    'Comic Con','Kolkata','Biswa Bangla Exhibition Centre',
    'Biswa Bangla Exhibition Centre, Kolkata, West Bengal, India',
    '2027-03-06 10:00:00+05:30'::timestamptz,
    '2027-03-07 20:00:00+05:30'::timestamptz,
    2999,'https://tickets.comicconindia.com/'
  )
)
INSERT INTO public.events
(title, description, category, city, venue_name, address, starts_at, ends_at, price_from, booking_url, status)
SELECT
  s.title, s.description, s.category, s.city, s.venue_name, s.address,
  s.starts_at, s.ends_at, s.price_from, s.booking_url, 'published'
FROM seed s
WHERE NOT EXISTS (
  SELECT 1
  FROM public.events e
  WHERE lower(e.title) = lower(s.title)
    AND e.starts_at = s.starts_at
);

-- Confirm imported rows
SELECT title, city, starts_at, ends_at, status
FROM public.events
WHERE status = 'published'
  AND (
    starts_at >= NOW()
    OR (ends_at IS NOT NULL AND ends_at >= NOW())
  )
ORDER BY starts_at;
