-- ShowMitra referral rewards: remove the per-event maximum cap.
-- Keep milestone increments through 1,000 approved tickets (₹4,000 total).
-- Every additional approved ticket above 1,000 adds ₹8, with no maximum cap.
-- Existing approved/paid/pending reward history is preserved.

create or replace function public.evaluate_organizer_referral_event()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
declare
  v_event uuid;
  v_owner uuid;
  v_ref public.organizer_referrals%rowtype;
  v_count integer;
  v_threshold integer;
  v_amount numeric(10,2);
  v_previous_overflow integer;
  v_baseline integer := 0;
  v_batch_amount numeric(10,2);
begin
  v_event := coalesce(new.event_id, old.event_id);
  select organizer_user_id into v_owner from public.events where id = v_event;
  if v_owner is null then return null; end if;

  select * into v_ref from public.organizer_referrals where referred_user_id = v_owner;
  if not found then return null; end if;

  select coalesce(sum(ticket_quantity), 0)::integer into v_count
  from public.event_bookings
  where event_id = v_event and payment_status = 'approved';

  insert into public.organizer_referral_reward_baselines(referral_id, event_id, baseline_ticket_count)
  values (v_ref.id, v_event, 0)
  on conflict (referral_id, event_id) do nothing;

  select baseline_ticket_count into v_baseline
  from public.organizer_referral_reward_baselines
  where referral_id = v_ref.id and event_id = v_event;

  if v_count <= v_baseline then return null; end if;

  -- Milestone increments: ₹400 + ₹400 + ₹800 + ₹1,600 + ₹800 = ₹4,000.
  for v_threshold, v_amount in
    select * from (values
      (50, 400.00::numeric),
      (100, 400.00::numeric),
      (200, 800.00::numeric),
      (500, 1600.00::numeric),
      (1000, 800.00::numeric)
    ) as milestones(ticket_threshold, reward_increment)
  loop
    if v_count >= v_threshold and v_baseline < v_threshold then
      insert into public.organizer_referral_rewards
        (referral_id, event_id, qualifying_ticket_count, milestone_key, reward_amount, status)
      values
        (v_ref.id, v_event, v_threshold, 'milestone_' || v_threshold, v_amount, 'pending_review')
      on conflict (referral_id, event_id, milestone_key, qualifying_ticket_count)
      do nothing;
    end if;
  end loop;

  -- Continue from the last recorded overflow batch. If earlier batches were
  -- created under the old ₹9 rate/cap, preserve them and apply ₹8 to new tickets.
  select greatest(coalesce(max(qualifying_ticket_count), 1000), v_baseline, 1000)
  into v_previous_overflow
  from public.organizer_referral_rewards
  where referral_id = v_ref.id and event_id = v_event and milestone_key = 'over_1000';

  if v_count > 1000 and v_count > v_previous_overflow then
    v_batch_amount := (v_count - v_previous_overflow) * 8.00;
    if v_batch_amount > 0 then
      insert into public.organizer_referral_rewards
        (referral_id, event_id, qualifying_ticket_count, milestone_key, reward_amount, status, admin_note)
      values
        (v_ref.id, v_event, v_count, 'over_1000', v_batch_amount, 'pending_review',
         'Additional-ticket batch: ₹8 for each new approved ticket above 1,000. No maximum reward cap.')
      on conflict (referral_id, event_id, milestone_key, qualifying_ticket_count)
      do nothing;
    end if;
  end if;

  -- Cancel only pending milestone records if their threshold is no longer met.
  update public.organizer_referral_rewards
  set status = 'cancelled',
      admin_note = 'Approved paid ticket count fell below this milestone before review.'
  where referral_id = v_ref.id and event_id = v_event
    and status = 'pending_review' and milestone_key like 'milestone_%'
    and qualifying_ticket_count > v_count;

  return null;
end;
$$;

notify pgrst, 'reload schema';
