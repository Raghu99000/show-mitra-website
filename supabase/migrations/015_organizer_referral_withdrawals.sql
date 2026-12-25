-- ShowMitra referral withdrawal requests. Rewards become withdrawable only after admin approval.
create table if not exists public.organizer_referral_withdrawals(
 id uuid primary key default gen_random_uuid(),
 reward_id uuid not null unique references public.organizer_referral_rewards(id) on delete restrict,
 referrer_user_id uuid not null references auth.users(id) on delete cascade,
 amount numeric(10,2) not null default 5000 check(amount=5000),
 status text not null default 'requested' check(status in('requested','processing','paid','rejected')),
 requested_at timestamptz not null default now(),
 updated_at timestamptz not null default now(),
 paid_at timestamptz,
 admin_note text
);
create index if not exists organizer_referral_withdrawals_status_idx on public.organizer_referral_withdrawals(status);
alter table public.organizer_referral_withdrawals enable row level security;
drop policy if exists "Referrers read own withdrawal requests" on public.organizer_referral_withdrawals;
create policy "Referrers read own withdrawal requests" on public.organizer_referral_withdrawals for select to authenticated using(referrer_user_id=auth.uid());
revoke all on public.organizer_referral_withdrawals from anon,authenticated;
grant select on public.organizer_referral_withdrawals to authenticated;

-- Referrer view exposes only approved/published events and the referred organizer's display name, never email or phone.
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
  'reward_status',coalesce(w.status,'in_progress')
 ) order by e.created_at desc),'[]'::jsonb) into v_rows
 from public.organizer_referrals f
 join auth.users u on u.id=f.referred_user_id
 join public.events e on e.organizer_user_id=f.referred_user_id
 left join lateral(select sum(b.ticket_quantity)::integer cnt from public.event_bookings b where b.event_id=e.id and b.payment_status='approved') t on true
 left join public.organizer_referral_rewards w on w.referral_id=f.id and w.event_id=e.id
 where f.referrer_user_id=v_uid;
 return jsonb_build_object('referral_code',v_code,'progress',v_rows);
end $$;
revoke all on function public.get_my_organizer_referral_dashboard() from public,anon;
grant execute on function public.get_my_organizer_referral_dashboard() to authenticated;

create or replace function public.get_my_organizer_referral_withdrawals()
returns jsonb language plpgsql security definer set search_path=public as $$
declare v_uid uuid:=auth.uid(); v_rows jsonb;
begin
 if v_uid is null then raise exception 'Please sign in.'; end if;
 select coalesce(jsonb_agg(jsonb_build_object(
  'reward_id',w.id,'event_title',e.title,'reward_amount',w.reward_amount,'reward_status',w.status,
  'withdrawal_id',x.id,'withdrawal_status',x.status
 ) order by w.qualified_at desc),'[]'::jsonb) into v_rows
 from public.organizer_referral_rewards w
 join public.organizer_referrals r on r.id=w.referral_id and r.referrer_user_id=v_uid
 join public.events e on e.id=w.event_id
 left join public.organizer_referral_withdrawals x on x.reward_id=w.id
 where w.status='approved';
 return v_rows;
end $$;

create or replace function public.request_organizer_referral_withdrawal(p_reward_id uuid)
returns jsonb language plpgsql security definer set search_path=public as $$
declare v_uid uuid:=auth.uid(); v_reward public.organizer_referral_rewards%rowtype; v_referrer uuid; v_row public.organizer_referral_withdrawals%rowtype;
begin
 if v_uid is null then raise exception 'Please sign in.'; end if;
 select r.referrer_user_id into v_referrer from public.organizer_referral_rewards w join public.organizer_referrals r on r.id=w.referral_id where w.id=p_reward_id;
 if v_referrer is distinct from v_uid then raise exception 'You are not authorized to withdraw this reward.'; end if;
 select * into v_reward from public.organizer_referral_rewards where id=p_reward_id for update;
 if v_reward.status<>'approved' or v_reward.reward_amount<>5000 then raise exception 'Only an admin-approved ₹5,000 reward can be withdrawn.'; end if;
 insert into public.organizer_referral_withdrawals(reward_id,referrer_user_id,amount)
 values(p_reward_id,v_uid,5000) on conflict(reward_id) do nothing;
 select * into v_row from public.organizer_referral_withdrawals where reward_id=p_reward_id;
 if v_row.status='rejected' then
  update public.organizer_referral_withdrawals set status='requested',requested_at=now(),updated_at=now(),admin_note=null where id=v_row.id returning * into v_row;
 end if;
 return jsonb_build_object('withdrawal_id',v_row.id,'status',v_row.status);
