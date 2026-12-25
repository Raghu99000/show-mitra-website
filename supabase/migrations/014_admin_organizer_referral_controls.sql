-- Admin controls for the ShowMitra organizer referral program.
create or replace function public.admin_list_organizer_referral_rewards()
returns jsonb
language plpgsql
security definer
set search_path=public
as $$
declare v_rows jsonb;
begin
  if not exists(select 1 from public.user_roles where user_id=auth.uid() and role='admin') then
    raise exception 'Admin access required.';
  end if;

  select coalesce(jsonb_agg(jsonb_build_object(
    'reward_id',w.id,
    'referral_id',r.id,
    'referrer_user_id',r.referrer_user_id,
    'referrer_name',coalesce(referrer.raw_user_meta_data->>'full_name',referrer.email,'Organizer'),
    'referrer_email',referrer.email,
    'referral_code',r.referral_code,
    'referred_user_id',r.referred_user_id,
    'referred_name',coalesce(referred.raw_user_meta_data->>'full_name',referred.email,'Organizer'),
    'referred_email',referred.email,
    'event_id',e.id,
    'event_title',e.title,
    'ticket_count',coalesce(t.cnt,0),
    'qualifying_ticket_count',coalesce(w.qualifying_ticket_count,500),
    'reward_amount',coalesce(w.reward_amount,5000),
    'status',coalesce(w.status,'in_progress'),
    'qualified_at',w.qualified_at,
    'reviewed_at',w.reviewed_at,
    'paid_at',w.paid_at,
    'admin_note',w.admin_note
  ) order by r.created_at desc,e.created_at desc),'[]'::jsonb)
  into v_rows
  from public.organizer_referrals r
  join auth.users referrer on referrer.id=r.referrer_user_id
  join auth.users referred on referred.id=r.referred_user_id
  left join public.events e on e.organizer_user_id=r.referred_user_id
  left join public.organizer_referral_rewards w on w.referral_id=r.id and w.event_id=e.id
  left join lateral(
    select sum(b.ticket_quantity)::integer cnt
    from public.event_bookings b
    where b.event_id=e.id and b.payment_status='approved'
  ) t on true;

  return v_rows;
end;
$$;

create or replace function public.admin_update_organizer_referral_reward(
  p_reward_id uuid,
  p_status text,
  p_admin_note text default null
)
returns jsonb
language plpgsql
security definer
set search_path=public
as $$
declare v_reward public.organizer_referral_rewards%rowtype;
begin
  if not exists(select 1 from public.user_roles where user_id=auth.uid() and role='admin') then
    raise exception 'Admin access required.';
  end if;
  if p_status is null or p_status not in ('approved','paid','cancelled') then
    raise exception 'Invalid reward status.';
  end if;

  select * into v_reward
  from public.organizer_referral_rewards
  where id=p_reward_id
  for update;

  if not found then raise exception 'Referral reward not found.'; end if;
  if v_reward.status='paid' then raise exception 'A paid reward cannot be changed.'; end if;
  if v_reward.status='cancelled' and p_status<>'cancelled' then
    raise exception 'A cancelled reward cannot be reopened from the admin panel.';
  end if;
  if p_status='paid' and v_reward.status<>'approved' then
    raise exception 'Approve the reward before marking it paid.';
  end if;

  update public.organizer_referral_rewards
  set status=p_status,
      reviewed_at=case when p_status in ('approved','cancelled') then now() else reviewed_at end,
      paid_at=case when p_status='paid' then now() else paid_at end,
      admin_note=coalesce(nullif(trim(p_admin_note),''),admin_note)
  where id=p_reward_id
  returning * into v_reward;

  return jsonb_build_object('reward_id',v_reward.id,'status',v_reward.status,'paid_at',v_reward.paid_at);
end;
$$;

revoke all on function public.admin_list_organizer_referral_rewards() from public,anon;
revoke all on function public.admin_update_organizer_referral_reward(uuid,text,text) from public,anon;
grant execute on function public.admin_list_organizer_referral_rewards() to authenticated;
grant execute on function public.admin_update_organizer_referral_reward(uuid,text,text) to authenticated;
notify pgrst,'reload schema';
