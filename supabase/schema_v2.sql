-- Veloure v2: saved items, bag, chat (realtime). Run ONCE in Supabase > SQL Editor > New query > Run.

-- 1) Saves count on listings (powers "Best sellers")
alter table public.listings add column if not exists saves int not null default 0;

-- 2) Saved items (heart) and bag
create table if not exists public.favorites (
  user_id uuid not null references public.profiles(id) on delete cascade,
  listing_id uuid not null references public.listings(id) on delete cascade,
  created_at timestamptz not null default now(),
  primary key (user_id, listing_id)
);
create table if not exists public.bag_items (
  user_id uuid not null references public.profiles(id) on delete cascade,
  listing_id uuid not null references public.listings(id) on delete cascade,
  created_at timestamptz not null default now(),
  primary key (user_id, listing_id)
);

alter table public.favorites enable row level security;
alter table public.bag_items enable row level security;

drop policy if exists "favorites own" on public.favorites;
create policy "favorites own" on public.favorites for all
  using (auth.uid() = user_id) with check (auth.uid() = user_id);
drop policy if exists "bag own" on public.bag_items;
create policy "bag own" on public.bag_items for all
  using (auth.uid() = user_id) with check (auth.uid() = user_id);

grant select, insert, delete on public.favorites to authenticated;
grant select, insert, delete on public.bag_items to authenticated;

create or replace function public.bump_saves() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  if tg_op = 'INSERT' then
    update public.listings set saves = saves + 1 where id = new.listing_id;
  elsif tg_op = 'DELETE' then
    update public.listings set saves = greatest(saves - 1, 0) where id = old.listing_id;
  end if;
  return null;
end $$;

drop trigger if exists favorites_bump on public.favorites;
create trigger favorites_bump after insert or delete on public.favorites
  for each row execute function public.bump_saves();

-- 3) Chat
create table if not exists public.conversations (
  id uuid primary key default gen_random_uuid(),
  user_a uuid not null references public.profiles(id) on delete cascade,
  user_b uuid not null references public.profiles(id) on delete cascade,
  last_message text not null default '',
  last_message_at timestamptz not null default now(),
  created_at timestamptz not null default now(),
  check (user_a < user_b),
  unique (user_a, user_b)
);

create table if not exists public.messages (
  id bigint generated always as identity primary key,
  conversation_id uuid not null references public.conversations(id) on delete cascade,
  sender_id uuid not null references public.profiles(id) on delete cascade,
  body text not null check (length(body) between 1 and 4000),
  listing_id uuid references public.listings(id) on delete set null,
  created_at timestamptz not null default now(),
  read_at timestamptz
);
create index if not exists messages_conv_idx on public.messages (conversation_id, created_at);

alter table public.conversations enable row level security;
alter table public.messages enable row level security;

drop policy if exists "conversations read own" on public.conversations;
create policy "conversations read own" on public.conversations for select
  using (auth.uid() in (user_a, user_b));

drop policy if exists "messages read own" on public.messages;
create policy "messages read own" on public.messages for select
  using (exists (select 1 from public.conversations c
                 where c.id = conversation_id and auth.uid() in (c.user_a, c.user_b)));

drop policy if exists "messages send own" on public.messages;
create policy "messages send own" on public.messages for insert
  with check (sender_id = auth.uid()
              and exists (select 1 from public.conversations c
                          where c.id = conversation_id and auth.uid() in (c.user_a, c.user_b)));

grant select on public.conversations to authenticated;
grant select, insert on public.messages to authenticated;

create or replace function public.on_message_inserted() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  update public.conversations
     set last_message = new.body, last_message_at = new.created_at
   where id = new.conversation_id;
  return null;
end $$;

drop trigger if exists messages_after_insert on public.messages;
create trigger messages_after_insert after insert on public.messages
  for each row execute function public.on_message_inserted();

-- start (or find) a conversation with another member
create or replace function public.start_conversation(other_user uuid) returns uuid
language plpgsql security definer set search_path = public as $$
declare
  me uuid := auth.uid();
  a uuid;
  b uuid;
  cid uuid;
begin
  if me is null then raise exception 'Not signed in'; end if;
  if other_user is null or other_user = me then raise exception 'Invalid user'; end if;
  if me < other_user then a := me; b := other_user; else a := other_user; b := me; end if;
  select id into cid from public.conversations where user_a = a and user_b = b;
  if cid is null then
    insert into public.conversations (user_a, user_b) values (a, b) returning id into cid;
  end if;
  return cid;
end $$;

-- inbox: my conversations with the other person's details and unread count
create or replace function public.my_conversations()
returns table (
  conv_id uuid, other_id uuid, other_name text, other_username text,
  other_avatar text, other_verified boolean, last_message text,
  last_message_at timestamptz, unread bigint
)
language sql security definer set search_path = public stable as $$
  select c.id, p.id, p.full_name, p.username, p.avatar_url, p.phone_verified,
         c.last_message, c.last_message_at,
         (select count(*) from public.messages m
           where m.conversation_id = c.id and m.sender_id <> auth.uid() and m.read_at is null)
  from public.conversations c
  join public.profiles p on p.id = case when c.user_a = auth.uid() then c.user_b else c.user_a end
  where auth.uid() in (c.user_a, c.user_b) and c.last_message <> ''
  order by c.last_message_at desc;
$$;

create or replace function public.mark_read(conv uuid) returns void
language sql security definer set search_path = public as $$
  update public.messages m set read_at = now()
   where m.conversation_id = conv and m.sender_id <> auth.uid() and m.read_at is null
     and exists (select 1 from public.conversations c
                 where c.id = conv and auth.uid() in (c.user_a, c.user_b));
$$;

grant execute on function public.start_conversation(uuid) to authenticated;
grant execute on function public.my_conversations() to authenticated;
grant execute on function public.mark_read(uuid) to authenticated;

-- realtime for messages
do $$
begin
  alter publication supabase_realtime add table public.messages;
exception when duplicate_object then null;
end $$;
