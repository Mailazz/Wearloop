-- =====================================================================
-- VELOURE schema v4: MONEY + TRUST + ADMIN  (v3 ke BAAD chalao)
-- Safe to re-run. Koi purana data delete nahi hota.
-- Admin kaam Edge Functions ki jagah RLS-protected RPCs (security definer) se hote hain.
-- =====================================================================

-- listing_status me naya value (enum add ko isi transaction me use nahi karte)
alter type public.listing_status add value if not exists 'hidden_review';

-- ---------- 1. HELPERS ----------------------------------------------
create or replace function public.bypass() returns boolean language sql stable as $$
  select coalesce(current_setting('veloure.bypass', true), '') = '1'
$$;

-- ---------- 2. PROFILES: naye columns --------------------------------
alter table public.profiles
  add column if not exists role text not null default 'user',
  add column if not exists is_super_admin boolean not null default false,
  add column if not exists is_verified boolean not null default false,
  add column if not exists verified_at timestamptz,
  add column if not exists is_banned boolean not null default false,
  add column if not exists banned_reason text,
  add column if not exists trust_score int not null default 0,
  add column if not exists completed_rentals int not null default 0,
  add column if not exists upheld_reports int not null default 0,
  add column if not exists no_shows int not null default 0,
  add column if not exists is_trusted boolean not null default false,
  add column if not exists listing_restricted boolean not null default false,
  add column if not exists pro_until timestamptz,
  add column if not exists pro_free_boost_at timestamptz;
do $$ begin
  alter table public.profiles add constraint profiles_role_check check (role in ('user','admin'));
exception when duplicate_object then null; end $$;

create or replace function public.is_admin() returns boolean
language sql stable security definer set search_path = public as $$
  select coalesce((select role = 'admin' and not is_banned from profiles where id = auth.uid()), false)
$$;
grant execute on function public.is_admin() to authenticated;

create or replace function public.is_banned_user(u uuid) returns boolean
language sql stable security definer set search_path = public as $$
  select coalesce((select is_banned from profiles where id = u), false)
$$;
create or replace function public.is_pro(u uuid) returns boolean
language sql stable security definer set search_path = public as $$
  select coalesce((select pro_until > now() from profiles where id = u), false)
$$;

-- Column privileges: users sirf apni profile ke safe columns badal sakte / dekh sakte hain.
revoke select on public.profiles from anon, authenticated;
grant select (id, username, full_name, avatar_url, bio, city, phone_verified, email_verified, id_verified,
  rating_avg, rating_count, setup_done, notif_prefs, created_at, role, is_verified, verified_at, is_banned,
  completed_rentals, is_trusted, pro_until) on public.profiles to authenticated;
revoke update on public.profiles from anon, authenticated;
grant update (username, full_name, avatar_url, bio, city, setup_done, notif_prefs) on public.profiles to authenticated;

create or replace function public.profiles_guard() returns trigger language plpgsql security definer set search_path = public as $$
begin
  if pg_trigger_depth() = 1 and auth.uid() is not null and not public.bypass() then
    new.id_verified := old.id_verified; new.phone_verified := old.phone_verified; new.email_verified := old.email_verified;
    new.rating_avg := old.rating_avg; new.rating_count := old.rating_count; new.id := old.id;
    new.role := old.role; new.is_super_admin := old.is_super_admin; new.is_verified := old.is_verified;
    new.verified_at := old.verified_at; new.is_banned := old.is_banned; new.banned_reason := old.banned_reason;
    new.trust_score := old.trust_score; new.completed_rentals := old.completed_rentals;
    new.upheld_reports := old.upheld_reports; new.no_shows := old.no_shows; new.is_trusted := old.is_trusted;
    new.listing_restricted := old.listing_restricted; new.pro_until := old.pro_until;
    new.pro_free_boost_at := old.pro_free_boost_at;
  end if;
  return new;
end $$;

-- ---------- 3. APP SETTINGS ------------------------------------------
create table if not exists public.app_settings (
  key text primary key,
  value jsonb not null,
  updated_at timestamptz not null default now(),
  updated_by uuid references public.profiles(id) on delete set null
);
alter table public.app_settings enable row level security;
drop policy if exists settings_read on public.app_settings;
create policy settings_read on public.app_settings for select to authenticated using (true);
-- writes: sirf admin RPC (admin_set_setting)

insert into public.app_settings(key, value) values
  ('payment_methods', '{"easypaisa":"","jazzcash":"","account_title":""}'),
  ('boost_plans', '[{"id":"b3","days":3,"price":300},{"id":"b7","days":7,"price":600},{"id":"b14","days":14,"price":1000}]'),
  ('verification_fee', '{"enabled":false,"price":0}'),
  ('pro_plan', '{"enabled":false,"price_monthly":0}'),
  ('commission', '{"enabled":false,"percent":0}'),
  ('new_user_limits', '{"max_active_listings":3,"days":14}'),
  ('report_autohide_threshold', '3'),
  ('normal_listing_limit', '15')
on conflict (key) do nothing;

create or replace function public.setting(k text) returns jsonb
language sql stable security definer set search_path = public as $$
  select value from app_settings where key = k
$$;

-- ---------- 4. NAYI TABLES -------------------------------------------
create table if not exists public.verification_requests (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null references public.profiles(id) on delete cascade,
  cnic_front_path text, cnic_back_path text, selfie_path text,
  payment_id uuid,
  status text not null default 'pending' check (status in ('pending','approved','rejected')),
  reject_reason text,
  created_at timestamptz not null default now(),
  decided_at timestamptz,
  decided_by uuid references public.profiles(id) on delete set null,
  purge_at timestamptz,
  purged_at timestamptz
);
create index if not exists vr_user_idx on public.verification_requests(user_id, created_at desc);
create index if not exists vr_status_idx on public.verification_requests(status, created_at);

create table if not exists public.manual_payments (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null references public.profiles(id) on delete cascade,
  purpose text not null check (purpose in ('boost','verification','pro')),
  ref_id uuid,
  plan_id text,
  plan_days int,
  amount int not null check (amount >= 0),
  method text not null check (method in ('easypaisa','jazzcash')),
  tid text not null,
  screenshot_path text,
  status text not null default 'pending' check (status in ('pending','approved','rejected')),
  reject_reason text,
  created_at timestamptz not null default now(),
  decided_at timestamptz,
  decided_by uuid references public.profiles(id) on delete set null
);
-- ek TID dobara nahi chalti (rejected wali dobara try ho sakti hai)
create unique index if not exists manual_payments_tid_uidx on public.manual_payments (method, upper(btrim(tid))) where status <> 'rejected';
create index if not exists mp_status_idx on public.manual_payments(status, created_at);
create index if not exists mp_user_idx on public.manual_payments(user_id, created_at desc);

create table if not exists public.boosts (
  id uuid primary key default gen_random_uuid(),
  listing_id uuid not null references public.listings(id) on delete cascade,
  owner_id uuid not null references public.profiles(id) on delete cascade,
  payment_id uuid references public.manual_payments(id) on delete set null,
  starts_at timestamptz not null default now(),
  ends_at timestamptz not null,
  status text not null default 'active' check (status in ('active','expired'))
);
create index if not exists boosts_listing_idx on public.boosts(listing_id, ends_at desc);
create or replace view public.active_boosts as
  select b.listing_id, b.owner_id, b.ends_at from public.boosts b
  where b.status = 'active' and now() between b.starts_at and b.ends_at;
grant select on public.active_boosts to authenticated;

create table if not exists public.admin_audit_log (
  id uuid primary key default gen_random_uuid(),
  admin_id uuid references public.profiles(id) on delete set null,
  action text not null, target_type text, target_id text, note text,
  created_at timestamptz not null default now()
);
create index if not exists audit_idx on public.admin_audit_log(created_at desc);

create table if not exists public.rental_checks (
  id uuid primary key default gen_random_uuid(),
  rent_request_id uuid not null references public.rent_requests(id) on delete cascade,
  type text not null check (type in ('before','after')),
  photos text[] not null default '{}',
  added_by uuid not null references public.profiles(id) on delete cascade,
  created_at timestamptz not null default now()
);
create index if not exists rc_req_idx on public.rental_checks(rent_request_id);

