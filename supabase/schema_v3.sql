-- =====================================================================
-- VELOURE  schema v3  (poora naya backend; bag/cart/payments NAHI hain)
-- Supabase > SQL Editor mein poora paste karke RUN karo.
-- WARNING: ye purani tables (listings, profiles, favorites, bag_items,
-- conversations, messages) DROP karke naye banata hai. Purana test data
-- chala jayega (abhi sirf test data hai). Auth users bache rehte hain.
-- =====================================================================

create extension if not exists btree_gist;
create schema if not exists extensions;
create extension if not exists pg_trgm with schema extensions;

-- ---------- 0. RESET ------------------------------------------------
do $$
declare t record;
begin
  -- auth.users par purane triggers hata do (naya trigger neeche banta hai)
  for t in select tgname from pg_trigger
           where tgrelid = 'auth.users'::regclass and not tgisinternal loop
    execute format('drop trigger %I on auth.users', t.tgname);
  end loop;
end $$;

drop view  if exists public.best_sellers cascade;
drop table if exists public.bag_items, public.device_tokens, public.blocks, public.reports,
  public.reviews, public.notifications, public.rent_requests, public.messages,
  public.conversation_prefs, public.conversations, public.favorites,
  public.listing_views, public.listing_media, public.listings,
  public.profile_private, public.profiles cascade;
drop type if exists public.listing_status cascade;
drop type if exists public.rent_status cascade;

-- public schema ke saare purane functions hata do (extension wale chhod kar)
do $$
declare r record;
begin
  for r in
    select p.oid::regprocedure as f
    from pg_proc p join pg_namespace n on n.oid = p.pronamespace
    where n.nspname = 'public' and p.prokind = 'f'
      and not exists (select 1 from pg_depend d where d.objid = p.oid and d.deptype = 'e')
  loop
    execute 'drop function if exists ' || r.f || ' cascade';
  end loop;
end $$;

-- ---------- 1. TYPES ------------------------------------------------
create type public.listing_status as enum ('draft','active','paused','on_rent','sold','removed');
create type public.rent_status    as enum ('pending','accepted','declined','cancelled','on_rent','returned');

-- ---------- 2. TABLES -----------------------------------------------
create table public.profiles (
  id             uuid primary key references auth.users(id) on delete cascade,
  username       text not null unique check (username ~ '^[a-z0-9_]{3,20}$'),
  full_name      text,
  avatar_url     text,
  bio            text,
  city           text,
  phone_verified boolean not null default false,
  email_verified boolean not null default false,
  id_verified    boolean not null default false,
  rating_avg     numeric(3,2) not null default 0,
  rating_count   int not null default 0,
  setup_done     boolean not null default false,
  notif_prefs    jsonb not null default '{}'::jsonb,
  created_at     timestamptz not null default now()
);

-- phone number sirf owner ko dikhta hai
create table public.profile_private (
  id    uuid primary key references public.profiles(id) on delete cascade,
  phone text
);

create table public.listings (
  id                 uuid primary key default gen_random_uuid(),
  owner_id           uuid not null,
  title              text not null default '',
  description        text,
  category           text check (category in ('women','men','kids','accessories','footwear')),
  style              text check (style in ('eastern','western','fusion')),
  occasions          text[] not null default '{}',
  brand              text,
  brand_type         text not null default 'named' check (brand_type in ('named','local_no_name','custom_made')),
  size               text,
  colour             text,
  condition          text check (condition in ('new_with_tags','like_new','good','fair')),
  city               text,
  is_for_rent        boolean not null default false,
  is_for_sale        boolean not null default false,
  rent_price_per_day int,
  rent_deposit       int,
  rent_min_days      int not null default 1 check (rent_min_days >= 1),
  delivery           text check (delivery in ('pickup','courier','both')),
  sale_price         int,
  original_price     int,
  status             public.listing_status not null default 'draft',
  views_count        int not null default 0,
  sold_to            uuid references public.profiles(id) on delete set null,
  sold_at            timestamptz,
  published_at       timestamptz,
  search_text        text not null default '',
  created_at         timestamptz not null default now(),
  updated_at         timestamptz not null default now(),
  constraint listings_owner_id_fkey foreign key (owner_id) references public.profiles(id) on delete cascade,
  constraint listings_publish_ok check (
    status = 'draft' or (
      (is_for_rent or is_for_sale)
      and (not is_for_rent or coalesce(rent_price_per_day,0) > 0)
      and (not is_for_sale or coalesce(sale_price,0) > 0)
    )
  )
);
create index listings_owner_idx   on public.listings(owner_id, status);
create index listings_status_idx  on public.listings(status, created_at desc);
create index listings_search_idx  on public.listings using gin (search_text extensions.gin_trgm_ops);

create table public.listing_media (
  id           uuid primary key default gen_random_uuid(),
  listing_id   uuid not null references public.listings(id) on delete cascade,
  kind         text not null check (kind in ('photo','video')),
  storage_path text not null,
  thumb_path   text,
  position     int not null default 0,
  created_at   timestamptz not null default now()
);
create index listing_media_idx on public.listing_media(listing_id, position);

create table public.listing_views (
  listing_id uuid not null references public.listings(id) on delete cascade,
  user_id    uuid not null references public.profiles(id) on delete cascade,
  day        date not null default current_date,
  primary key (listing_id, user_id, day)
);

create table public.favorites (
  user_id    uuid not null references public.profiles(id) on delete cascade,
  listing_id uuid not null references public.listings(id) on delete cascade,
  created_at timestamptz not null default now(),
  primary key (user_id, listing_id)
);

create table public.conversations (
  id                   uuid primary key default gen_random_uuid(),
  listing_id           uuid references public.listings(id) on delete set null,
  user_a               uuid not null,
  user_b               uuid not null,
  created_by           uuid,
  last_message_at      timestamptz not null default now(),
  last_message_preview text,
  last_message_kind    text,
  created_at           timestamptz not null default now(),
  constraint conversations_user_a_fkey foreign key (user_a) references public.profiles(id) on delete cascade,
  constraint conversations_user_b_fkey foreign key (user_b) references public.profiles(id) on delete cascade,
  check (user_a <> user_b)
);
create unique index conversations_unique_idx on public.conversations (
  coalesce(listing_id, '00000000-0000-0000-0000-000000000000'::uuid),
  least(user_a, user_b), greatest(user_a, user_b));
create index conversations_a_idx on public.conversations(user_a, last_message_at desc);
create index conversations_b_idx on public.conversations(user_b, last_message_at desc);

