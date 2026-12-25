-- ShowMitra Organizer Referral Program: ₹5,000 after 500 approved tickets on ONE event.
create table if not exists public.organizer_referral_codes(
 user_id uuid primary key references auth.users(id) on delete cascade,
 referral_code text not null unique,
 created_at timestamptz not null default now()
);
create table if not exists public.organizer_referrals(
 id uuid primary key default gen_random_uuid(),
 referrer_user_id uuid not null references auth.users(id) on delete cascade,
 referred_user_id uuid not null unique references auth.users(id) on delete cascade,
 referral_code text not null,
 created_at timestamptz not null default now(),
 check(referrer_user_id<>referred_user_id)
);
create table if not exists public.organizer_referral_rewards(
 id uuid primary key default gen_random_uuid(),
 referral_id uuid not null references public.organizer_referrals(id) on delete cascade,
 event_id uuid not null references public.events(id) on delete cascade,
 qualifying_ticket_count integer not null default 500,
 reward_amount numeric(10,2) not null default 5000,
 status text not null default 'pending_review' check(status in('pending_review','approved','paid','cancelled')),
 qualified_at timestamptz not null default now(),
 reviewed_at timestamptz,
 paid_at timestamptz,
 admin_note text,
 unique(referral_id,event_id)
);
create index if not exists organizer_referrals_referrer_idx on public.organizer_referrals(referrer_user_id);
create index if not exists organizer_referral_rewards_status_idx on public.organizer_referral_rewards(status);
alter table public.organizer_referral_codes enable row level security;
alter table public.organizer_referrals enable row level security;
alter table public.organizer_referral_rewards enable row level security;
drop policy if exists "Users read own referral code" on public.organizer_referral_codes;
create policy "Users read own referral code" on public.organizer_referral_codes for select to authenticated using(user_id=auth.uid());
drop policy if exists "Referrers read own referrals" on public.organizer_referrals;
create policy "Referrers read own referrals" on public.organizer_referrals for select to authenticated using(referrer_user_id=auth.uid());
drop policy if exists "Referrers read own rewards" on public.organizer_referral_rewards;
create policy "Referrers read own rewards" on public.organizer_referral_rewards for select to authenticated using(exists(select 1 from public.organizer_referrals r where r.id=referral_id and r.referrer_user_id=auth.uid()));
revoke all on public.organizer_referral_codes,public.organizer_referrals,public.organizer_referral_rewards from anon,authenticated;
grant select on public.organizer_referral_codes,public.organizer_referrals,public.organizer_referral_rewards to authenticated;

create or replace function public.get_my_organizer_referral_dashboard()
returns jsonb language plpgsql security definer set search_path=public as $$
declare v_uid uuid:=auth.uid(); v_code text; v_rows jsonb;
begin
 if v_uid is null then raise exception 'Please sign in.'; end if;
 insert into public.organizer_referral_codes(user_id,referral_code)
 values(v_uid,'SM'||upper(substr(encode(gen_random_bytes(8),'hex'),1,10))) on conflict(user_id) do nothing;
 select referral_code into v_code from public.organizer_referral_codes where user_id=v_uid;
 select coalesce(jsonb_agg(jsonb_build_object(
  'organizer_name',coalesce(u.raw_user_meta_data->>'full_name',u.email,'Organizer'),
  'event_title',e.title,'event_id',e.id,'ticket_count',coalesce(t.cnt,0),
  'reward_status',coalesce(w.status,'in_progress')
 ) order by e.created_at desc),'[]'::jsonb) into v_rows
 from public.organizer_referrals f join auth.users u on u.id=f.referred_user_id
 left join public.events e on e.organizer_user_id=f.referred_user_id
 left join lateral(select sum(b.ticket_quantity)::integer cnt from public.event_bookings b where b.event_id=e.id and b.payment_status='approved') t on true
 left join public.organizer_referral_rewards w on w.referral_id=f.id and w.event_id=e.id
 where f.referrer_user_id=v_uid;
 return jsonb_build_object('referral_code',v_code,'progress',v_rows);
end $$;
revoke all on function public.get_my_organizer_referral_dashboard() from public,anon;
grant execute on function public.get_my_organizer_referral_dashboard() to authenticated;

create or replace function public.capture_organizer_referral_signup()
returns trigger language plpgsql security definer set search_path=public as $$
declare v_code text; v_referrer uuid;
begin
 v_code:=upper(regexp_replace(coalesce(new.raw_user_meta_data->>'referral_code',''),'[^A-Z0-9]','','g'));
 if v_code='' then return new; end if;
 select user_id into v_referrer from public.organizer_referral_codes where referral_code=v_code;
 if v_referrer is not null and v_referrer<>new.id then
  insert into public.organizer_referrals(referrer_user_id,referred_user_id,referral_code)
  values(v_referrer,new.id,v_code) on conflict(referred_user_id) do nothing;
 end if;
 return new;
end $$;
drop trigger if exists capture_organizer_referral_signup on auth.users;
create trigger capture_organizer_referral_signup after insert on auth.users for each row execute function public.capture_organizer_referral_signup();

create or replace function public.evaluate_organizer_referral_event()
returns trigger language plpgsql security definer set search_path=public as $$
declare v_event uuid; v_owner uuid; v_ref public.organizer_referrals%rowtype; v_count integer;
begin
 v_event:=coalesce(new.event_id,old.event_id);
 select organizer_user_id into v_owner from public.events where id=v_event;
 if v_owner is null then return coalesce(new,old); end if;
 select * into v_ref from public.organizer_referrals where referred_user_id=v_owner;
 if not found then return coalesce(new,old); end if;
 select coalesce(sum(ticket_quantity),0)::integer into v_count from public.event_bookings
 where event_id=v_event and payment_status='approved';
 if v_count>=500 then
  insert into public.organizer_referral_rewards(referral_id,event_id,qualifying_ticket_count,reward_amount,status)
  values(v_ref.id,v_event,500,5000,'pending_review')
  on conflict(referral_id,event_id) do update set status=case when public.organizer_referral_rewards.status='cancelled' then 'pending_review' else public.organizer_referral_rewards.status end;
 else
  update public.organizer_referral_rewards set status='cancelled',admin_note='Approved paid ticket count fell below 500.'
  where referral_id=v_ref.id and event_id=v_event and status='pending_review';
 end if;
 return coalesce(new,old);
end $$;
drop trigger if exists evaluate_organizer_referral_event on public.event_bookings;
create trigger evaluate_organizer_referral_event after insert or update of payment_status,ticket_quantity,event_id on public.event_bookings
for each row execute function public.evaluate_organizer_referral_event();
notify pgrst,'reload schema';
