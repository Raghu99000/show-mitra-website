-- ShowMitra verified India event starter listings
-- Dates and venues checked against organiser/official event pages on 6 Dec 2026.
-- Run once in Supabase Dashboard > SQL Editor. Re-running will not duplicate these rows.

WITH seed(title, description, category, city, venue_name, address, starts_at, ends_at, price_from, booking_url, status) AS (
  VALUES
  (
    'Bangalore Literature Festival 2026',
    'The 15th edition of the Bangalore Literature Festival. The official festival site lists free registration. Check the organiser website for the latest programme and entry information.',
    'Festival',
    'Bengaluru',
    'Freedom Park',
    'Freedom Park, Bengaluru, Karnataka, India',
    '2026-12-11 09:00:00+05:30'::timestamptz,
    '2026-12-13 21:00:00+05:30'::timestamptz,
    0,
    'https://bangaloreliteraturefestival.org/year-2026/schedule/',
    'published'
  ),
  (
    'Serendipity Arts Festival 2026',
    'Eight days of multidisciplinary exhibitions, performances, workshops and cultural programmes in Panjim. Check the official festival website for programme, venue and visitor details.',
    'Arts & Culture',
    'Panaji',
    'Multiple venues across Panjim',
    'Panjim, Goa, India',
    '2026-12-13 10:00:00+05:30'::timestamptz,
    '2026-12-20 22:00:00+05:30'::timestamptz,
    0,
    'https://serendipityarts.org/',
    'published'
  ),
  (
    'Jaipur Literature Festival 2027',
    'The 20th edition of the Jaipur Literature Festival, celebrating books, ideas and conversations. General registration is listed from ₹200 on the official website; check current availability and passes.',
    'Festival',
    'Jaipur',
    'Hotel Clarks Amer',
    'Hotel Clarks Amer, Jaipur, Rajasthan, India',
    '2027-01-14 09:00:00+05:30'::timestamptz,
    '2027-01-18 21:00:00+05:30'::timestamptz,
    200,
    'https://www.jaipurliteraturefestival.org/',
    'published'
  ),
  (
    'Tata Mumbai Marathon 2027',
    'The Tata Mumbai Marathon race day. The organiser states that most standard race registrations have closed; check the official site for remaining eligible categories and event information.',
    'Sports',
    'Mumbai',
    'South Mumbai — race route',
    'South Mumbai, Maharashtra, India',
    '2027-01-17 05:00:00+05:30'::timestamptz,
    '2027-01-17 12:00:00+05:30'::timestamptz,
    0,
    'https://tatamumbaimarathon.procam.in/',
    'published'
  ),
  (
    'Lollapalooza India 2027',
    'Two-day music festival at Mahalaxmi Race Course. BookMyShow lists tickets from ₹4,499; check the official event page for availability, lineup and updates.',
    'Music Festival',
    'Mumbai',
    'Mahalaxmi Race Course',
    'Mahalaxmi Race Course, Mumbai, Maharashtra, India',
    '2027-01-23 12:00:00+05:30'::timestamptz,
    '2027-01-24 23:00:00+05:30'::timestamptz,
    4499,
    'https://in.bookmyshow.com/events/lollapalooza-india-2027/ET00513740',
    'published'
  ),
  (
    'India Art Fair 2027',
    'The 18th edition of India Art Fair, bringing together modern and contemporary art, galleries and cultural programmes. Public hours are listed for 6–7 February; preview access is on 4–5 February. Check the official visitor page for passes.',
    'Arts & Exhibition',
    'New Delhi',
    'NSIC Exhibition Grounds, Okhla',
    'NSIC Exhibition Grounds, Okhla, New Delhi, India',
    '2027-02-04 15:00:00+05:30'::timestamptz,
    '2027-02-07 18:00:00+05:30'::timestamptz,
    0,
    'https://indiaartfair.in/visit',
    'published'
  )
)
INSERT INTO public.events
(title, description, category, city, venue_name, address, starts_at, ends_at, price_from, booking_url, status)
SELECT s.title, s.description, s.category, s.city, s.venue_name, s.address, s.starts_at, s.ends_at, s.price_from, s.booking_url, s.status
FROM seed s
WHERE NOT EXISTS (
  SELECT 1 FROM public.events e
  WHERE lower(e.title) = lower(s.title)
    AND e.starts_at = s.starts_at
);