create table public.conversation_prefs (
  conversation_id uuid not null references public.conversations(id) on delete cascade,
  user_id         uuid not null references public.profiles(id) on delete cascade,
  muted           boolean not null default false,
  marked_unread   boolean not null default false,
  hidden_at       timestamptz,
  primary key (conversation_id, user_id)
);

create table public.messages (
  id              uuid primary key default gen_random_uuid(),
  conversation_id uuid not null references public.conversations(id) on delete cascade,
  sender_id       uuid not null references public.profiles(id) on delete cascade,
  kind            text not null default 'text' check (kind in ('text','image','video','system','rent_request','call_log')),
  body            text,
  media_path      text,
  thumb_path      text,
  meta            jsonb not null default '{}'::jsonb,
  read_at         timestamptz,
  created_at      timestamptz not null default now()
);
create index messages_conv_idx on public.messages(conversation_id, created_at desc);

create table public.rent_requests (
  id            uuid primary key default gen_random_uuid(),
  listing_id    uuid not null references public.listings(id) on delete cascade,
  renter_id     uuid not null references public.profiles(id) on delete cascade,
  owner_id      uuid not null references public.profiles(id) on delete cascade,
  start_date    date not null,
  end_date      date not null,
  status        public.rent_status not null default 'pending',
  note          text,
  cancel_reason text,
  created_at    timestamptz not null default now(),
  updated_at    timestamptz not null default now(),
  check (end_date >= start_date),
  constraint rent_no_overlap exclude using gist (
    listing_id with =,
    daterange(start_date, end_date, '[]') with &&
  ) where (status in ('accepted','on_rent'))
);
create index rent_requests_owner_idx  on public.rent_requests(owner_id, status);
create index rent_requests_renter_idx on public.rent_requests(renter_id, status);
create unique index rent_one_pending_idx on public.rent_requests(listing_id, renter_id) where status = 'pending';

create table public.notifications (
  id         uuid primary key default gen_random_uuid(),
  user_id    uuid not null references public.profiles(id) on delete cascade,
  type       text not null,
  title      text not null,
  body       text,
  data       jsonb not null default '{}'::jsonb,
  read_at    timestamptz,
  created_at timestamptz not null default now()
);
create index notifications_user_idx on public.notifications(user_id, created_at desc);

create table public.reviews (
  id               uuid primary key default gen_random_uuid(),
  rent_request_id  uuid references public.rent_requests(id) on delete set null,
  listing_id       uuid references public.listings(id) on delete set null,
  reviewer_id      uuid not null references public.profiles(id) on delete cascade,
  reviewed_user_id uuid not null references public.profiles(id) on delete cascade,
  rating           int not null check (rating between 1 and 5),
  comment          text,
  created_at       timestamptz not null default now(),
  check (reviewer_id <> reviewed_user_id)
);
create unique index reviews_rent_uidx on public.reviews(reviewer_id, rent_request_id) where rent_request_id is not null;
create unique index reviews_sale_uidx on public.reviews(reviewer_id, listing_id) where rent_request_id is null;

create table public.reports (
  id          uuid primary key default gen_random_uuid(),
  reporter_id uuid not null references public.profiles(id) on delete cascade,
  target_type text not null check (target_type in ('listing','user','message')),
  target_id   uuid not null,
  reason      text not null,
  details     text,
  created_at  timestamptz not null default now()
);

create table public.blocks (
  blocker_id uuid not null references public.profiles(id) on delete cascade,
  blocked_id uuid not null references public.profiles(id) on delete cascade,
  created_at timestamptz not null default now(),
  primary key (blocker_id, blocked_id),
  check (blocker_id <> blocked_id)
);

create table public.device_tokens (
  user_id    uuid not null references public.profiles(id) on delete cascade,
  token      text not null,
  platform   text,
  updated_at timestamptz not null default now(),
  primary key (user_id, token)
);

-- ---------- 3. HELPERS ----------------------------------------------
create function public.touch_updated_at() returns trigger language plpgsql as $$
begin new.updated_at := now(); return new; end $$;

create function public.is_blocked(a uuid, b uuid) returns boolean
language sql stable security definer set search_path = public as $$
  select exists (select 1 from blocks
                 where (blocker_id = a and blocked_id = b) or (blocker_id = b and blocked_id = a));
$$;

create function public.notify(p_user uuid, p_type text, p_category text,
                              p_title text, p_body text, p_data jsonb default '{}'::jsonb)
returns void language plpgsql security definer set search_path = public as $$
declare prefs jsonb; ok boolean;
begin
  select notif_prefs into prefs from profiles where id = p_user;
  if not found then return; end if;
  ok := coalesce((prefs ->> p_category)::boolean, true);
  if not ok then return; end if;
  insert into notifications(user_id, type, title, body, data)
  values (p_user, p_type, p_title, p_body, coalesce(p_data, '{}'::jsonb));
end $$;
revoke all on function public.notify(uuid,text,text,text,text,jsonb) from public, anon, authenticated;

create function public.dname(p uuid) returns text
language sql stable security definer set search_path = public as $$
  select coalesce(nullif(full_name,''), username) from profiles where id = p;
$$;

-- ---------- 4. NEW USER -> PROFILE ----------------------------------
create function public.handle_new_user() returns trigger
language plpgsql security definer set search_path = public as $$
declare
  sys_id constant uuid := '00000000-0000-4000-8000-000000000001';
  meta  jsonb := coalesce(new.raw_user_meta_data, '{}'::jsonb);
  base  text; uname text; n int := 0; conv uuid;
begin
  base := lower(regexp_replace(coalesce(nullif(meta->>'username',''), split_part(coalesce(new.email,''),'@',1), ''), '[^a-zA-Z0-9_]', '', 'g'));
  if length(base) < 3 then base := base || 'user'; end if;
  base := left(base, 16);
  uname := base;
  while exists (select 1 from profiles where username = uname) loop
    n := n + 1; uname := base || n::text;
  end loop;

  insert into profiles(id, username, full_name, avatar_url, email_verified)
  values (new.id, uname,
          coalesce(nullif(meta->>'full_name',''), nullif(meta->>'name','')),
          coalesce(nullif(meta->>'avatar_url',''), nullif(meta->>'picture','')),
          new.email_confirmed_at is not null)
  on conflict (id) do nothing;

  if new.id <> sys_id then
    perform notify(new.id, 'welcome', 'updates', 'Welcome to Veloure',
      'List a piece you no longer wear, or find something for your next occasion.', '{}'::jsonb);
    if exists (select 1 from profiles where id = sys_id) then
      insert into conversations(listing_id, user_a, user_b, created_by)
      values (null, sys_id, new.id, sys_id) returning id into conv;
      insert into messages(conversation_id, sender_id, kind, body) values
        (conv, sys_id, 'text', 'Welcome to Veloure! Rent or buy from real people near you, or list your own pieces.'),
        (conv, sys_id, 'text', E'3 safety tips:\n1. Meet in a public place.\n2. Check the item before you pay.\n3. Never send money in advance to someone you do not know.\n\nVeloure does not handle payments. You pay each other directly.');
    end if;
  end if;
  return new;