end $$;

create or replace function public.admin_list_organizer_referral_withdrawals()
returns jsonb language plpgsql security definer set search_path=public as $$
declare v_rows jsonb;
begin
 if not exists(select 1 from public.user_roles where user_id=auth.uid() and role='admin') then raise exception 'Admin access required.'; end if;
 select coalesce(jsonb_agg(jsonb_build_object(
  'withdrawal_id',x.id,'referrer_user_id',x.referrer_user_id,
  'referrer_name',coalesce(nullif(u.raw_user_meta_data->>'full_name',''),'Organizer'),
  'event_title',e.title,'amount',x.amount,'status',x.status,'requested_at',x.requested_at,'admin_note',x.admin_note
 ) order by x.requested_at),'[]'::jsonb) into v_rows
 from public.organizer_referral_withdrawals x
 join auth.users u on u.id=x.referrer_user_id
 join public.organizer_referral_rewards w on w.id=x.reward_id
 join public.events e on e.id=w.event_id;
 return v_rows;
end $$;

create or replace function public.admin_update_organizer_referral_withdrawal(p_withdrawal_id uuid,p_status text,p_note text default null)
returns jsonb language plpgsql security definer set search_path=public as $$
declare v_row public.organizer_referral_withdrawals%rowtype;
begin
 if not exists(select 1 from public.user_roles where user_id=auth.uid() and role='admin') then raise exception 'Admin access required.'; end if;
 if p_status not in('processing','paid','rejected') then raise exception 'Invalid withdrawal status.'; end if;
 select * into v_row from public.organizer_referral_withdrawals where id=p_withdrawal_id for update;
 if not found then raise exception 'Withdrawal request not found.'; end if;
 if v_row.status in('paid','rejected') then raise exception 'This withdrawal request is already closed.'; end if;
 if p_status='paid' and v_row.status<>'processing' then raise exception 'Mark the request processing before marking it paid.'; end if;
 if p_status in('paid','rejected') and nullif(trim(p_note),'') is null then raise exception 'Payment reference or rejection reason is required.'; end if;
 update public.organizer_referral_withdrawals set status=p_status,updated_at=now(),
  paid_at=case when p_status='paid' then now() else paid_at end,
  admin_note=coalesce(nullif(trim(p_note),''),admin_note)
 where id=p_withdrawal_id returning * into v_row;
 return jsonb_build_object('withdrawal_id',v_row.id,'status',v_row.status,'paid_at',v_row.paid_at);
end $$;
revoke all on function public.get_my_organizer_referral_withdrawals() from public,anon;
revoke all on function public.request_organizer_referral_withdrawal(uuid) from public,anon;
revoke all on function public.admin_list_organizer_referral_withdrawals() from public,anon;
revoke all on function public.admin_update_organizer_referral_withdrawal(uuid,text,text) from public,anon;
grant execute on function public.get_my_organizer_referral_withdrawals() to authenticated;
grant execute on function public.request_organizer_referral_withdrawal(uuid) to authenticated;
grant execute on function public.admin_list_organizer_referral_withdrawals() to authenticated;
grant execute on function public.admin_update_organizer_referral_withdrawal(uuid,text,text) to authenticated;
notify pgrst,'reload schema';