create table if not exists public.disputes (
  id uuid primary key default gen_random_uuid(),
  rent_request_id uuid not null references public.rent_requests(id) on delete cascade,
  reporter_id uuid not null references public.profiles(id) on delete cascade,
  against_id uuid not null references public.profiles(id) on delete cascade,
  reason text not null,
  description text,
  media text[] not null default '{}',
  status text not null default 'open' check (status in ('open','resolved','dismissed')),
  resolution_note text,
  reply_text text, reply_media text[] not null default '{}', replied_at timestamptz,
  created_at timestamptz not null default now(),
  decided_at timestamptz,
  decided_by uuid references public.profiles(id) on delete set null
);
create index if not exists disputes_status_idx on public.disputes(status, created_at);

create table if not exists public.listing_private (
  listing_id uuid primary key references public.listings(id) on delete cascade,
  pickup_address text
);

alter table public.listings add column if not exists area text;
alter table public.listing_media add column if not exists file_hash text;
create index if not exists listing_media_hash_idx on public.listing_media(file_hash) where file_hash is not null;
alter table public.reviews add column if not exists role text;
alter table public.reports add column if not exists status text not null default 'open';
alter table public.reports add column if not exists resolved_by uuid;
alter table public.reports add column if not exists resolved_at timestamptz;
alter table public.reports add column if not exists note text;
do $$ begin
  alter table public.reports add constraint reports_status_check check (status in ('open','upheld','dismissed'));
exception when duplicate_object then null; end $$;

-- ---------- 5. RLS ---------------------------------------------------
alter table public.verification_requests enable row level security;
alter table public.manual_payments enable row level security;
alter table public.boosts enable row level security;
alter table public.admin_audit_log enable row level security;
alter table public.rental_checks enable row level security;
alter table public.disputes enable row level security;
alter table public.listing_private enable row level security;

drop policy if exists vr_read on public.verification_requests;
create policy vr_read on public.verification_requests for select to authenticated using (user_id = auth.uid() or public.is_admin());
drop policy if exists mp_read on public.manual_payments;
create policy mp_read on public.manual_payments for select to authenticated using (user_id = auth.uid() or public.is_admin());
drop policy if exists boosts_read on public.boosts;
create policy boosts_read on public.boosts for select to authenticated using (owner_id = auth.uid() or public.is_admin());
drop policy if exists audit_read on public.admin_audit_log;
create policy audit_read on public.admin_audit_log for select to authenticated using (public.is_admin());
drop policy if exists rc_read on public.rental_checks;
create policy rc_read on public.rental_checks for select to authenticated using (
  public.is_admin() or exists (select 1 from public.rent_requests r where r.id = rent_request_id and auth.uid() in (r.renter_id, r.owner_id)));
drop policy if exists disputes_read on public.disputes;
create policy disputes_read on public.disputes for select to authenticated using (auth.uid() in (reporter_id, against_id) or public.is_admin());
drop policy if exists lp_all on public.listing_private;
create policy lp_all on public.listing_private for all to authenticated
  using (exists (select 1 from public.listings l where l.id = listing_id and l.owner_id = auth.uid()))
  with check (exists (select 1 from public.listings l where l.id = listing_id and l.owner_id = auth.uid()));

-- insert/update in tables ke liye koi client policy nahi: sab RPC se.
revoke insert, update, delete on public.verification_requests, public.manual_payments, public.boosts,
  public.admin_audit_log, public.rental_checks, public.disputes from anon, authenticated;


-- reports: user apni reports dekhe, admin sab
drop policy if exists reports_read on public.reports;
create policy reports_read on public.reports for select to authenticated using (reporter_id = auth.uid() or public.is_admin());
drop policy if exists reports_admin_upd on public.reports;

-- listings: admin sab dekh sake, banned owner ki listings chhup jayein
create or replace function public.owner_banned(u uuid) returns boolean
language sql stable security definer set search_path = public as $$
  select coalesce((select is_banned from profiles where id = u), false)
$$;
drop policy if exists listings_read on public.listings;
create policy listings_read on public.listings for select to authenticated using (
  owner_id = auth.uid() or public.is_admin()
  or (status in ('active','on_rent','sold') and not public.is_blocked(auth.uid(), owner_id) and not public.owner_banned(owner_id)));

-- ---------- 6. TRIGGERS: ban, limits, rate limits --------------------
create or replace function public.audit(p_action text, p_type text, p_id text, p_note text default null) returns void
language sql security definer set search_path = public as $$
  insert into admin_audit_log(admin_id, action, target_type, target_id, note) values (auth.uid(), p_action, p_type, p_id, p_note)
$$;
revoke all on function public.audit(text,text,text,text) from public, anon, authenticated;

create or replace function public.notify_admins(p_type text, p_title text, p_body text, p_data jsonb default '{}'::jsonb) returns void
language plpgsql security definer set search_path = public as $$
declare r record;
begin
  for r in select id from profiles where role = 'admin' and not is_banned loop
    perform notify(r.id, p_type, 'updates', p_title, p_body, p_data);
  end loop;
end $$;
revoke all on function public.notify_admins(text,text,text,jsonb) from public, anon, authenticated;

create or replace function public.ban_guard() returns trigger language plpgsql security definer set search_path = public as $$
begin
  if pg_trigger_depth() = 1 and auth.uid() is not null and not public.bypass() and public.is_banned_user(auth.uid()) then
    raise exception 'Your account is restricted. You can read your chats but not send or post.';
  end if;
  return new;
end $$;
drop trigger if exists ban_messages_t on public.messages;
create trigger ban_messages_t before insert on public.messages for each row execute function public.ban_guard();
drop trigger if exists ban_listings_t on public.listings;
create trigger ban_listings_t before insert or update on public.listings for each row execute function public.ban_guard();
drop trigger if exists ban_rr_t on public.rent_requests;
create trigger ban_rr_t before insert on public.rent_requests for each row execute function public.ban_guard();

-- listings_before: admin restore allowed (bypass)
create or replace function public.listings_before() returns trigger language plpgsql security definer set search_path = public as $$
declare cnt int; active_now boolean;
begin
  if tg_op = 'UPDATE' then
    new.owner_id := old.owner_id;
    new.updated_at := now();
    if old.status = 'removed' and new.status <> 'removed' and auth.uid() is not null and not public.bypass() then
      raise exception 'This listing was removed.';
    end if;
    if new.status = 'removed' and old.status <> 'removed' and
       exists (select 1 from rent_requests where listing_id = new.id and status in ('accepted','on_rent')) then
      raise exception 'This listing has an accepted or ongoing rental. Finish or cancel it first.';
    end if;
    if new.status = 'sold' and old.status <> 'sold' and
       exists (select 1 from rent_requests where listing_id = new.id and status = 'on_rent') then
      raise exception 'This item is currently on rent. Mark it returned first.';
    end if;
  end if;

  new.search_text := lower(coalesce(new.title,'') || ' ' || coalesce(new.brand,'') || ' ' ||
    coalesce(new.description,'') || ' ' || array_to_string(new.occasions,' ') || ' ' ||
    coalesce(new.colour,'') || ' ' || coalesce(new.city,'') || ' ' ||
    coalesce(new.category,'') || ' ' || coalesce(new.style,''));

  active_now := new.status = 'active' and (tg_op = 'INSERT' or old.status <> 'active');
  if active_now then
    new.published_at := now();
    if auth.uid() is not null then
      select count(*) into cnt from listings
        where owner_id = new.owner_id and published_at > now() - interval '1 hour' and id <> new.id;
      if cnt >= 5 then raise exception 'You can publish at most 5 listings per hour. Please try again later.'; end if;
    end if;
  end if;
  if new.status = 'sold' and (tg_op = 'INSERT' or old.status <> 'sold') then new.sold_at := coalesce(new.sold_at, now()); end if;
  return new;