end $$;

create trigger on_auth_user_created after insert on auth.users
for each row execute function public.handle_new_user();

create function public.sync_email_verified() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  update profiles set email_verified = (new.email_confirmed_at is not null) where id = new.id;
  return new;
end $$;
create trigger on_auth_user_confirmed after update of email_confirmed_at on auth.users
for each row execute function public.sync_email_verified();

-- Veloure system account (welcome chat). Fail ho to koi masla nahi.
do $$
begin
  insert into auth.users (id, aud, role, email)
  values ('00000000-0000-4000-8000-000000000001','authenticated','authenticated','veloure@system.invalid')
  on conflict (id) do nothing;
  insert into public.profiles (id, username, full_name, id_verified, setup_done)
  values ('00000000-0000-4000-8000-000000000001', 'veloure', 'Veloure', true, true)
  on conflict (id) do update set username = 'veloure', full_name = 'Veloure', id_verified = true, setup_done = true;
exception when others then
  raise notice 'System user skip: %', sqlerrm;
end $$;

-- ---------- 5. PROFILE / LISTING GUARDS -----------------------------
create function public.profiles_guard() returns trigger language plpgsql security definer set search_path = public as $$
begin
  if pg_trigger_depth() = 1 and auth.uid() is not null then
    new.id_verified    := old.id_verified;
    new.phone_verified := old.phone_verified;
    new.email_verified := old.email_verified;
    new.rating_avg     := old.rating_avg;
    new.rating_count   := old.rating_count;
    new.id             := old.id;
  end if;
  return new;
end $$;
create trigger profiles_guard_t before update on public.profiles
for each row execute function public.profiles_guard();

create function public.listings_before() returns trigger language plpgsql security definer set search_path = public as $$
declare cnt int; active_now boolean;
begin
  if tg_op = 'UPDATE' then
    new.owner_id := old.owner_id;
    new.updated_at := now();
    if old.status = 'removed' and new.status <> 'removed' and auth.uid() is not null then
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
create trigger listings_before_t before insert or update on public.listings
for each row execute function public.listings_before();

create function public.listings_after() returns trigger language plpgsql security definer set search_path = public as $$
declare r record; cheaper boolean;
begin
  -- price drop
  if new.status = 'active' and old.status = 'active' then
    cheaper := (new.rent_price_per_day is not null and old.rent_price_per_day is not null and new.rent_price_per_day < old.rent_price_per_day)
            or (new.sale_price is not null and old.sale_price is not null and new.sale_price < old.sale_price);
    if cheaper then
      for r in select user_id from favorites where listing_id = new.id and user_id <> new.owner_id loop
        perform notify(r.user_id, 'price_drop', 'favourites', 'Price dropped',
          new.title || ' is now cheaper.', jsonb_build_object('listing_id', new.id));
      end loop;
    end if;
  end if;
  if new.status = 'sold' and old.status <> 'sold' then
    for r in select user_id from favorites where listing_id = new.id and user_id <> new.owner_id loop
      perform notify(r.user_id, 'saved_sold', 'favourites', 'An item you saved was sold',
        new.title, jsonb_build_object('listing_id', new.id));
    end loop;
    for r in select id, renter_id, status from rent_requests where listing_id = new.id and status in ('pending','accepted') loop
      update rent_requests set status = case when r.status = 'pending' then 'declined' else 'cancelled' end::rent_status,
             cancel_reason = 'Listing sold' where id = r.id;
    end loop;
  end if;
  if new.status = 'removed' and old.status <> 'removed' then
    for r in select id from rent_requests where listing_id = new.id and status = 'pending' loop
      update rent_requests set status = 'declined', cancel_reason = 'Listing removed' where id = r.id;
    end loop;
  end if;
  return new;
end $$;
create trigger listings_after_t after update on public.listings
for each row execute function public.listings_after();

-- media limits: 8 photos + 1 video
create function public.media_limits() returns trigger language plpgsql security definer set search_path = public as $$
declare c int;
begin
  select count(*) into c from listing_media where listing_id = new.listing_id and kind = new.kind;
  if new.kind = 'photo' and c >= 8 then raise exception 'Maximum 8 photos per listing.'; end if;
  if new.kind = 'video' and c >= 1 then raise exception 'Only 1 video per listing.'; end if;
  return new;
end $$;
create trigger media_limits_t before insert on public.listing_media
for each row execute function public.media_limits();

-- ---------- 6. FAVOURITES -> notification ---------------------------
create function public.favorites_after() returns trigger language plpgsql security definer set search_path = public as $$
declare l listings%rowtype; c int; nid uuid;
begin
  select * into l from listings where id = new.listing_id;
  if not found or l.owner_id = new.user_id then return new; end if;
  select count(*) into c from favorites where listing_id = new.listing_id and created_at > now() - interval '1 hour';
  select id into nid from notifications
    where user_id = l.owner_id and type = 'favourited' and data->>'listing_id' = new.listing_id::text
      and created_at > now() - interval '1 hour' limit 1;
  if nid is not null then
    update notifications set body = c || ' people saved your listing', read_at = null where id = nid;
  else
    perform notify(l.owner_id, 'favourited', 'favourites', 'Someone saved your listing',
      case when c > 1 then c || ' people saved ' else 'Saved: ' end || l.title,
      jsonb_build_object('listing_id', l.id));
  end if;
  return new;
end $$;
create trigger favorites_after_t after insert on public.favorites
for each row execute function public.favorites_after();

-- ---------- 7. CONVERSATIONS & MESSAGES -----------------------------
create function public.conv_before() returns trigger language plpgsql security definer set search_path = public as $$
declare cnt int;
begin
  if auth.uid() is not null then
    if is_blocked(new.user_a, new.user_b) then raise exception 'You cannot message this user.'; end if;
    select count(*) into cnt from conversations where created_by = auth.uid() and created_at > now() - interval '1 hour';
    if cnt >= 10 then raise exception 'Too many new conversations. Please try again later.'; end if;
  end if;
  return new;
end $$;
create trigger conv_before_t before insert on public.conversations
for each row execute function public.conv_before();

