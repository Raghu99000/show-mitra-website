-- Store organizer-selected ticket categories with each event submission.
alter table public.event_submissions
  add column if not exists ticket_categories jsonb not null default '[]'::jsonb;

alter table public.event_submissions
  drop constraint if exists event_submissions_ticket_categories_array_check;

alter table public.event_submissions
  add constraint event_submissions_ticket_categories_array_check
  check (jsonb_typeof(ticket_categories) = 'array');
