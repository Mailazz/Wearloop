-- Veloure database. Paste all of this in Supabase > SQL Editor > New query > Run.

-- 1) Profiles (one row per user, filled automatically at signup)
create table if not exists public.profiles (
  id uuid primary key references auth.users(id) on delete cascade,
  username text unique not null,
  full_name text not null default '',
  phone text,
  phone_verified boolean not null default false,
  avatar_url text,
  city text,
  rating numeric not null default 0,
  review_count int not null default 0,
  created_at timestamptz not null default now()
);

create or replace function public.handle_new_user() returns trigger
language plpgsql security definer set search_path = public as $$
declare
  uname text;
begin
  uname := lower(coalesce(new.raw_user_meta_data->>'username', ''));
  if uname = '' then
    uname := 'user' || substr(replace(new.id::text, '-', ''), 1, 8);
  end if;
  if exists (select 1 from public.profiles where username = uname) then
    uname := uname || substr(replace(new.id::text, '-', ''), 1, 4);
  end if;
  insert into public.profiles (id, username, full_name, phone)
  values (
    new.id,
    uname,
    coalesce(new.raw_user_meta_data->>'full_name', new.raw_user_meta_data->>'name', ''),
    new.raw_user_meta_data->>'phone'
  );
  return new;
end $$;

drop trigger if exists on_auth_user_created on auth.users;
create trigger on_auth_user_created after insert on auth.users
  for each row execute function public.handle_new_user();

-- keep phone_verified in sync with real SMS verification
create or replace function public.sync_phone_verified() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  if new.phone_confirmed_at is not null and new.phone is not null then
    update public.profiles
       set phone_verified = true,
           phone = '+' || regexp_replace(new.phone, '^\+', '')
     where id = new.id;
  end if;
  return new;
end $$;

drop trigger if exists on_auth_phone_confirmed on auth.users;
create trigger on_auth_phone_confirmed after update of phone_confirmed_at on auth.users
  for each row execute function public.sync_phone_verified();

-- username helpers used by the login and signup screens
create or replace function public.email_for_username(uname text) returns text
language sql security definer set search_path = public, auth stable as $$
  select u.email from auth.users u
  join public.profiles p on p.id = u.id
  where p.username = lower(uname) limit 1;
$$;

create or replace function public.username_taken(uname text) returns boolean
language sql security definer set search_path = public stable as $$
  select exists (select 1 from public.profiles where username = lower(uname));
$$;

grant execute on function public.email_for_username(text) to anon, authenticated;
grant execute on function public.username_taken(text) to anon, authenticated;

-- 2) Listings (dresses added by real users)
create table if not exists public.listings (
  id uuid primary key default gen_random_uuid(),
  owner_id uuid not null references public.profiles(id) on delete cascade,
  title text not null,
  description text not null default '',
  category text not null,
  occasion text not null,
  size text not null,
  color text not null default '',
  condition text not null,
  mode text not null check (mode in ('rent', 'sell')),
  price numeric not null check (price > 0),
  deposit numeric not null default 0,
  city text not null,
  images text[] not null default '{}',
  status text not null default 'active' check (status in ('active', 'rented', 'sold', 'deleted')),
  created_at timestamptz not null default now()
);
create index if not exists listings_mode_idx on public.listings (mode, status, created_at desc);

-- 3) Security rules
alter table public.profiles enable row level security;
alter table public.listings enable row level security;

drop policy if exists "profiles readable" on public.profiles;
create policy "profiles readable" on public.profiles for select using (true);
drop policy if exists "profiles update own" on public.profiles;
create policy "profiles update own" on public.profiles for update using (auth.uid() = id);

-- users may change only these columns (not rating, verified, etc.)
revoke update on public.profiles from authenticated, anon;
grant update (full_name, city, avatar_url) on public.profiles to authenticated;

drop policy if exists "listings readable" on public.listings;
create policy "listings readable" on public.listings for select using (status <> 'deleted' or owner_id = auth.uid());
drop policy if exists "listings insert own" on public.listings;
create policy "listings insert own" on public.listings for insert with check (auth.uid() = owner_id);
drop policy if exists "listings update own" on public.listings;
create policy "listings update own" on public.listings for update using (auth.uid() = owner_id);

-- 4) Photo storage
insert into storage.buckets (id, name, public) values ('listing-images', 'listing-images', true)
on conflict (id) do nothing;

drop policy if exists "listing images read" on storage.objects;
create policy "listing images read" on storage.objects for select using (bucket_id = 'listing-images');
drop policy if exists "listing images upload" on storage.objects;
create policy "listing images upload" on storage.objects for insert to authenticated
  with check (bucket_id = 'listing-images' and (storage.foldername(name))[1] = auth.uid()::text);
drop policy if exists "listing images delete own" on storage.objects;
create policy "listing images delete own" on storage.objects for delete to authenticated
  using (bucket_id = 'listing-images' and (storage.foldername(name))[1] = auth.uid()::text);

-- 5) Let the app (logged-in and guest users) reach the tables. Security rules above still apply.
grant usage on schema public to anon, authenticated;
grant select on public.profiles to anon, authenticated;
grant select on public.listings to anon, authenticated;
grant insert, update on public.listings to authenticated;
grant update (full_name, city, avatar_url) on public.profiles to authenticated;