create function public.get_or_create_conversation(p_listing uuid, p_a uuid, p_b uuid) returns uuid
language plpgsql security definer set search_path = public as $$
declare cid uuid;
begin
  select id into cid from conversations
   where coalesce(listing_id,'00000000-0000-0000-0000-000000000000'::uuid) = coalesce(p_listing,'00000000-0000-0000-0000-000000000000'::uuid)
     and least(user_a,user_b) = least(p_a,p_b) and greatest(user_a,user_b) = greatest(p_a,p_b);
  if cid is null then
    insert into conversations(listing_id, user_a, user_b, created_by) values (p_listing, p_a, p_b, auth.uid())
    returning id into cid;
  end if;
  return cid;
end $$;
revoke all on function public.get_or_create_conversation(uuid,uuid,uuid) from public, anon, authenticated;

create function public.start_conversation(p_listing uuid, p_other uuid) returns uuid
language plpgsql security definer set search_path = public as $$
declare me uuid := auth.uid(); o uuid := p_other;
begin
  if me is null then raise exception 'Please log in.'; end if;
  if p_listing is not null then
    select owner_id into o from listings where id = p_listing;
    if o is null then raise exception 'This listing is no longer available.'; end if;
  end if;
  if o is null or o = me then raise exception 'You cannot message yourself.'; end if;
  return get_or_create_conversation(p_listing, me, o);
end $$;
grant execute on function public.start_conversation(uuid,uuid) to authenticated;

create function public.messages_before() returns trigger language plpgsql security definer set search_path = public as $$
declare c conversations%rowtype;
begin
  select * into c from conversations where id = new.conversation_id;
  -- depth 1 = seedha client insert; nested (rent request / welcome triggers) allowed
  if auth.uid() is not null and pg_trigger_depth() = 1 then
    if new.sender_id <> auth.uid() then raise exception 'Not allowed.'; end if;
    if new.kind not in ('text','image','video') then raise exception 'Not allowed.'; end if;
    if is_blocked(c.user_a, c.user_b) then raise exception 'You cannot message this user.'; end if;
  end if;
  return new;
end $$;
create trigger messages_before_t before insert on public.messages
for each row execute function public.messages_before();

create function public.messages_after() returns trigger language plpgsql security definer set search_path = public as $$
declare c conversations%rowtype; rcpt uuid; is_muted boolean; prev text;
  sys_id constant uuid := '00000000-0000-4000-8000-000000000001';
begin
  select * into c from conversations where id = new.conversation_id;
  prev := case new.kind
    when 'image' then 'Photo' when 'video' then 'Video' when 'rent_request' then 'Rent request'
    when 'call_log' then 'Call' else left(coalesce(new.body,''), 80) end;
  update conversations set last_message_at = new.created_at, last_message_preview = prev,
         last_message_kind = new.kind where id = c.id;
  update conversation_prefs set marked_unread = false where conversation_id = c.id and user_id = new.sender_id;
  rcpt := case when c.user_a = new.sender_id then c.user_b else c.user_a end;
  if new.kind in ('text','image','video') and new.sender_id <> sys_id then
    select coalesce(cp.muted,false) into is_muted from conversation_prefs cp where cp.conversation_id = c.id and cp.user_id = rcpt;
    if not coalesce(is_muted,false) and not is_blocked(c.user_a, c.user_b) then
      perform notify(rcpt, 'message', 'messages', dname(new.sender_id), prev,
        jsonb_build_object('conversation_id', c.id));
    end if;
  end if;
  return new;
end $$;
create trigger messages_after_t after insert on public.messages
for each row execute function public.messages_after();

create function public.mark_conversation_read(p_conv uuid) returns void
language plpgsql security definer set search_path = public as $$
begin
  if not exists (select 1 from conversations where id = p_conv and auth.uid() in (user_a,user_b)) then return; end if;
  update messages set read_at = now() where conversation_id = p_conv and sender_id <> auth.uid() and read_at is null;
  update conversation_prefs set marked_unread = false where conversation_id = p_conv and user_id = auth.uid();
end $$;
grant execute on function public.mark_conversation_read(uuid) to authenticated;

-- action: mute | unmute | hide | mark_unread
create function public.set_conversation_pref(p_conv uuid, p_action text) returns void
language plpgsql security definer set search_path = public as $$
begin
  if not exists (select 1 from conversations where id = p_conv and auth.uid() in (user_a,user_b)) then
    raise exception 'Not allowed.'; end if;
  insert into conversation_prefs(conversation_id, user_id) values (p_conv, auth.uid()) on conflict do nothing;
  if p_action = 'mute' then update conversation_prefs set muted = true where conversation_id = p_conv and user_id = auth.uid();
  elsif p_action = 'unmute' then update conversation_prefs set muted = false where conversation_id = p_conv and user_id = auth.uid();
  elsif p_action = 'hide' then update conversation_prefs set hidden_at = now() where conversation_id = p_conv and user_id = auth.uid();
  elsif p_action = 'mark_unread' then update conversation_prefs set marked_unread = true where conversation_id = p_conv and user_id = auth.uid();
  end if;
end $$;
grant execute on function public.set_conversation_pref(uuid,text) to authenticated;

create function public.my_conversations() returns table (
  id uuid, listing_id uuid, listing_title text, listing_thumb text,
  other_id uuid, other_name text, other_username text, other_avatar text,
  last_message_at timestamptz, last_message_preview text, last_message_kind text,
  unread_count bigint, muted boolean, marked_unread boolean,
  i_am_owner boolean, has_pending_request boolean, is_system boolean)
language sql stable security definer set search_path = public as $$
  select c.id, c.listing_id, l.title,
    (select m.storage_path from listing_media m where m.listing_id = l.id and m.kind='photo' order by m.position limit 1),
    o.id, coalesce(nullif(o.full_name,''), o.username), o.username, o.avatar_url,
    c.last_message_at, c.last_message_preview, c.last_message_kind,
    (select count(*) from messages x where x.conversation_id = c.id and x.sender_id <> auth.uid() and x.read_at is null),
    coalesce(p.muted,false), coalesce(p.marked_unread,false),
    (l.owner_id = auth.uid()),
    exists (select 1 from rent_requests r where r.listing_id = c.listing_id and r.owner_id = auth.uid()
            and r.status = 'pending' and r.renter_id = o.id),
    (o.id = '00000000-0000-4000-8000-000000000001'::uuid)
  from conversations c
  join profiles o on o.id = case when c.user_a = auth.uid() then c.user_b else c.user_a end
  left join listings l on l.id = c.listing_id
  left join conversation_prefs p on p.conversation_id = c.id and p.user_id = auth.uid()
  where auth.uid() in (c.user_a, c.user_b)
    and (p.hidden_at is null or c.last_message_at > p.hidden_at)
    and not is_blocked(c.user_a, c.user_b)
  order by c.last_message_at desc;
$$;
grant execute on function public.my_conversations() to authenticated;

