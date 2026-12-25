-- Cap all new organizer referral rewards at ₹5,000 per referred event.
-- Existing approved/paid history is preserved; future overflow batches only
-- award the remaining balance up to the per-event cap.

create or replace function public.evaluate_organizer_referral_event()
returns trigger language plpgsql security definer set search_path=public as $$
declare
  v_event uuid;
  v_owner uuid;
  v_ref public.organizer_referrals%rowtype;
  v_count integer;
  v_threshold integer;
  v_amount numeric(10,2);
  v_previous_overflow integer;
  v_baseline integer:=0;
  v_remaining numeric(10,2);
  v_batch_amount numeric(10,2);
begin
  v_event:=coalesce(new.event_id,old.event_id);
  select organizer_user_id into v_owner from public.events where id=v_event;
  if v_owner is null then return null; end if;
  select * into v_ref from public.organizer_referrals where referred_user_id=v_owner;
  if not found then return null; end if;
  select coalesce(sum(ticket_quantity),0)::integer into v_count
    from public.event_bookings where event_id=v_event and payment_status='approved';
  insert into public.organizer_referral_reward_baselines(referral_id,event_id,baseline_ticket_count)
    values(v_ref.id,v_event,0) on conflict(referral_id,event_id) do nothing;
  select baseline_ticket_count into v_baseline
    from public.organizer_referral_reward_baselines
    where referral_id=v_ref.id and event_id=v_event;
  if v_count<=v_baseline then return null; end if;

  -- The five milestone increments total ₹4,000.
  for v_threshold,v_amount in
    select * from (values
      (50,400.00::numeric),(100,400.00::numeric),(200,800.00::numeric),
      (500,1600.00::numeric),(1000,800.00::numeric)
    ) as milestones(ticket_threshold,reward_increment)
  loop
    if v_count>=v_threshold and v_baseline<v_threshold then
      insert into public.organizer_referral_rewards
        (referral_id,event_id,qualifying_ticket_count,milestone_key,reward_amount,status)
      values(v_ref.id,v_event,v_threshold,'milestone_'||v_threshold,v_amount,'pending_review')
      on conflict(referral_id,event_id,milestone_key,qualifying_ticket_count) do nothing;
    end if;
  end loop;

  -- Above 1,000 tickets, award ₹9 per additional ticket, but never exceed
  -- ₹5,000 in total active rewards for this event.
  if v_count>1000 then
    select greatest(coalesce(max(qualifying_ticket_count),1000),v_baseline,1000) into v_previous_overflow
      from public.organizer_referral_rewards
      where referral_id=v_ref.id and event_id=v_event and milestone_key='over_1000';

    select greatest(5000.00-coalesce(sum(reward_amount),0),0) into v_remaining
      from public.organizer_referral_rewards
      where referral_id=v_ref.id and event_id=v_event
        and status in('pending_review','approved','paid');

    if v_count>v_previous_overflow and v_remaining>0 then
      v_batch_amount:=least((v_count-v_previous_overflow)*9.00,v_remaining);
      if v_batch_amount>0 then
        insert into public.organizer_referral_rewards
          (referral_id,event_id,qualifying_ticket_count,milestone_key,reward_amount,status,admin_note)
        values(v_ref.id,v_event,v_count,'over_1000',v_batch_amount,'pending_review',
          'Additional-ticket batch at ₹9 per ticket, limited by the ₹5,000 per-event reward cap.')
        on conflict(referral_id,event_id,milestone_key,qualifying_ticket_count) do nothing;
      end if;
    end if;
  end if;

  -- Do not cancel previously earned/approved/paid records if ticket count later changes.
  update public.organizer_referral_rewards
    set status='cancelled',admin_note='Approved paid ticket count fell below this milestone before review.'
    where referral_id=v_ref.id and event_id=v_event and status='pending_review'
      and milestone_key like 'milestone_%'
      and qualifying_ticket_count>v_count;
  return null;
end;
$$;

notify pgrst,'reload schema';
