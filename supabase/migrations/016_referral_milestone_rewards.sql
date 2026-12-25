-- ShowMitra referral rewards v2: separate milestone payout records.
-- Existing rewards are retained as legacy history; no paid record is rewritten.
alter table public.organizer_referral_rewards
  add column if not exists milestone_key text;
update public.organizer_referral_rewards
set milestone_key='legacy_500'
where milestone_key is null;
alter table public.organizer_referral_rewards
  alter column milestone_key set not null;
alter table public.organizer_referral_rewards
  drop constraint if exists organizer_referral_rewards_referral_id_event_id_key;
create unique index if not exists organizer_referral_rewards_milestone_uidx
  on public.organizer_referral_rewards(referral_id,event_id,milestone_key,qualifying_ticket_count);

alter table public.organizer_referral_withdrawals
  drop constraint if exists organizer_referral_withdrawals_amount_check;
alter table public.organizer_referral_withdrawals
  alter column amount drop default;
-- Keep historical withdrawal amounts intact. New requests use the exact approved reward amount.

-- Freeze each referred event's ticket count at rollout so old sales cannot earn
-- the new schedule retroactively or duplicate a legacy ₹5,000 reward.
create table if not exists public.organizer_referral_reward_baselines(
  referral_id uuid not null references public.organizer_referrals(id) on delete cascade,
  event_id uuid not null references public.events(id) on delete cascade,
  baseline_ticket_count integer not null default 0,
  created_at timestamptz not null default now(),
  primary key(referral_id,event_id)
);
insert into public.organizer_referral_reward_baselines(referral_id,event_id,baseline_ticket_count)
select r.id,e.id,coalesce(t.cnt,0)
from public.organizer_referrals r
join public.events e on e.organizer_user_id=r.referred_user_id
left join lateral(select sum(b.ticket_quantity)::integer cnt from public.event_bookings b
  where b.event_id=e.id and b.payment_status='approved') t on true
on conflict(referral_id,event_id) do nothing;
-- Old, not-yet-approved ₹5,000 rewards are superseded by the new schedule.
update public.organizer_referral_rewards
set status='cancelled',reviewed_at=now(),
    admin_note='Superseded by the milestone reward schedule introduced in migration 016.'
where milestone_key='legacy_500' and status='pending_review';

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

  -- Each threshold creates its own incremental reward record.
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

  -- Above 1,000 tickets, create a separate ₹9-per-additional-ticket batch.
  if v_count>1000 then
    select greatest(coalesce(max(qualifying_ticket_count),1000),v_baseline,1000) into v_previous_overflow
      from public.organizer_referral_rewards
      where referral_id=v_ref.id and event_id=v_event and milestone_key='over_1000';
    if v_count>v_previous_overflow then
      insert into public.organizer_referral_rewards
        (referral_id,event_id,qualifying_ticket_count,milestone_key,reward_amount,status,admin_note)
      values(v_ref.id,v_event,v_count,'over_1000',(v_count-v_previous_overflow)*9.00,'pending_review',
        'Additional-ticket batch: '||(v_count-v_previous_overflow)||' ticket(s) at ₹9 each.')
      on conflict(referral_id,event_id,milestone_key,qualifying_ticket_count) do nothing;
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

-- Admin list now returns one row per individual milestone/batch.
create or replace function public.admin_list_organizer_referral_rewards()
returns jsonb language plpgsql security definer set search_path=public as $$
declare v_rows jsonb;
begin
  if not exists(select 1 from public.user_roles where user_id=auth.uid() and role='admin') then
    raise exception 'Admin access required.';
  end if;
  select coalesce(jsonb_agg(jsonb_build_object(
    'reward_id',w.id,'referral_id',r.id,
    'referrer_user_id',r.referrer_user_id,
    'referrer_name',coalesce(referrer.raw_user_meta_data->>'full_name',referrer.email,'Organizer'),
    'referrer_email',referrer.email,'referral_code',r.referral_code,
    'referred_user_id',r.referred_user_id,
    'referred_name',coalesce(referred.raw_user_meta_data->>'full_name',referred.email,'Organizer'),
    'referred_email',referred.email,'event_id',e.id,'event_title',e.title,
    'ticket_count',coalesce(t.cnt,0),
    'qualifying_ticket_count',w.qualifying_ticket_count,
    'milestone_key',w.milestone_key,'reward_amount',w.reward_amount,'status',w.status,
    'qualified_at',w.qualified_at,'reviewed_at',w.reviewed_at,'paid_at',w.paid_at,'admin_note',w.admin_note
  ) order by r.created_at desc,e.created_at desc,w.qualifying_ticket_count,w.qualified_at),'[]'::jsonb)
  into v_rows
  from public.organizer_referral_rewards w
  join public.organizer_referrals r on r.id=w.referral_id
  join auth.users referrer on referrer.id=r.referrer_user_id
  join auth.users referred on referred.id=r.referred_user_id
  join public.events e on e.id=w.event_id
  left join lateral(select sum(b.ticket_quantity)::integer cnt from public.event_bookings b
    where b.event_id=e.id and b.payment_status='approved') t on true;
  return v_rows;
end;
$$;