-- ---------- 8. RENT REQUESTS (state machine) ------------------------
create function public.rr_before_insert() returns trigger language plpgsql security definer set search_path = public as $$
declare l listings%rowtype;
begin
  select * into l from listings where id = new.listing_id;
  if not found or not l.is_for_rent or l.status not in ('active','on_rent') then
    raise exception 'This listing is not available for rent.'; end if;
  new.owner_id := l.owner_id;
  if new.renter_id = new.owner_id then raise exception 'You cannot rent your own listing.'; end if;
  if is_blocked(new.renter_id, new.owner_id) then raise exception 'You cannot request this listing.'; end if;
  if new.start_date < current_date or new.end_date < new.start_date then raise exception 'Please pick valid dates.'; end if;
  if (new.end_date - new.start_date + 1) < l.rent_min_days then
    raise exception 'Minimum rental is % day(s).', l.rent_min_days; end if;
  if exists (select 1 from rent_requests r where r.listing_id = new.listing_id and r.status in ('accepted','on_rent')
             and daterange(r.start_date, r.end_date, '[]') && daterange(new.start_date, new.end_date, '[]')) then
    raise exception 'These dates are already booked.'; end if;
  new.status := 'pending';
  return new;
end $$;
create trigger rr_before_insert_t before insert on public.rent_requests
for each row execute function public.rr_before_insert();

create function public.rr_before_update() returns trigger language plpgsql security definer set search_path = public as $$
declare uid uuid := auth.uid();
begin
  new.updated_at := now();
  if uid is null then return new; end if;
  if new.listing_id <> old.listing_id or new.renter_id <> old.renter_id or new.owner_id <> old.owner_id
     or new.start_date <> old.start_date or new.end_date <> old.end_date then
    raise exception 'Request details cannot be changed.'; end if;
  if new.status = old.status then return new; end if;
  if uid = old.owner_id and old.status = 'pending' and new.status in ('accepted','declined') then null;
  elsif uid = old.owner_id and old.status = 'accepted' and new.status in ('on_rent','cancelled') then null;
  elsif uid = old.owner_id and old.status = 'on_rent' and new.status = 'returned' then null;
  elsif uid = old.renter_id and old.status in ('pending','accepted') and new.status = 'cancelled' then null;
  else raise exception 'This change is not allowed.'; end if;
  return new;
end $$;
create trigger rr_before_update_t before update on public.rent_requests
for each row execute function public.rr_before_update();

create function public.rr_after_insert() returns trigger language plpgsql security definer set search_path = public as $$
declare cid uuid; l listings%rowtype;
begin
  select * into l from listings where id = new.listing_id;
  cid := get_or_create_conversation(new.listing_id, new.renter_id, new.owner_id);
  insert into messages(conversation_id, sender_id, kind, body, meta)
  values (cid, new.renter_id, 'rent_request', 'Rent request',
          jsonb_build_object('request_id', new.id, 'listing_id', new.listing_id));
  perform notify(new.owner_id, 'rent_request', 'requests', 'New rental request',
    dname(new.renter_id) || ' wants ' || l.title || ' (' || to_char(new.start_date,'DD Mon') || ' - ' || to_char(new.end_date,'DD Mon') || ')',
    jsonb_build_object('request_id', new.id, 'listing_id', new.listing_id, 'conversation_id', cid));
  return new;
end $$;
create trigger rr_after_insert_t after insert on public.rent_requests
for each row execute function public.rr_after_insert();

create function public.rr_after_update() returns trigger language plpgsql security definer set search_path = public as $$
declare cid uuid; l listings%rowtype; actor uuid := coalesce(auth.uid(), new.owner_id);
        other uuid; txt text; r record;
begin
  if new.status = old.status then return new; end if;
  select * into l from listings where id = new.listing_id;
  cid := get_or_create_conversation(new.listing_id, new.renter_id, new.owner_id);
  other := case when actor = new.owner_id then new.renter_id else new.owner_id end;
  txt := case new.status
    when 'accepted'  then 'Request accepted. These dates are now booked.'
    when 'declined'  then 'Request declined.'
    when 'cancelled' then 'Request cancelled.' || coalesce(' Reason: ' || nullif(new.cancel_reason,''), '')
    when 'on_rent'   then 'Marked as handed over.'
    when 'returned'  then 'Marked as returned. Please leave a review.'
    else null end;
  if txt is not null then
    insert into messages(conversation_id, sender_id, kind, body, meta)
    values (cid, actor, 'system', txt, jsonb_build_object('request_id', new.id));
    perform notify(other, 'request_' || new.status, 'requests',
      'Rental request ' || new.status::text, l.title || ': ' || txt,
      jsonb_build_object('request_id', new.id, 'listing_id', new.listing_id, 'conversation_id', cid));
  end if;
  if new.status = 'accepted' then
    for r in select id from rent_requests where listing_id = new.listing_id and id <> new.id and status = 'pending'
             and daterange(start_date, end_date, '[]') && daterange(new.start_date, new.end_date, '[]') loop
      update rent_requests set status = 'declined', cancel_reason = 'Dates booked by someone else' where id = r.id;
    end loop;
  end if;
  if new.status = 'on_rent' then
    update listings set status = 'on_rent' where id = new.listing_id and status = 'active';
  elsif old.status = 'on_rent' and new.status in ('returned','cancelled') then
    update listings set status = 'active' where id = new.listing_id and status = 'on_rent'
      and not exists (select 1 from rent_requests x where x.listing_id = new.listing_id and x.status = 'on_rent' and x.id <> new.id);
  end if;
  return new;
end $$;
create trigger rr_after_update_t after update on public.rent_requests
for each row execute function public.rr_after_update();

-- ---------- 9. REVIEWS / REPORTS ------------------------------------
create function public.can_review(p_reviewer uuid, p_reviewed uuid, p_request uuid, p_listing uuid) returns boolean
language sql stable security definer set search_path = public as $$
  select case
    when p_request is not null then exists (
      select 1 from rent_requests r where r.id = p_request and r.status = 'returned'
        and ((r.renter_id = p_reviewer and r.owner_id = p_reviewed) or (r.owner_id = p_reviewer and r.renter_id = p_reviewed)))
    else exists (select 1 from listings l where l.id = p_listing and l.status = 'sold'
                 and l.sold_to = p_reviewer and l.owner_id = p_reviewed)
  end;
$$;