end $$;
create or replace function public.listings_limits() returns trigger language plpgsql security definer set search_path = public as $$
declare p profiles%rowtype; cnt int; lim int; nu jsonb; msg text;
begin
  if auth.uid() is null or public.bypass() or pg_trigger_depth() > 1 then return new; end if;
  if tg_op = 'UPDATE' and old.status::text = 'hidden_review' and new.status::text <> 'hidden_review' then
    raise exception 'This listing is under review. We will let you know soon.';
  end if;
  if new.status::text = 'hidden_review' and (tg_op = 'INSERT' or old.status::text <> 'hidden_review') then
    raise exception 'Not allowed.';
  end if;
  if new.status = 'active' and (tg_op = 'INSERT' or old.status <> 'active') then
    select * into p from profiles where id = new.owner_id;
    if p.listing_restricted then
      raise exception 'You cannot publish new listings right now. We are reviewing your account.';
    end if;
    if p.pro_until is not null and p.pro_until > now() then return new; end if;
    nu := coalesce(setting('new_user_limits'), '{"max_active_listings":3,"days":14}'::jsonb);
    select count(*) into cnt from listings where owner_id = new.owner_id and status in ('active','on_rent') and id <> new.id;
    if not p.is_verified and p.created_at > now() - make_interval(days => coalesce((nu->>'days')::int, 14)) then
      lim := coalesce((nu->>'max_active_listings')::int, 3);
      msg := 'New members can have ' || lim || ' active listings. Get verified to list more.';
    else
      lim := coalesce((setting('normal_listing_limit') #>> '{}')::int, 15);
      msg := 'You can have up to ' || lim || ' active listings. Pause or remove one to add another.';
      if coalesce((setting('pro_plan')->>'enabled')::boolean, false) then msg := msg || ' Veloure Pro has no limit.'; end if;
    end if;
    if cnt >= lim then raise exception '%', msg; end if;
  end if;
  return new;
end $$;
drop trigger if exists listings_limits_t on public.listings;
create trigger listings_limits_t before insert or update on public.listings for each row execute function public.listings_limits();

-- rate limits
create or replace function public.conv_daily() returns trigger language plpgsql security definer set search_path = public as $$
declare cnt int; p profiles%rowtype;
begin
  if auth.uid() is null or public.bypass() or pg_trigger_depth() > 1 then return new; end if;
  select * into p from profiles where id = auth.uid();
  if p.created_at > now() - interval '14 days' then
    select count(*) into cnt from conversations where created_by = auth.uid() and created_at > now() - interval '1 day';
    if cnt >= 10 then raise exception 'New members can start 10 chats a day. Please try again tomorrow.'; end if;
  end if;
  return new;
end $$;
drop trigger if exists conv_daily_t on public.conversations;
create trigger conv_daily_t before insert on public.conversations for each row execute function public.conv_daily();

create or replace function public.rr_daily() returns trigger language plpgsql security definer set search_path = public as $$
declare cnt int; v boolean;
begin
  if auth.uid() is null or public.bypass() then return new; end if;
  select is_verified into v from profiles where id = new.renter_id;
  if not coalesce(v, false) then
    select count(*) into cnt from rent_requests where renter_id = new.renter_id and created_at > now() - interval '1 day';
    if cnt >= 5 then raise exception 'You can send 5 rent requests a day until you are verified. Get verified to send more.'; end if;
  end if;
  return new;
end $$;
drop trigger if exists rr_daily_t on public.rent_requests;
create trigger rr_daily_t before insert on public.rent_requests for each row execute function public.rr_daily();

-- duplicate image (alag account par same photo): admin ke liye flag, auto-ban nahi
create or replace function public.media_dup_check() returns trigger language plpgsql security definer set search_path = public as $$
declare o uuid; dup boolean;
begin
  if new.file_hash is null or new.kind <> 'photo' then return new; end if;
  select owner_id into o from listings where id = new.listing_id;
  select exists (select 1 from listing_media m join listings l on l.id = m.listing_id
                 where m.file_hash = new.file_hash and l.owner_id <> o and m.id <> new.id) into dup;
  if dup and not exists (select 1 from reports where target_type = 'listing' and target_id = new.listing_id
                         and reporter_id = '00000000-0000-4000-8000-000000000001' and reason like 'Duplicate image%') then
    insert into reports(reporter_id, target_type, target_id, reason, details)
    values ('00000000-0000-4000-8000-000000000001', 'listing', new.listing_id, 'Duplicate image (auto)', 'Same photo found on another account.');
  end if;
  return new;
end $$;
drop trigger if exists media_dup_t on public.listing_media;
create trigger media_dup_t after insert on public.listing_media for each row execute function public.media_dup_check();

-- ---------- 7. REVIEWS: dono taraf, 7 din ya dono submit ke baad visible ---
create or replace function public.review_is_visible(p_rent uuid, p_created timestamptz, p_reviewed uuid) returns boolean
language sql stable security definer set search_path = public as $$
  select p_rent is null
      or p_created <= now() - interval '7 days'
      or exists (select 1 from reviews x where x.rent_request_id = p_rent and x.reviewer_id = p_reviewed)
$$;
grant execute on function public.review_is_visible(uuid, timestamptz, uuid) to authenticated;
drop policy if exists reviews_read on public.reviews;
create policy reviews_read on public.reviews for select to authenticated using (
  reviewer_id = auth.uid() or public.is_admin() or public.review_is_visible(rent_request_id, created_at, reviewed_user_id));

create or replace function public.recompute_trust(u uuid) returns void
language plpgsql security definer set search_path = public as $$
declare p profiles%rowtype; fives int;
begin
  select * into p from profiles where id = u;
  if not found then return; end if;
  select count(*) into fives from reviews r where r.reviewed_user_id = u and r.rating = 5
    and public.review_is_visible(r.rent_request_id, r.created_at, r.reviewed_user_id);
  perform set_config('veloure.bypass', '1', true);
  update profiles set
    trust_score = (case when p.is_verified then 30 else 0 end) + 5 * p.completed_rentals + 2 * fives - 20 * p.upheld_reports - 10 * p.no_shows,
    is_trusted = (p.completed_rentals >= 5 and p.rating_avg >= 4.5 and p.upheld_reports = 0)
  where id = u;
end $$;
revoke all on function public.recompute_trust(uuid) from public, anon, authenticated;

create or replace function public.recompute_rating(u uuid) returns void
language plpgsql security definer set search_path = public as $$
begin
  perform set_config('veloure.bypass', '1', true);
  update profiles p set
    rating_count = (select count(*) from reviews r where r.reviewed_user_id = u and public.review_is_visible(r.rent_request_id, r.created_at, r.reviewed_user_id)),
    rating_avg = coalesce((select round(avg(r.rating)::numeric, 2) from reviews r where r.reviewed_user_id = u
                  and public.review_is_visible(r.rent_request_id, r.created_at, r.reviewed_user_id)), 0)
  where p.id = u;
  perform public.recompute_trust(u);
end $$;
revoke all on function public.recompute_rating(uuid) from public, anon, authenticated;

create or replace function public.reviews_before() returns trigger language plpgsql security definer set search_path = public as $$
declare r rent_requests%rowtype;
begin
  if new.rent_request_id is not null then
    select * into r from rent_requests where id = new.rent_request_id;
    new.role := case when r.owner_id = new.reviewer_id then 'owner' else 'renter' end;
  else new.role := 'renter'; end if;
  return new;
end $$;
drop trigger if exists reviews_before_t on public.reviews;
create trigger reviews_before_t before insert on public.reviews for each row execute function public.reviews_before();

create or replace function public.reviews_after() returns trigger language plpgsql security definer set search_path = public as $$
declare both_done boolean := false;
begin
  if new.rent_request_id is not null then
    both_done := exists (select 1 from reviews x where x.rent_request_id = new.rent_request_id and x.reviewer_id = new.reviewed_user_id);
  end if;
  perform public.recompute_rating(new.reviewed_user_id);
  perform public.recompute_rating(new.reviewer_id);
  if new.rent_request_id is null or both_done then
    perform notify(new.reviewed_user_id, 'review', 'reviews', 'New review',
      dname(new.reviewer_id) || ' gave you ' || new.rating || ' stars', jsonb_build_object('user_id', new.reviewed_user_id));
    if both_done then
      perform notify(new.reviewer_id, 'review', 'reviews', 'New review',
        'Your rental reviews are now visible.', jsonb_build_object('user_id', new.reviewer_id));
    end if;
  end if;
  return new;
end $$;

-- rental complete: counts + "Rate your experience" dono ko
create or replace function public.rr_stats() returns trigger language plpgsql security definer set search_path = public as $$
declare t text;
begin
  if new.status = 'returned' and old.status <> 'returned' then
    perform set_config('veloure.bypass', '1', true);
    update profiles set completed_rentals = completed_rentals + 1 where id in (new.renter_id, new.owner_id);
    perform public.recompute_trust(new.renter_id);
    perform public.recompute_trust(new.owner_id);
    select title into t from listings where id = new.listing_id;
    perform notify(new.renter_id, 'rate_experience', 'reviews', 'Rate your experience', coalesce(t, 'Your rental') || ': how did it go?',
      jsonb_build_object('request_id', new.id, 'listing_id', new.listing_id, 'user_id', new.owner_id));
    perform notify(new.owner_id, 'rate_experience', 'reviews', 'Rate your experience', coalesce(t, 'Your rental') || ': how did it go?',
      jsonb_build_object('request_id', new.id, 'listing_id', new.listing_id, 'user_id', new.renter_id));
  end if;
  return new;
end $$;
drop trigger if exists rr_stats_t on public.rent_requests;
create trigger rr_stats_t after update on public.rent_requests for each row execute function public.rr_stats();

-- ---------- 8. REPORTS: auto hide (settings se) + 5 reporters = restrict ----
create or replace function public.reports_after() returns trigger language plpgsql security definer set search_path = public as $$
declare n int; l listings%rowtype; thr int; sys constant uuid := '00000000-0000-4000-8000-000000000001';
begin
  thr := coalesce((setting('report_autohide_threshold') #>> '{}')::int, 3);
  if new.target_type = 'listing' then
    select count(distinct reporter_id) into n from reports where target_type = 'listing' and target_id = new.target_id
      and status <> 'dismissed' and reporter_id <> sys;
    select * into l from listings where id = new.target_id;
    if found and n >= thr and l.status = 'active' then
      perform set_config('veloure.bypass', '1', true);
      update listings set status = 'hidden_review' where id = l.id;
      perform notify(l.owner_id, 'listing_review', 'updates', 'Your listing is under review',
        l.title || ' was hidden while we check the reports.', jsonb_build_object('listing_id', l.id));
      perform notify_admins('report_threshold', 'Listing hidden after reports', l.title, jsonb_build_object('listing_id', l.id));
    end if;
  elsif new.target_type = 'user' then
    select count(distinct reporter_id) into n from reports where target_type = 'user' and target_id = new.target_id
      and status <> 'dismissed' and reporter_id <> sys;
    if n >= 5 then
      perform set_config('veloure.bypass', '1', true);
      update profiles set listing_restricted = true where id = new.target_id and not listing_restricted;
      if found then
        perform notify_admins('report_threshold', 'User restricted after reports', dname(new.target_id), jsonb_build_object('user_id', new.target_id));
      end if;
    end if;
  end if;
  return new;
end $$;

-- ---------- 9. STORAGE (private buckets) ------------------------------
insert into storage.buckets (id, name, public, file_size_limit) values
  ('verification',   'verification',   false, 6291456),
  ('payment-proofs', 'payment-proofs', false, 6291456),
  ('rental-checks',  'rental-checks',  false, 20971520)
on conflict (id) do update set public = false, file_size_limit = excluded.file_size_limit;

create or replace function public.is_request_participant(rid text) returns boolean
language sql stable security definer set search_path = public as $$
  select exists (select 1 from rent_requests r where r.id::text = rid and auth.uid() in (r.renter_id, r.owner_id))
$$;
grant execute on function public.is_request_participant(text) to authenticated;

drop policy if exists v4_ver_ins on storage.objects; drop policy if exists v4_ver_sel on storage.objects; drop policy if exists v4_ver_del on storage.objects;
create policy v4_ver_ins on storage.objects for insert to authenticated
  with check (bucket_id in ('verification','payment-proofs') and (storage.foldername(name))[1] = auth.uid()::text);
create policy v4_ver_sel on storage.objects for select to authenticated
  using (bucket_id in ('verification','payment-proofs') and ((storage.foldername(name))[1] = auth.uid()::text or public.is_admin()));
create policy v4_ver_del on storage.objects for delete to authenticated
  using (bucket_id in ('verification','payment-proofs','rental-checks') and public.is_admin());

drop policy if exists v4_rc_ins on storage.objects; drop policy if exists v4_rc_sel on storage.objects;
create policy v4_rc_ins on storage.objects for insert to authenticated
  with check (bucket_id = 'rental-checks' and public.is_request_participant((storage.foldername(name))[1]));
create policy v4_rc_sel on storage.objects for select to authenticated
  using (bucket_id = 'rental-checks' and (public.is_request_participant((storage.foldername(name))[1]) or public.is_admin()));

-- ---------- 10. SEARCH: banned hide + boost interleave (max 2 ek saath) ----
create or replace function public.search_listing_ids(
  p_q text default null, p_types text[] default null, p_category text default null, p_style text default null,
  p_occasions text[] default null, p_brands text[] default null, p_sizes text[] default null,
  p_colours text[] default null, p_conditions text[] default null, p_cities text[] default null,
  p_min int default null, p_max int default null, p_from date default null, p_to date default null,
  p_sort text default 'newest', p_limit int default 20, p_offset int default 0)
returns table (id uuid, total bigint)
language sql stable security definer set search_path = public, extensions as $$
  with f as (
    select l.id, l.created_at,
      case when p_types = array['sale'] then l.sale_price
           when p_types = array['rent'] then l.rent_price_per_day
           else coalesce(l.rent_price_per_day, l.sale_price) end as price,
      (select count(*) from favorites x where x.listing_id = l.id) as favs,
      exists (select 1 from active_boosts b where b.listing_id = l.id) as boosted
    from listings l
    where l.status in ('active','on_rent')
      and not is_blocked(auth.uid(), l.owner_id)
      and not owner_banned(l.owner_id)
      and (coalesce(p_q,'') = '' or l.search_text like '%' || lower(trim(p_q)) || '%'
           or word_similarity(lower(trim(p_q)), l.search_text) > 0.45)
      and (p_types is null or (('rent' = any(p_types) and l.is_for_rent) or ('sale' = any(p_types) and l.is_for_sale)))
      and (p_category is null or l.category = p_category)
      and (p_style is null or l.style = p_style)
      and (p_occasions is null or l.occasions && p_occasions)
      and (p_brands is null or lower(l.brand) = any (select lower(x) from unnest(p_brands) x))
      and (p_sizes is null or l.size = any(p_sizes))
      and (p_colours is null or lower(l.colour) = any (select lower(x) from unnest(p_colours) x))
      and (p_conditions is null or l.condition = any(p_conditions))
      and (p_cities is null or l.city = any(p_cities))
      and (p_from is null or p_to is null or not exists (
            select 1 from rent_requests r where r.listing_id = l.id and r.status in ('accepted','on_rent')
              and daterange(r.start_date, r.end_date, '[]') && daterange(p_from, p_to, '[]')))
  ), h as (
    select * from f where (p_min is null or f.price >= p_min) and (p_max is null or f.price <= p_max)
  ), g as (
    select h.*, row_number() over (
      partition by (h.boosted and coalesce(p_sort,'newest') in ('newest','saved'))
      order by case when p_sort = 'saved' then h.favs end desc nulls last, h.created_at desc) as rn
    from h
  )
  select g.id, count(*) over () as total from g
  order by
    case when p_sort = 'price_asc'  then g.price end asc nulls last,
    case when p_sort = 'price_desc' then g.price end desc nulls last,
    case when coalesce(p_sort,'newest') in ('newest','saved') then
      case when g.boosted then ((g.rn - 1) / 2) * 3 + ((g.rn - 1) % 2) else (g.rn - 1) * 3 + 2 end end asc nulls last,
    g.created_at desc
  limit greatest(p_limit,1) offset greatest(p_offset,0);
$$;

drop view if exists public.best_sellers cascade;
create view public.best_sellers as
  select l.id,
         (coalesce(f.c,0) * 3 + coalesce(v.c,0) + coalesce(r.c,0) * 5)::int as score
  from public.listings l
  left join (select listing_id, count(*) c from public.favorites where created_at > now() - interval '30 days' group by listing_id) f on f.listing_id = l.id
  left join (select listing_id, count(*) c from public.listing_views where day > current_date - 30 group by listing_id) v on v.listing_id = l.id
  left join (select listing_id, count(*) c from public.rent_requests where status = 'returned' group by listing_id) r on r.listing_id = l.id
  where l.status = 'active' and not public.is_blocked(auth.uid(), l.owner_id) and not public.owner_banned(l.owner_id)
  order by score desc, l.created_at desc
  limit 20;
grant select on public.best_sellers to authenticated;

-- Home: pehle max 4 boosted (har ghante fair rotation), phir real best sellers
create or replace function public.home_best_sellers() returns table (id uuid, boosted boolean)
language sql stable security definer set search_path = public as $$
  with b as (
    select ab.listing_id as lid from active_boosts ab join listings l on l.id = ab.listing_id
    where l.status = 'active' and not is_blocked(auth.uid(), l.owner_id) and not owner_banned(l.owner_id)
    order by md5(ab.listing_id::text || to_char(now(), 'YYYYMMDDHH24')) limit 4),
  s as (select bs.id as lid from best_sellers bs where bs.score > 0 and bs.id not in (select lid from b) limit 16)
  select lid, true from b union all select lid, false from s;
$$;
grant execute on function public.home_best_sellers() to authenticated;

-- ---------- 11. USER RPCs --------------------------------------------
create or replace function public.pay_amount(p_purpose text, p_plan text, out amount int, out days int)
language plpgsql stable security definer set search_path = public as $$
declare plan jsonb;
begin
  if p_purpose = 'boost' then
    select x into plan from jsonb_array_elements(setting('boost_plans')) x where x->>'id' = p_plan limit 1;
    if plan is null then raise exception 'Please choose a plan.'; end if;
    amount := (plan->>'price')::int; days := (plan->>'days')::int;
  elsif p_purpose = 'verification' then
    if not coalesce((setting('verification_fee')->>'enabled')::boolean, false) then raise exception 'Verification is free right now.'; end if;
    amount := (setting('verification_fee')->>'price')::int; days := null;
  elsif p_purpose = 'pro' then
    if not coalesce((setting('pro_plan')->>'enabled')::boolean, false) then raise exception 'This plan is not available.'; end if;
    amount := (setting('pro_plan')->>'price_monthly')::int; days := 30;
  else raise exception 'Unknown purchase.'; end if;
end $$;

create or replace function public.submit_manual_payment(p_purpose text, p_ref uuid, p_plan text, p_method text, p_tid text, p_shot text)
returns uuid language plpgsql security definer set search_path = public as $$
declare me uuid := auth.uid(); a int; d int; pid uuid; l listings%rowtype; t text := btrim(coalesce(p_tid,''));
begin
  if me is null then raise exception 'Please log in.'; end if;
  if is_banned_user(me) then raise exception 'Your account is restricted.'; end if;
  if p_method not in ('easypaisa','jazzcash') then raise exception 'Choose Easypaisa or JazzCash.'; end if;
  if t !~ '^[A-Za-z0-9-]{6,40}$' then raise exception 'Enter a valid Transaction ID (6 to 40 letters or numbers).'; end if;
  if p_shot is null or split_part(p_shot, '/', 1) <> me::text then raise exception 'Please upload your payment screenshot.'; end if;
  if (select count(*) from manual_payments where user_id = me and status = 'pending') >= 5 then
    raise exception 'You already have 5 payments waiting. Please wait for approval.'; end if;
  select amount, days into a, d from pay_amount(p_purpose, p_plan);
  if p_purpose = 'boost' then
    select * into l from listings where id = p_ref and owner_id = me;
    if not found or l.status not in ('active','on_rent') then raise exception 'Only your active listings can be boosted.'; end if;
    if exists (select 1 from manual_payments where user_id = me and purpose = 'boost' and ref_id = p_ref and status = 'pending') then
      raise exception 'This listing already has a boost waiting for approval.'; end if;
  elsif p_purpose = 'verification' then
    if exists (select 1 from profiles where id = me and is_verified) then raise exception 'You are already verified.'; end if;
  end if;
  begin
    insert into manual_payments(user_id, purpose, ref_id, plan_id, plan_days, amount, method, tid, screenshot_path)
    values (me, p_purpose, case when p_purpose = 'boost' then p_ref end, p_plan, d, a, p_method, t, p_shot) returning id into pid;
  exception when unique_violation then
    raise exception 'This Transaction ID was already used. Please check it and try again.';
  end;
  perform notify_admins('payment_pending', 'New payment to review', p_purpose || ' - Rs ' || a, jsonb_build_object('payment_id', pid));
  return pid;
end $$;
grant execute on function public.submit_manual_payment(text,uuid,text,text,text,text) to authenticated;

create or replace function public.submit_verification(p_front text, p_back text, p_selfie text, p_payment uuid default null)
returns uuid language plpgsql security definer set search_path = public as $$
declare me uuid := auth.uid(); rid uuid; fee boolean;
begin
  if me is null then raise exception 'Please log in.'; end if;
  if is_banned_user(me) then raise exception 'Your account is restricted.'; end if;
  if exists (select 1 from profiles where id = me and is_verified) then raise exception 'You are already verified.'; end if;
  if exists (select 1 from verification_requests where user_id = me and status = 'pending') then
    raise exception 'You already have a request waiting for review.'; end if;
  if (select count(*) from verification_requests where user_id = me and status = 'rejected' and created_at > now() - interval '7 days') >= 3 then
    raise exception 'You can try up to 3 times a week. Please try again later.'; end if;
  if coalesce(split_part(p_front,'/',1),'') <> me::text or coalesce(split_part(p_back,'/',1),'') <> me::text
     or coalesce(split_part(p_selfie,'/',1),'') <> me::text then
    raise exception 'Please add all 3 photos.'; end if;
  fee := coalesce((setting('verification_fee')->>'enabled')::boolean, false);
  if fee then
    if p_payment is null or not exists (select 1 from manual_payments where id = p_payment and user_id = me
        and purpose = 'verification' and status in ('pending','approved'))
       or exists (select 1 from verification_requests where payment_id = p_payment) then
      raise exception 'Please pay the verification fee first.'; end if;
  end if;
  insert into verification_requests(user_id, cnic_front_path, cnic_back_path, selfie_path, payment_id)
  values (me, p_front, p_back, p_selfie, case when fee then p_payment end) returning id into rid;
  perform notify_admins('verification_pending', 'New verification to review', dname(me), jsonb_build_object('request_id', rid));
  return rid;
end $$;
grant execute on function public.submit_verification(text,text,text,uuid) to authenticated;

create or replace function public.claim_free_boost(p_listing uuid) returns void
language plpgsql security definer set search_path = public as $$
declare me uuid := auth.uid(); p profiles%rowtype; l listings%rowtype;
begin
  select * into p from profiles where id = me;
  if not coalesce((setting('pro_plan')->>'enabled')::boolean, false) or p.pro_until is null or p.pro_until <= now() then
    raise exception 'Free boosts are for Veloure Pro members.'; end if;
  if p.pro_free_boost_at is not null and p.pro_free_boost_at >= date_trunc('month', now()) then
    raise exception 'You already used your free boost this month.'; end if;
  select * into l from listings where id = p_listing and owner_id = me and status = 'active';
  if not found then raise exception 'Only your active listings can be boosted.'; end if;
  perform set_config('veloure.bypass', '1', true);
  insert into boosts(listing_id, owner_id, starts_at, ends_at)
  values (p_listing, me, greatest(now(), coalesce((select max(ends_at) from boosts where listing_id = p_listing and status = 'active'), now())),
          greatest(now(), coalesce((select max(ends_at) from boosts where listing_id = p_listing and status = 'active'), now())) + interval '3 days');
  update profiles set pro_free_boost_at = now() where id = me;
end $$;
grant execute on function public.claim_free_boost(uuid) to authenticated;

create or replace function public.listing_stats(p_listing uuid) returns jsonb
language plpgsql stable security definer set search_path = public as $$
declare l listings%rowtype;
begin
  select * into l from listings where id = p_listing and owner_id = auth.uid();
  if not found then raise exception 'Not allowed.'; end if;
  if not is_pro(auth.uid()) then raise exception 'Stats are for Veloure Pro members.'; end if;
  return jsonb_build_object('views', l.views_count,
    'favourites', (select count(*) from favorites where listing_id = p_listing),
    'chats', (select count(*) from conversations where listing_id = p_listing));
end $$;
grant execute on function public.listing_stats(uuid) to authenticated;

-- pickup address: sirf owner, ya accepted request ke baad renter
create or replace function public.get_pickup_address(p_listing uuid) returns text
language sql stable security definer set search_path = public as $$
  select lp.pickup_address from listing_private lp join listings l on l.id = lp.listing_id
  where lp.listing_id = p_listing and (
    l.owner_id = auth.uid()
    or exists (select 1 from rent_requests r where r.listing_id = p_listing and r.renter_id = auth.uid()
               and r.status in ('accepted','on_rent','returned')))
$$;
grant execute on function public.get_pickup_address(uuid) to authenticated;

-- before/after photos
create or replace function public.add_rental_check(p_request uuid, p_type text, p_photos text[]) returns uuid
language plpgsql security definer set search_path = public as $$
declare r rent_requests%rowtype; cid uuid; x text;
begin
  select * into r from rent_requests where id = p_request and auth.uid() in (renter_id, owner_id);
  if not found then raise exception 'Not allowed.'; end if;
  if p_type = 'before' and r.status not in ('accepted','on_rent') then raise exception 'Before photos can be added once the request is accepted.'; end if;
  if p_type = 'after' and r.status not in ('on_rent','returned') then raise exception 'After photos can be added once the item is on rent.'; end if;
  if p_type not in ('before','after') then raise exception 'Not allowed.'; end if;
  if coalesce(array_length(p_photos, 1), 0) not between 1 and 8 then raise exception 'Add 1 to 8 photos.'; end if;
  foreach x in array p_photos loop
    if split_part(x, '/', 1) <> p_request::text then raise exception 'Not allowed.'; end if;
  end loop;
  insert into rental_checks(rent_request_id, type, photos, added_by) values (p_request, p_type, p_photos, auth.uid()) returning id into cid;
  perform notify(case when auth.uid() = r.owner_id then r.renter_id else r.owner_id end, 'rental_photos', 'requests',
    'Condition photos added', dname(auth.uid()) || ' added ' || p_type || ' photos.', jsonb_build_object('request_id', p_request, 'listing_id', r.listing_id));
  return cid;
end $$;
grant execute on function public.add_rental_check(uuid, text, text[]) to authenticated;

-- disputes
create or replace function public.report_problem(p_request uuid, p_reason text, p_desc text, p_media text[]) returns uuid
language plpgsql security definer set search_path = public as $$
declare me uuid := auth.uid(); r rent_requests%rowtype; did uuid; other uuid; x text;
begin
  if me is null then raise exception 'Please log in.'; end if;
  if p_reason not in ('Item not as described','Item not returned','Damaged item','No-show / no handover','Payment problem','Other') then
    raise exception 'Please choose a reason.'; end if;
  select * into r from rent_requests where id = p_request and me in (renter_id, owner_id);
  if not found then raise exception 'Not allowed.'; end if;
  if r.status not in ('accepted','on_rent','returned') then raise exception 'You can report a problem once a request is accepted.'; end if;
  if r.status = 'returned' and r.updated_at < now() - interval '7 days' then raise exception 'Problems can be reported up to 7 days after return.'; end if;
  if coalesce(array_length(p_media, 1), 0) > 6 then raise exception 'You can add up to 6 photos or 1 video.'; end if;
  if p_media is not null then
    foreach x in array p_media loop
      if split_part(x, '/', 1) <> p_request::text then raise exception 'Not allowed.'; end if;
    end loop;
  end if;
  if (select count(*) from disputes where reporter_id = me and status = 'open') >= 3 then
    raise exception 'You already have 3 open reports. Please wait for them to be reviewed.'; end if;
  if exists (select 1 from disputes where rent_request_id = p_request and reporter_id = me and status = 'open') then
    raise exception 'You already reported this rental.'; end if;
  other := case when me = r.owner_id then r.renter_id else r.owner_id end;
  insert into disputes(rent_request_id, reporter_id, against_id, reason, description, media)
  values (p_request, me, other, p_reason, nullif(btrim(p_desc), ''), coalesce(p_media, '{}')) returning id into did;
  perform notify(other, 'dispute_opened', 'requests', 'A problem was reported',
    dname(me) || ' reported: ' || p_reason || '. You have 48 hours to reply.', jsonb_build_object('dispute_id', did, 'request_id', p_request));
  perform notify_admins('dispute_pending', 'New dispute', p_reason, jsonb_build_object('dispute_id', did));
  return did;
end $$;
grant execute on function public.report_problem(uuid, text, text, text[]) to authenticated;

create or replace function public.dispute_reply(p_id uuid, p_text text, p_media text[]) returns void
language plpgsql security definer set search_path = public as $$
declare d disputes%rowtype; x text;
begin
  select * into d from disputes where id = p_id and against_id = auth.uid();
  if not found then raise exception 'Not allowed.'; end if;
  if d.status <> 'open' then raise exception 'This report is already closed.'; end if;
  if d.created_at < now() - interval '48 hours' then raise exception 'The 48 hour reply time has passed.'; end if;
  if d.replied_at is not null then raise exception 'You already replied.'; end if;
  if p_media is not null then
    foreach x in array p_media loop
      if split_part(x, '/', 1) <> d.rent_request_id::text then raise exception 'Not allowed.'; end if;
    end loop;
  end if;
  update disputes set reply_text = nullif(btrim(p_text), ''), reply_media = coalesce(p_media, '{}'), replied_at = now() where id = p_id;
  perform notify(d.reporter_id, 'dispute_reply', 'requests', 'The other person replied', 'Your report has a new reply.', jsonb_build_object('dispute_id', p_id));
  perform notify_admins('dispute_reply', 'Dispute reply added', d.reason, jsonb_build_object('dispute_id', p_id));
end $$;
grant execute on function public.dispute_reply(uuid, text, text[]) to authenticated;

-- "My requests": verification + payments + disputes + reports ek list me
create or replace function public.my_submissions() returns jsonb
language sql stable security definer set search_path = public as $$
  select coalesce(jsonb_agg(x order by (x->>'created_at') desc), '[]'::jsonb) from (
    select jsonb_build_object('kind','verification','id',v.id,'status',v.status,'note',v.reject_reason,'created_at',v.created_at) x
      from verification_requests v where v.user_id = auth.uid()
    union all
    select jsonb_build_object('kind', 'payment_' || p.purpose, 'id', p.id, 'status', p.status, 'note', p.reject_reason,
      'amount', p.amount, 'ref_id', p.ref_id, 'created_at', p.created_at) from manual_payments p where p.user_id = auth.uid()
    union all
    select jsonb_build_object('kind','dispute','id',d.id,'status',d.status,'note',d.resolution_note,'reason',d.reason,
      'against_me', d.against_id = auth.uid(), 'created_at', d.created_at) from disputes d where auth.uid() in (d.reporter_id, d.against_id)
    union all
    select jsonb_build_object('kind','report','id',r.id,'status',r.status,'note',r.note,'reason',r.reason,'created_at',r.created_at)
      from reports r where r.reporter_id = auth.uid()
  ) q
$$;
grant execute on function public.my_submissions() to authenticated;

-- "What to do next" card ke liye ek call
create or replace function public.next_action() returns jsonb
language plpgsql stable security definer set search_path = public as $$
declare me uuid := auth.uid(); n int; due int; rv int; p profiles%rowtype; lc int;
begin
  select count(*) into n from rent_requests where owner_id = me and status = 'pending';
  if n > 0 then return jsonb_build_object('kind','requests','count',n); end if;
  select count(*) into due from rent_requests where (renter_id = me or owner_id = me) and status = 'on_rent' and end_date <= current_date + 1;
  if due > 0 then return jsonb_build_object('kind','due','count',due); end if;
  select count(*) into rv from rent_requests r where r.status = 'returned' and me in (r.renter_id, r.owner_id)
    and r.updated_at > now() - interval '30 days'
    and not exists (select 1 from reviews x where x.rent_request_id = r.id and x.reviewer_id = me);
  if rv > 0 then return jsonb_build_object('kind','review','count',rv); end if;
  select * into p from profiles where id = me;
  if not p.is_verified and not exists (select 1 from verification_requests where user_id = me and status = 'pending') then
    return jsonb_build_object('kind','verify'); end if;
  select count(*) into lc from listings where owner_id = me and status <> 'removed';
  if lc = 0 then return jsonb_build_object('kind','list'); end if;
  return jsonb_build_object('kind','none');
end $$;
grant execute on function public.next_action() to authenticated;

-- daily: reminders + review recompute + purge (Storage API se files admin client hatata hai)
create or replace function public.run_daily_v4() returns void
language plpgsql security definer set search_path = public as $$
declare r record;
begin
  update boosts set status = 'expired' where status = 'active' and ends_at < now();
  for r in select id from profiles where pro_until between now() + interval '2 days' and now() + interval '3 days' loop
    if not exists (select 1 from notifications where user_id = r.id and type = 'pro_reminder' and created_at > now() - interval '5 days') then
      perform notify(r.id, 'pro_reminder', 'updates', 'Veloure Pro ends soon', 'Your Pro plan ends in 3 days. Renew to keep your benefits.', '{}'::jsonb);
    end if;
  end loop;
  for r in select distinct reviewed_user_id u from reviews where created_at between now() - interval '9 days' and now() - interval '7 days' loop
    perform recompute_rating(r.u);
  end loop;
  -- storage SQL se delete try (naye Supabase me block ho sakta hai; tab admin app Storage API se karta hai)
  begin
    delete from storage.objects where bucket_id = 'verification' and name in (
      select unnest(array[cnic_front_path, cnic_back_path, selfie_path]) from verification_requests
      where purge_at < now() and purged_at is null);
    update verification_requests set cnic_front_path = null, cnic_back_path = null, selfie_path = null, purged_at = now()
      where purge_at < now() and purged_at is null;
  exception when others then null; end;
  begin
    delete from storage.objects where bucket_id = 'rental-checks' and name in (
      select unnest(photos) from rental_checks where created_at < now() - interval '90 days');
    delete from rental_checks where created_at < now() - interval '90 days';
  exception when others then null; end;
end $$;
revoke all on function public.run_daily_v4() from public, anon, authenticated;

do $$
begin
  create extension if not exists pg_cron;
  perform cron.schedule('veloure-hourly-boosts', '0 * * * *', $c$update public.boosts set status = 'expired' where status = 'active' and ends_at < now()$c$);
  perform cron.schedule('veloure-daily-v4', '10 4 * * *', 'select public.run_daily_v4()');
exception when others then
  raise notice 'pg_cron skip (Database > Extensions me pg_cron ON karke ye block dobara chalao): %', sqlerrm;
end $$;

-- ---------- 12. ADMIN RPCs (sab me is_admin check + audit log) --------
create or replace function public.admin_guard() returns void language plpgsql stable security definer set search_path = public as $$
begin if not is_admin() then raise exception 'Not allowed.'; end if; end $$;
revoke all on function public.admin_guard() from public, anon, authenticated;

create or replace function public.admin_set_setting(p_key text, p_value jsonb) returns void
language plpgsql security definer set search_path = public as $$
begin
  perform admin_guard();
  if p_key not in (select key from app_settings) then raise exception 'Unknown setting.'; end if;
  update app_settings set value = p_value, updated_at = now(), updated_by = auth.uid() where key = p_key;
  perform audit('setting_changed', 'setting', p_key, left(p_value::text, 200));
end $$;
grant execute on function public.admin_set_setting(text, jsonb) to authenticated;

create or replace function public.admin_dashboard() returns jsonb
language plpgsql stable security definer set search_path = public as $$
begin
  perform admin_guard();
  return jsonb_build_object(
    'verifications', (select count(*) from verification_requests where status = 'pending'),
    'payments', (select count(*) from manual_payments where status = 'pending'),
    'disputes', (select count(*) from disputes where status = 'open'),
    'reports', (select count(*) from reports where status = 'open' and reporter_id <> '00000000-0000-4000-8000-000000000001'),
    'auto_flags', (select count(*) from reports where status = 'open' and reporter_id = '00000000-0000-4000-8000-000000000001'),
    'hidden_listings', (select count(*) from listings where status::text = 'hidden_review'),
    'users', (select count(*) from profiles),
    'active_boosts', (select count(*) from active_boosts),
    'approved_today', (select count(*) from manual_payments where status = 'approved' and decided_at > date_trunc('day', now())),
    'purge_due', (select count(*) from verification_requests where purge_at < now() and purged_at is null));
end $$;
grant execute on function public.admin_dashboard() to authenticated;

-- verification
create or replace function public.admin_review_verification(p_id uuid, p_approve boolean, p_reason text default null) returns void
language plpgsql security definer set search_path = public as $$
declare v verification_requests%rowtype;
begin
  perform admin_guard();
  select * into v from verification_requests where id = p_id for update;
  if not found or v.status <> 'pending' then raise exception 'Already decided.'; end if;
  if v.user_id = auth.uid() then raise exception 'You cannot review your own request.'; end if;
  if not p_approve and coalesce(btrim(p_reason), '') = '' then raise exception 'Please add a reason.'; end if;
  update verification_requests set status = case when p_approve then 'approved' else 'rejected' end,
    reject_reason = case when p_approve then null else btrim(p_reason) end,
    decided_at = now(), decided_by = auth.uid(), purge_at = now() + interval '30 days' where id = p_id;
  if p_approve then
    perform set_config('veloure.bypass', '1', true);
    update profiles set is_verified = true, verified_at = now(), id_verified = true where id = v.user_id;
    perform recompute_trust(v.user_id);
    perform notify(v.user_id, 'verification', 'updates', 'You are verified', 'Your Verified badge is now on your profile.', jsonb_build_object('user_id', v.user_id));
  else
    perform notify(v.user_id, 'verification', 'updates', 'Verification not approved', btrim(p_reason), '{}'::jsonb);
  end if;
  perform audit(case when p_approve then 'verification_approved' else 'verification_rejected' end, 'verification', p_id::text, p_reason);
end $$;
grant execute on function public.admin_review_verification(uuid, boolean, text) to authenticated;

create or replace function public.admin_revoke_verification(p_user uuid, p_reason text) returns void
language plpgsql security definer set search_path = public as $$
begin
  perform admin_guard();
  perform set_config('veloure.bypass', '1', true);
  update profiles set is_verified = false, verified_at = null, id_verified = false where id = p_user;
  perform recompute_trust(p_user);
  perform audit('verification_revoked', 'user', p_user::text, p_reason);
end $$;
grant execute on function public.admin_revoke_verification(uuid, text) to authenticated;

-- payments (boost / verification fee / pro)
create or replace function public.admin_review_payment(p_id uuid, p_approve boolean, p_reason text default null) returns void
language plpgsql security definer set search_path = public as $$
declare m manual_payments%rowtype; s timestamptz; l listings%rowtype;
begin
  perform admin_guard();
  select * into m from manual_payments where id = p_id for update;
  if not found or m.status <> 'pending' then raise exception 'Already decided.'; end if;
  if not p_approve and coalesce(btrim(p_reason), '') = '' then raise exception 'Please add a reason.'; end if;
  update manual_payments set status = case when p_approve then 'approved' else 'rejected' end,
    reject_reason = case when p_approve then null else btrim(p_reason) end, decided_at = now(), decided_by = auth.uid() where id = p_id;
  if p_approve then
    perform set_config('veloure.bypass', '1', true);
    if m.purpose = 'boost' then
      select * into l from listings where id = m.ref_id;
      if not found or l.status not in ('active','on_rent') then raise exception 'That listing is no longer active.'; end if;
      select greatest(now(), coalesce(max(ends_at), now())) into s from boosts where listing_id = m.ref_id and status = 'active';
      insert into boosts(listing_id, owner_id, payment_id, starts_at, ends_at)
        values (m.ref_id, m.user_id, m.id, s, s + make_interval(days => m.plan_days));
      perform notify(m.user_id, 'boost', 'updates', 'Your listing is Featured', l.title || ' is boosted for ' || m.plan_days || ' days.', jsonb_build_object('listing_id', m.ref_id));
    elsif m.purpose = 'pro' then
      update profiles set pro_until = greatest(now(), coalesce(pro_until, now())) + interval '30 days' where id = m.user_id;
      perform notify(m.user_id, 'pro', 'updates', 'Veloure Pro is active', 'Thank you! Your Pro plan is on for 30 days.', '{}'::jsonb);
    else
      perform notify(m.user_id, 'payment', 'updates', 'Payment received', 'Now upload your documents to finish verification.', '{}'::jsonb);
    end if;
  else
    perform notify(m.user_id, 'payment', 'updates', 'Payment not approved', btrim(p_reason), '{}'::jsonb);
  end if;
  perform audit(case when p_approve then 'payment_approved' else 'payment_rejected' end, 'payment', p_id::text, m.purpose || ' Rs ' || m.amount);
end $$;
grant execute on function public.admin_review_payment(uuid, boolean, text) to authenticated;

-- reports
create or replace function public.admin_resolve_report(p_id uuid, p_uphold boolean, p_note text default null) returns void
language plpgsql security definer set search_path = public as $$
declare r reports%rowtype; o uuid; n int;
begin
  perform admin_guard();
  select * into r from reports where id = p_id for update;
  if not found or r.status <> 'open' then raise exception 'Already decided.'; end if;
  update reports set status = case when p_uphold then 'upheld' else 'dismissed' end, resolved_by = auth.uid(), resolved_at = now(), note = p_note where id = p_id;
  if p_uphold then
    o := case when r.target_type = 'user' then r.target_id else (select owner_id from listings where id = r.target_id) end;
    if o is not null then
      perform set_config('veloure.bypass', '1', true);
      update profiles set upheld_reports = upheld_reports + 1 where id = o;
      perform recompute_trust(o);
    end if;
  elsif r.target_type = 'listing' then
    select count(*) into n from reports where target_type = 'listing' and target_id = r.target_id and status = 'open';
    if n = 0 then
      perform set_config('veloure.bypass', '1', true);
      update listings set status = 'active' where id = r.target_id and status::text = 'hidden_review';
    end if;
  end if;
  perform audit(case when p_uphold then 'report_upheld' else 'report_dismissed' end, r.target_type, r.target_id::text, p_note);
end $$;
grant execute on function public.admin_resolve_report(uuid, boolean, text) to authenticated;

-- disputes
create or replace function public.admin_resolve_dispute(p_id uuid, p_uphold boolean, p_note text) returns void
language plpgsql security definer set search_path = public as $$
declare d disputes%rowtype;
begin
  perform admin_guard();
  select * into d from disputes where id = p_id for update;
  if not found or d.status <> 'open' then raise exception 'Already decided.'; end if;
  if coalesce(btrim(p_note), '') = '' then raise exception 'Please add a note.'; end if;
  update disputes set status = case when p_uphold then 'resolved' else 'dismissed' end, resolution_note = btrim(p_note), decided_at = now(), decided_by = auth.uid() where id = p_id;
  if p_uphold then
    perform set_config('veloure.bypass', '1', true);
    update profiles set upheld_reports = upheld_reports + 1,
      no_shows = no_shows + case when d.reason like 'No-show%' then 1 else 0 end where id = d.against_id;
    perform recompute_trust(d.against_id);
  end if;
  perform notify(d.reporter_id, 'dispute_closed', 'requests', 'Your report was reviewed', btrim(p_note), jsonb_build_object('dispute_id', p_id));
  perform notify(d.against_id, 'dispute_closed', 'requests', 'A report about you was reviewed', btrim(p_note), jsonb_build_object('dispute_id', p_id));
  perform audit(case when p_uphold then 'dispute_upheld' else 'dispute_dismissed' end, 'dispute', p_id::text, p_note);
end $$;
grant execute on function public.admin_resolve_dispute(uuid, boolean, text) to authenticated;

-- users
create or replace function public.admin_set_ban(p_user uuid, p_ban boolean, p_reason text default null) returns void
language plpgsql security definer set search_path = public as $$
begin
  perform admin_guard();
  if p_user = auth.uid() then raise exception 'You cannot ban yourself.'; end if;
  if exists (select 1 from profiles where id = p_user and role = 'admin') then raise exception 'Remove admin role first.'; end if;
  if p_ban and coalesce(btrim(p_reason), '') = '' then raise exception 'Please add a reason.'; end if;
  perform set_config('veloure.bypass', '1', true);
  update profiles set is_banned = p_ban, banned_reason = case when p_ban then btrim(p_reason) end where id = p_user;
  perform audit(case when p_ban then 'user_banned' else 'user_unbanned' end, 'user', p_user::text, p_reason);
end $$;
grant execute on function public.admin_set_ban(uuid, boolean, text) to authenticated;

create or replace function public.admin_set_restricted(p_user uuid, p_on boolean) returns void
language plpgsql security definer set search_path = public as $$
begin
  perform admin_guard();
  perform set_config('veloure.bypass', '1', true);
  update profiles set listing_restricted = p_on where id = p_user;
  perform audit(case when p_on then 'user_restricted' else 'user_unrestricted' end, 'user', p_user::text);
end $$;
grant execute on function public.admin_set_restricted(uuid, boolean) to authenticated;

create or replace function public.admin_list_users(p_q text default null, p_limit int default 30, p_offset int default 0)
returns table (id uuid, username text, full_name text, avatar_url text, city text, is_verified boolean, is_banned boolean,
  listing_restricted boolean, trust_score int, upheld_reports int, completed_rentals int, role text, created_at timestamptz)
language plpgsql stable security definer set search_path = public as $$
begin
  perform admin_guard();
  return query select p.id, p.username, p.full_name, p.avatar_url, p.city, p.is_verified, p.is_banned, p.listing_restricted,
    p.trust_score, p.upheld_reports, p.completed_rentals, p.role, p.created_at
  from profiles p
  where p.id <> '00000000-0000-4000-8000-000000000001'
    and (coalesce(p_q,'') = '' or p.username ilike '%' || p_q || '%' or p.full_name ilike '%' || p_q || '%')
  order by p.created_at desc limit least(p_limit, 100) offset greatest(p_offset, 0);
end $$;
grant execute on function public.admin_list_users(text, int, int) to authenticated;

-- listings
create or replace function public.admin_set_listing_status(p_id uuid, p_status text, p_note text default null) returns void
language plpgsql security definer set search_path = public as $$
begin
  perform admin_guard();
  if p_status not in ('active','paused','removed','hidden_review') then raise exception 'Bad status.'; end if;
  perform set_config('veloure.bypass', '1', true);
  update listings set status = p_status::listing_status where id = p_id;
  perform audit('listing_' || p_status, 'listing', p_id::text, p_note);
end $$;
grant execute on function public.admin_set_listing_status(uuid, text, text) to authenticated;

-- purge (app Storage API se files hatata hai, phir ye DB paths saaf karta hai)
create or replace function public.admin_due_purge() returns jsonb
language plpgsql stable security definer set search_path = public as $$
begin
  perform admin_guard();
  return coalesce((select jsonb_agg(jsonb_build_object('id', id, 'paths', to_jsonb(array_remove(array[cnic_front_path, cnic_back_path, selfie_path], null))))
    from verification_requests where purge_at < now() and purged_at is null), '[]'::jsonb);
end $$;
grant execute on function public.admin_due_purge() to authenticated;

create or replace function public.admin_mark_purged(p_id uuid) returns void
language plpgsql security definer set search_path = public as $$
begin
  perform admin_guard();
  update verification_requests set cnic_front_path = null, cnic_back_path = null, selfie_path = null, purged_at = now()
    where id = p_id and purge_at < now() and purged_at is null;
  perform audit('docs_purged', 'verification', p_id::text);
end $$;
grant execute on function public.admin_mark_purged(uuid) to authenticated;

-- ---------- FIRST ADMIN (apna email badal kar alag se chalao) ----------
-- update public.profiles set role='admin', is_super_admin=true
--   where id = (select id from auth.users where email = 'YOUR_EMAIL');
-- (SQL editor postgres role se chalta hai, isliye trigger/guard rok nahi lagata.)