create or replace function public.get_my_organizer_referral_dashboard()
returns jsonb language plpgsql security definer set search_path=public as $$
declare v_uid uuid:=auth.uid(); v_code text; v_rows jsonb;
begin
 if v_uid is null then raise exception 'Please sign in.'; end if;
 insert into public.organizer_referral_codes(user_id,referral_code)
 values(v_uid,'SM'||upper(substr(encode(gen_random_bytes(8),'hex'),1,10))) on conflict(user_id) do nothing;
 select referral_code into v_code from public.organizer_referral_codes where user_id=v_uid;
 select coalesce(jsonb_agg(jsonb_build_object(
  'organizer_name',coalesce(nullif(u.raw_user_meta_data->>'full_name',''),'Organizer'),
  'event_title',e.title,'event_id',e.id,'ticket_count',coalesce(t.cnt,0),
  'earned_reward',coalesce(rew.total,0),
  'reward_status',case when coalesce(rew.pending_count,0)>0 then 'pending_review'
    when coalesce(rew.approved_count,0)>0 then 'approved'
    when coalesce(rew.paid_count,0)>0 then 'paid' else 'in_progress' end
 ) order by e.created_at desc),'[]'::jsonb) into v_rows
 from public.organizer_referrals f
 join auth.users u on u.id=f.referred_user_id
 join public.events e on e.organizer_user_id=f.referred_user_id
 left join lateral(select sum(b.ticket_quantity)::integer cnt from public.event_bookings b
   where b.event_id=e.id and b.payment_status='approved') t on true
 left join lateral(select
   sum(case when w.status in('pending_review','approved','paid') then w.reward_amount else 0 end) total,
   count(*) filter(where w.status='pending_review') pending_count,
   count(*) filter(where w.status='approved') approved_count,
   count(*) filter(where w.status='paid') paid_count
   from public.organizer_referral_rewards w where w.referral_id=f.id and w.event_id=e.id) rew on true
 where f.referrer_user_id=v_uid;
 return jsonb_build_object('referral_code',v_code,'progress',v_rows);
end;
$$;

create or replace function public.get_my_organizer_referral_withdrawals()
returns jsonb language plpgsql security definer set search_path=public as $$
declare v_uid uuid:=auth.uid(); v_rows jsonb;
begin
 if v_uid is null then raise exception 'Please sign in.'; end if;
 select coalesce(jsonb_agg(jsonb_build_object(
  'reward_id',w.id,'event_title',e.title,'milestone_key',w.milestone_key,
  'qualifying_ticket_count',w.qualifying_ticket_count,'reward_amount',w.reward_amount,
  'reward_status',w.status,'withdrawal_id',x.id,'withdrawal_status',x.status
 ) order by w.qualified_at desc),'[]'::jsonb) into v_rows
 from public.organizer_referral_rewards w
 join public.organizer_referrals r on r.id=w.referral_id and r.referrer_user_id=v_uid
 join public.events e on e.id=w.event_id
 left join public.organizer_referral_withdrawals x on x.reward_id=w.id
 where w.status in('approved','paid') or (w.status='pending_review');
 return v_rows;
end;
$$;

create or replace function public.request_organizer_referral_withdrawal(p_reward_id uuid)
returns jsonb language plpgsql security definer set search_path=public as $$
declare v_uid uuid:=auth.uid(); v_reward public.organizer_referral_rewards%rowtype;
  v_referrer uuid; v_row public.organizer_referral_withdrawals%rowtype;
begin
 if v_uid is null then raise exception 'Please sign in.'; end if;
 select r.referrer_user_id into v_referrer from public.organizer_referral_rewards w
 join public.organizer_referrals r on r.id=w.referral_id where w.id=p_reward_id;
 if v_referrer is distinct from v_uid then raise exception 'You are not authorized to withdraw this reward.'; end if;
 select * into v_reward from public.organizer_referral_rewards where id=p_reward_id for update;
 if v_reward.status<>'approved' then raise exception 'Only an admin-approved milestone reward can be withdrawn.'; end if;
 insert into public.organizer_referral_withdrawals(reward_id,referrer_user_id,amount)
 values(p_reward_id,v_uid,v_reward.reward_amount) on conflict(reward_id) do nothing;
 select * into v_row from public.organizer_referral_withdrawals where reward_id=p_reward_id;
 if v_row.status='rejected' then
  update public.organizer_referral_withdrawals set status='requested',requested_at=now(),
    updated_at=now(),admin_note=null where id=v_row.id returning * into v_row;
 end if;
 return jsonb_build_object('withdrawal_id',v_row.id,'status',v_row.status);
end;
$$;

revoke all on function public.admin_list_organizer_referral_rewards() from public,anon;
revoke all on function public.get_my_organizer_referral_dashboard() from public,anon;
revoke all on function public.get_my_organizer_referral_withdrawals() from public,anon;
revoke all on function public.request_organizer_referral_withdrawal(uuid) from public,anon;
grant execute on function public.admin_list_organizer_referral_rewards() to authenticated;
grant execute on function public.get_my_organizer_referral_dashboard() to authenticated;
grant execute on function public.get_my_organizer_referral_withdrawals() to authenticated;
grant execute on function public.request_organizer_referral_withdrawal(uuid) to authenticated;
notify pgrst,'reload schema';