create function public.reviews_after() returns trigger language plpgsql security definer set search_path = public as $$
begin
  update profiles p set
    rating_count = (select count(*) from reviews where reviewed_user_id = new.reviewed_user_id),
    rating_avg   = (select round(avg(rating)::numeric, 2) from reviews where reviewed_user_id = new.reviewed_user_id)
  where p.id = new.reviewed_user_id;
  perform notify(new.reviewed_user_id, 'review', 'reviews', 'New review',
    dname(new.reviewer_id) || ' gave you ' || new.rating || ' stars',
    jsonb_build_object('user_id', new.reviewed_user_id));
  return new;
end $$;
create trigger reviews_after_t after insert on public.reviews
for each row execute function public.reviews_after();

create function public.reports_after() returns trigger language plpgsql security definer set search_path = public as $$
declare n int; l listings%rowtype;
begin
  if new.target_type = 'listing' then
    select count(distinct reporter_id) into n from reports where target_type = 'listing' and target_id = new.target_id;
    if n >= 3 then
      update listings set status = 'paused' where id = new.target_id and status in ('active');
      select * into l from listings where id = new.target_id;
      if found then
        perform notify(l.owner_id, 'listing_paused', 'updates', 'Your listing was paused',
          l.title || ' was paused after reports. We will review it.', jsonb_build_object('listing_id', l.id));
      end if;
    end if;
  end if;
  return new;
end $$;
create trigger reports_after_t after insert on public.reports
for each row execute function public.reports_after();

-- ---------- 10. RPCs ------------------------------------------------
create function public.resolve_login(identifier text) returns text
language sql stable security definer set search_path = public, auth as $$
  select u.email::text from auth.users u join public.profiles p on p.id = u.id
  where p.username = lower(trim(identifier)) limit 1;
$$;
grant execute on function public.resolve_login(text) to anon, authenticated;

create function public.username_available(u text) returns boolean
language sql stable security definer set search_path = public as $$
  select not exists (select 1 from profiles where username = lower(trim(u)));
$$;
grant execute on function public.username_available(text) to anon, authenticated;

create function public.increment_view(p_listing uuid) returns void
language plpgsql security definer set search_path = public as $$
declare ins int;
begin
  if auth.uid() is null then return; end if;
  if exists (select 1 from listings where id = p_listing and owner_id = auth.uid()) then return; end if;
  insert into listing_views(listing_id, user_id) values (p_listing, auth.uid()) on conflict do nothing;
  get diagnostics ins = row_count;
  if ins > 0 then update listings set views_count = views_count + 1 where id = p_listing; end if;
end $$;
grant execute on function public.increment_view(uuid) to authenticated;

create function public.counts_for_profile(p_user uuid default null) returns table (
  active bigint, on_rent bigint, drafts bigint, sold bigint, paused bigint, pending_requests bigint)
language sql stable security definer set search_path = public as $$
  with u as (select coalesce(p_user, auth.uid()) as id)
  select
    (select count(*) from listings, u where owner_id = u.id and status = 'active'),
    (select count(*) from listings, u where owner_id = u.id and status = 'on_rent'),
    (select count(*) from listings, u where owner_id = u.id and status = 'draft'),
    (select count(*) from listings, u where owner_id = u.id and status = 'sold'),
    (select count(*) from listings, u where owner_id = u.id and status = 'paused'),
    (select count(*) from rent_requests, u where owner_id = u.id and status = 'pending');
$$;
grant execute on function public.counts_for_profile(uuid) to authenticated;

create function public.mark_sold(p_listing uuid, p_buyer uuid default null) returns void
language plpgsql security definer set search_path = public as $$
declare l listings%rowtype;
begin
  select * into l from listings where id = p_listing;
  if not found or l.owner_id <> auth.uid() then raise exception 'Not allowed.'; end if;
  if not l.is_for_sale then raise exception 'This listing is not for sale.'; end if;
  update listings set status = 'sold', sold_to = p_buyer where id = p_listing;
  if p_buyer is not null then
    perform notify(p_buyer, 'bought', 'reviews', 'Purchase confirmed',
      dname(l.owner_id) || ' marked ' || l.title || ' as sold to you. You can leave a review.',
      jsonb_build_object('listing_id', l.id, 'user_id', l.owner_id));
  end if;
end $$;
grant execute on function public.mark_sold(uuid, uuid) to authenticated;

-- relist / duplicate: nayi copy (media rows wahi files use karte hain)
create function public.duplicate_listing(p_listing uuid, p_status text default 'draft') returns uuid
language plpgsql security definer set search_path = public as $$
declare l listings%rowtype; nid uuid;
begin
  select * into l from listings where id = p_listing;
  if not found or l.owner_id <> auth.uid() then raise exception 'Not allowed.'; end if;
  insert into listings(owner_id, title, description, category, style, occasions, brand, brand_type, size, colour,
      condition, city, is_for_rent, is_for_sale, rent_price_per_day, rent_deposit, rent_min_days, delivery,
      sale_price, original_price, status)
  values (l.owner_id, l.title, l.description, l.category, l.style, l.occasions, l.brand, l.brand_type, l.size, l.colour,
      l.condition, l.city, l.is_for_rent, l.is_for_sale, l.rent_price_per_day, l.rent_deposit, l.rent_min_days, l.delivery,
      l.sale_price, l.original_price, 'draft')
  returning id into nid;
  insert into listing_media(listing_id, kind, storage_path, thumb_path, position)
    select nid, kind, storage_path, thumb_path, position from listing_media where listing_id = p_listing;
  if p_status = 'active' then update listings set status = 'active' where id = nid; end if;
  return nid;
end $$;
grant execute on function public.duplicate_listing(uuid, text) to authenticated;

create function public.delete_my_account() returns void
language plpgsql security definer set search_path = public, auth as $$
begin
  if auth.uid() is null then raise exception 'Please log in.'; end if;
  if exists (select 1 from rent_requests where (renter_id = auth.uid() or owner_id = auth.uid()) and status in ('accepted','on_rent')) then
    raise exception 'You have an accepted or ongoing rental. Finish it before deleting your account.'; end if;
  delete from auth.users where id = auth.uid();
end $$;
grant execute on function public.delete_my_account() to authenticated;

-- calendar ke liye: kaun si dates booked hain (sab ko dikhti hain, renter ka naam nahi)
create function public.booked_ranges(p_listing uuid) returns table (start_date date, end_date date)
language sql stable security definer set search_path = public as $$
  select r.start_date, r.end_date from rent_requests r
  where r.listing_id = p_listing and r.status in ('accepted','on_rent') and r.end_date >= current_date;
$$;
grant execute on function public.booked_ranges(uuid) to authenticated;

