-- ShowMitra referral rewards: start milestones at 100 approved tickets.
-- 100 tickets = ₹800 total; later milestone amounts remain cumulative:
-- 200 = ₹1,600, 500 = ₹3,200, 1,000 = ₹4,000.
-- Above 1,000, add ₹8 per additional approved ticket with no cap.
-- Existing paid/approved 50-ticket rewards are retained as historical payments.

-- Pending 50-ticket rewards are no longer eligible under the revised schedule.
update public.organizer_referral_rewards
set status = 'cancelled',
    admin_note = 'The 50-ticket milestone was removed from the referral reward schedule.'
where milestone_key = 'milestone_50'
  and status = 'pending_review';

-- Where the 100-ticket reward is still pending, make it the full ₹800
-- unless a previous 50-ticket reward was already approved or paid.
update public.organizer_referral_rewards r
set reward_amount = case
  when exists (
    select 1
    from public.organizer_referral_rewards old50
    where old50.referral_id = r.referral_id
      and old50.event_id = r.event_id
      and old50.milestone_key = 'milestone_50'
      and old50.status in ('approved', 'paid')
  ) then 400.00
  else 800.00
end,
admin_note = 'Updated 100-ticket milestone under the revised schedule.'
where r.milestone_key = 'milestone_100'
  and r.status = 'pending_review';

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
  v_had_paid_50 boolean := false;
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

  select exists (
    select 1
    from public.organizer_referral_rewards
    where referral_id = v_ref.id
      and event_id = v_event
      and milestone_key = 'milestone_50'
      and status in ('approved', 'paid')
  ) into v_had_paid_50;

  -- The 50-ticket milestone is removed. At 100 tickets, award ₹800
  -- unless ₹400 was already approved/paid at the former 50-ticket level.
  for v_threshold, v_amount in
    select * from (values
      (100, case when v_had_paid_50 then 400.00 else 800.00 end::numeric),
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

  -- Continue from the last recorded overflow batch. Apply ₹8 only to
  -- newly qualifying tickets above 1,000; preserve historical batches.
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
