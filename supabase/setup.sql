-- Shebo Workout database setup. Paste all of this into Supabase > SQL Editor and press Run, once.
-- The first person to create an account becomes the admin and is approved automatically.
-- Everyone after that waits until the admin approves them inside the app (Settings > Users).

create table if not exists public.profiles (
  id uuid primary key references auth.users(id) on delete cascade,
  email text,
  name text,
  approved boolean not null default false,
  is_admin boolean not null default false,
  created_at timestamptz not null default now()
);

create table if not exists public.app_main (
  user_id uuid primary key references auth.users(id) on delete cascade default auth.uid(),
  data jsonb not null default '{}'::jsonb,
  updated_at timestamptz not null default now()
);

create table if not exists public.app_docs (
  user_id uuid not null references auth.users(id) on delete cascade default auth.uid(),
  coll text not null check (coll in ('workouts','inbody','food')),
  id text not null,
  data jsonb not null,
  updated_at timestamptz not null default now(),
  primary key (user_id, coll, id)
);

create table if not exists public.ai_usage (
  user_id uuid not null references auth.users(id) on delete cascade,
  day date not null,
  n int not null default 0,
  primary key (user_id, day)
);

-- New account -> profile row. The very first account is the approved admin.
create or replace function public.handle_new_user() returns trigger
language plpgsql security definer set search_path = public as $$
declare first boolean;
begin
  perform pg_advisory_xact_lock(4242);
  select not exists (select 1 from public.profiles) into first;
  insert into public.profiles (id, email, name, approved, is_admin)
  values (new.id, new.email, coalesce(new.raw_user_meta_data->>'name', ''), first, first);
  return new;
end $$;
drop trigger if exists on_auth_user_created on auth.users;
create trigger on_auth_user_created after insert on auth.users
  for each row execute function public.handle_new_user();

create or replace function public.is_approved() returns boolean
language sql stable security definer set search_path = public as $$
  select coalesce((select approved from public.profiles where id = auth.uid()), false)
$$;
create or replace function public.is_admin() returns boolean
language sql stable security definer set search_path = public as $$
  select coalesce((select is_admin and approved from public.profiles where id = auth.uid()), false)
$$;

-- Daily AI request counter, called only by the coach server function.
create or replace function public.bump_ai_usage(uid uuid, cap int) returns boolean
language plpgsql security definer set search_path = public as $$
declare cnt int;
begin
  insert into public.ai_usage (user_id, day, n) values (uid, current_date, 1)
  on conflict (user_id, day) do update set n = public.ai_usage.n + 1
  returning n into cnt;
  return cnt <= cap;
end $$;
revoke all on function public.bump_ai_usage(uuid, int) from public, anon, authenticated;
grant execute on function public.bump_ai_usage(uuid, int) to service_role;

alter table public.profiles enable row level security;
alter table public.app_main enable row level security;
alter table public.app_docs enable row level security;
alter table public.ai_usage enable row level security;

-- Profiles: see your own; the admin sees and approves everyone. Nobody can approve themselves.
drop policy if exists "own profile" on public.profiles;
create policy "own profile" on public.profiles for select to authenticated using (id = auth.uid() or public.is_admin());
drop policy if exists "admin approves" on public.profiles;
create policy "admin approves" on public.profiles for update to authenticated using (public.is_admin()) with check (public.is_admin());
revoke update on public.profiles from authenticated;
grant update (approved) on public.profiles to authenticated;

-- Training data: only your own, and only once approved.
drop policy if exists "own main" on public.app_main;
create policy "own main" on public.app_main for all to authenticated
  using (user_id = auth.uid() and public.is_approved()) with check (user_id = auth.uid() and public.is_approved());
drop policy if exists "own docs" on public.app_docs;
create policy "own docs" on public.app_docs for all to authenticated
  using (user_id = auth.uid() and public.is_approved()) with check (user_id = auth.uid() and public.is_approved());
-- ai_usage has no policies: only the server function (service role) touches it.

-- Access rights for signed-in users (new Supabase projects do not grant them automatically).
grant usage on schema public to authenticated;
grant select on public.profiles to authenticated;
grant update (approved) on public.profiles to authenticated;
grant select, insert, update, delete on public.app_main, public.app_docs to authenticated;
grant execute on function public.is_approved(), public.is_admin() to authenticated;