-- search: sirf id + total wapas (client baad mein details laata hai)
create function public.search_listing_ids(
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
      (select count(*) from favorites x where x.listing_id = l.id) as favs
    from listings l
    where l.status in ('active','on_rent')
      and not is_blocked(auth.uid(), l.owner_id)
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
  )
  select f.id, count(*) over () as total from f
  where (p_min is null or f.price >= p_min) and (p_max is null or f.price <= p_max)
  order by
    case when p_sort = 'price_asc'  then f.price end asc nulls last,
    case when p_sort = 'price_desc' then f.price end desc nulls last,
    case when p_sort = 'saved'      then f.favs  end desc nulls last,
    f.created_at desc
  limit greatest(p_limit,1) offset greatest(p_offset,0);
$$;
grant execute on function public.search_listing_ids(text,text[],text,text,text[],text[],text[],text[],text[],text[],int,int,date,date,text,int,int) to authenticated;

create function public.popular_search_terms() returns table (term text)
language sql stable security definer set search_path = public as $$
  select t from (
    select lower(brand) t from listings where status in ('active','on_rent') and brand_type = 'named' and coalesce(brand,'') <> ''
    union all
    select lower(o) from listings, unnest(occasions) o where status in ('active','on_rent')
    union all
    select lower(category) from listings where status in ('active','on_rent') and category is not null
  ) x group by t order by count(*) desc, t limit 8;
$$;
grant execute on function public.popular_search_terms() to authenticated;

-- Browse-by-category tiles: har tile ke liye sabse zyada saved listing ki cover photo
create function public.category_tiles() returns table (tile text, storage_path text)
language sql stable security definer set search_path = public as $$
  with t(tile) as (values ('wedding'),('western'),('everyday'),('accessories'))
  select t.tile, (
    select (select m.storage_path from listing_media m where m.listing_id = l.id and m.kind='photo' order by m.position limit 1)
    from listings l
    where l.status in ('active','on_rent')
      and case t.tile
        when 'wedding'     then l.occasions && array['wedding','nikkah','mehndi','barat','walima','engagement']
        when 'western'     then l.style = 'western'
        when 'everyday'    then l.occasions && array['casual','formal','party']
        else l.category in ('accessories','footwear') end
    order by (select count(*) from favorites f where f.listing_id = l.id) desc, l.created_at desc
    limit 1)
  from t;
$$;
grant execute on function public.category_tiles() to authenticated;

-- best sellers: pichle 30 din ke (saves*3 + views)
create view public.best_sellers as
  select l.id,
         (coalesce(f.c,0) * 3 + coalesce(v.c,0))::int as score
  from public.listings l
  left join (select listing_id, count(*) c from public.favorites
             where created_at > now() - interval '30 days' group by listing_id) f on f.listing_id = l.id
  left join (select listing_id, count(*) c from public.listing_views
             where day > current_date - 30 group by listing_id) v on v.listing_id = l.id
  where l.status = 'active' and not public.is_blocked(auth.uid(), l.owner_id)
  order by score desc, l.created_at desc
  limit 20;

-- ---------- 11. REMINDERS (pg_cron se roz chalao) -------------------
create function public.run_scheduled_notifications() returns void
language plpgsql security definer set search_path = public as $$
declare r record;
begin
  for r in select rr.*, l.title from rent_requests rr join listings l on l.id = rr.listing_id
           where rr.status = 'accepted' and rr.start_date = current_date + 1 loop
    if not exists (select 1 from notifications where type = 'handover_reminder' and data->>'request_id' = r.id::text) then
      perform notify(r.owner_id,  'handover_reminder','reminders','Handover tomorrow', r.title, jsonb_build_object('request_id', r.id, 'listing_id', r.listing_id));
      perform notify(r.renter_id, 'handover_reminder','reminders','Pickup tomorrow',   r.title, jsonb_build_object('request_id', r.id, 'listing_id', r.listing_id));
    end if;
  end loop;
  for r in select rr.*, l.title from rent_requests rr join listings l on l.id = rr.listing_id
           where rr.status = 'on_rent' and rr.end_date = current_date + 1 loop
    if not exists (select 1 from notifications where type = 'return_reminder' and data->>'request_id' = r.id::text) then
      perform notify(r.owner_id,  'return_reminder','reminders','Return due tomorrow', r.title, jsonb_build_object('request_id', r.id, 'listing_id', r.listing_id));
      perform notify(r.renter_id, 'return_reminder','reminders','Return due tomorrow', r.title, jsonb_build_object('request_id', r.id, 'listing_id', r.listing_id));
    end if;
  end loop;
  for r in select rr.*, l.title from rent_requests rr join listings l on l.id = rr.listing_id
           where rr.status = 'on_rent' and rr.end_date in (current_date - 1, current_date - 3) loop
    if not exists (select 1 from notifications where type = 'overdue' and data->>'request_id' = r.id::text
                   and data->>'day' = (current_date - r.end_date)::text) then
      perform notify(r.owner_id, 'overdue','reminders','Was it returned?', r.title || ': the rental end date has passed.',
        jsonb_build_object('request_id', r.id, 'listing_id', r.listing_id, 'day', (current_date - r.end_date)::text));
    end if;
  end loop;
  for r in select * from listings where status = 'draft' and updated_at < now() - interval '3 days' loop
    if not exists (select 1 from notifications where type = 'draft_reminder' and data->>'listing_id' = r.id::text) then
      perform notify(r.owner_id, 'draft_reminder','updates','Finish your listing',
        coalesce(nullif(r.title,''), 'Your draft') || ' is still a draft.', jsonb_build_object('listing_id', r.id));
    end if;
  end loop;
end $$;
revoke all on function public.run_scheduled_notifications() from public, anon, authenticated;

do $$
begin
  create extension if not exists pg_cron;
  perform cron.schedule('veloure-daily', '0 4 * * *', 'select public.run_scheduled_notifications()');
exception when others then
  raise notice 'pg_cron skip (Dashboard > Database > Extensions mein pg_cron ON karke ye block dobara chalao): %', sqlerrm;
end $$;

-- ---------- 12. ROW LEVEL SECURITY ----------------------------------
alter table public.profiles           enable row level security;
alter table public.profile_private    enable row level security;
alter table public.listings           enable row level security;
alter table public.listing_media      enable row level security;
alter table public.listing_views      enable row level security;
alter table public.favorites          enable row level security;
alter table public.conversations      enable row level security;
alter table public.conversation_prefs enable row level security;
alter table public.messages           enable row level security;
alter table public.rent_requests      enable row level security;
alter table public.notifications      enable row level security;
alter table public.reviews            enable row level security;
alter table public.reports            enable row level security;
alter table public.blocks             enable row level security;
alter table public.device_tokens      enable row level security;

create policy profiles_read   on public.profiles for select to authenticated using (true);
create policy profiles_insert on public.profiles for insert to authenticated with check (id = auth.uid());
create policy profiles_update on public.profiles for update to authenticated using (id = auth.uid()) with check (id = auth.uid());

create policy priv_all on public.profile_private for all to authenticated
  using (id = auth.uid()) with check (id = auth.uid());

create policy listings_read on public.listings for select to authenticated using (
  owner_id = auth.uid()
  or (status in ('active','on_rent','sold') and not public.is_blocked(auth.uid(), owner_id)));
create policy listings_insert on public.listings for insert to authenticated with check (owner_id = auth.uid());
create policy listings_update on public.listings for update to authenticated using (owner_id = auth.uid()) with check (owner_id = auth.uid());
create policy listings_delete on public.listings for delete to authenticated using (owner_id = auth.uid() and status = 'draft');

create policy media_read on public.listing_media for select to authenticated
  using (exists (select 1 from public.listings l where l.id = listing_id));
create policy media_write on public.listing_media for all to authenticated
  using (exists (select 1 from public.listings l where l.id = listing_id and l.owner_id = auth.uid()))
  with check (exists (select 1 from public.listings l where l.id = listing_id and l.owner_id = auth.uid()));

create policy fav_all on public.favorites for all to authenticated
  using (user_id = auth.uid()) with check (user_id = auth.uid());

create policy conv_read on public.conversations for select to authenticated using (auth.uid() in (user_a, user_b));
create policy conv_prefs_all on public.conversation_prefs for all to authenticated
  using (user_id = auth.uid()) with check (user_id = auth.uid());

create policy msg_read on public.messages for select to authenticated
  using (exists (select 1 from public.conversations c where c.id = conversation_id and auth.uid() in (c.user_a, c.user_b)));
create policy msg_insert on public.messages for insert to authenticated
  with check (sender_id = auth.uid()
    and exists (select 1 from public.conversations c where c.id = conversation_id and auth.uid() in (c.user_a, c.user_b)));

create policy rr_read on public.rent_requests for select to authenticated using (auth.uid() in (renter_id, owner_id));
create policy rr_insert on public.rent_requests for insert to authenticated with check (renter_id = auth.uid());
create policy rr_update on public.rent_requests for update to authenticated
  using (auth.uid() in (renter_id, owner_id)) with check (auth.uid() in (renter_id, owner_id));

create policy notif_read   on public.notifications for select to authenticated using (user_id = auth.uid());
create policy notif_update on public.notifications for update to authenticated using (user_id = auth.uid()) with check (user_id = auth.uid());
create policy notif_delete on public.notifications for delete to authenticated using (user_id = auth.uid());

create policy reviews_read   on public.reviews for select to authenticated using (true);
create policy reviews_insert on public.reviews for insert to authenticated
  with check (reviewer_id = auth.uid() and public.can_review(reviewer_id, reviewed_user_id, rent_request_id, listing_id));

create policy reports_insert on public.reports for insert to authenticated with check (reporter_id = auth.uid());

create policy blocks_all on public.blocks for all to authenticated
  using (blocker_id = auth.uid()) with check (blocker_id = auth.uid());

create policy tokens_all on public.device_tokens for all to authenticated
  using (user_id = auth.uid()) with check (user_id = auth.uid());

grant select on public.best_sellers to authenticated;

-- ---------- 13. REALTIME --------------------------------------------
do $$
declare t text;
begin
  foreach t in array array['messages','notifications','conversations','rent_requests','listings'] loop
    begin
      if not exists (select 1 from pg_publication_tables where pubname = 'supabase_realtime' and schemaname = 'public' and tablename = t) then
        execute format('alter publication supabase_realtime add table public.%I', t);
      end if;
    exception when others then raise notice 'realtime skip %: %', t, sqlerrm;
    end;
  end loop;
end $$;

-- ---------- 14. STORAGE ---------------------------------------------
insert into storage.buckets (id, name, public, file_size_limit) values
  ('avatars',       'avatars',       true,  5242880),
  ('listing-media', 'listing-media', true,  52428800),
  ('chat-media',    'chat-media',    false, 52428800),
  ('id-docs',       'id-docs',       false, 5242880)
on conflict (id) do update set public = excluded.public, file_size_limit = excluded.file_size_limit;

drop policy if exists v_avatars_read   on storage.objects;
drop policy if exists v_avatars_write  on storage.objects;
drop policy if exists v_listing_read   on storage.objects;
drop policy if exists v_listing_write  on storage.objects;
drop policy if exists v_chat_all       on storage.objects;
drop policy if exists v_iddocs_all     on storage.objects;

create policy v_avatars_read on storage.objects for select using (bucket_id = 'avatars');
create policy v_avatars_write on storage.objects for all to authenticated
  using (bucket_id = 'avatars' and (storage.foldername(name))[1] = auth.uid()::text)
  with check (bucket_id = 'avatars' and (storage.foldername(name))[1] = auth.uid()::text);

create policy v_listing_read on storage.objects for select using (bucket_id = 'listing-media');
create policy v_listing_write on storage.objects for all to authenticated
  using (bucket_id = 'listing-media' and (storage.foldername(name))[1] = auth.uid()::text)
  with check (bucket_id = 'listing-media' and (storage.foldername(name))[1] = auth.uid()::text);

-- chat-media: path = {conversation_id}/{file}; sirf dono participants
create policy v_chat_all on storage.objects for all to authenticated
  using (bucket_id = 'chat-media' and exists (
    select 1 from public.conversations c
    where c.id::text = (storage.foldername(name))[1] and auth.uid() in (c.user_a, c.user_b)))
  with check (bucket_id = 'chat-media' and exists (
    select 1 from public.conversations c
    where c.id::text = (storage.foldername(name))[1] and auth.uid() in (c.user_a, c.user_b)));

create policy v_iddocs_all on storage.objects for all to authenticated
  using (bucket_id = 'id-docs' and (storage.foldername(name))[1] = auth.uid()::text)
  with check (bucket_id = 'id-docs' and (storage.foldername(name))[1] = auth.uid()::text);

-- Existing users ke liye profiles bhar do (purane login chalte rahein)
insert into public.profiles (id, username, full_name, email_verified)
select u.id,
       left(lower(regexp_replace(coalesce(split_part(u.email,'@',1),'user'), '[^a-z0-9_]', '', 'g')) || 'user', 12) || substr(replace(u.id::text,'-',''), 1, 4),
       coalesce(nullif(u.raw_user_meta_data->>'full_name',''), nullif(u.raw_user_meta_data->>'name','')),
       u.email_confirmed_at is not null
from auth.users u
where not exists (select 1 from public.profiles p where p.id = u.id)
  and u.id <> '00000000-0000-4000-8000-000000000001';
