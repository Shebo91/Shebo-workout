-- Shebo Workout: Lock Screen rest alerts (free). Run once in Supabase > SQL Editor.
-- Needs the "push" Edge Function too (supabase/functions/push/index.ts).
create extension if not exists pg_cron;
create extension if not exists pg_net;

create table if not exists public.push_subs (
  user_id uuid primary key references auth.users on delete cascade,
  sub jsonb not null,
  updated_at timestamptz not null default now()
);
create table if not exists public.push_jobs (
  id text primary key,
  user_id uuid not null default auth.uid() references auth.users on delete cascade,
  fire_at timestamptz not null,
  title text,
  body text
);
-- Server-only keys. Created automatically, never shown to anyone.
create table if not exists public.push_keys (
  id int primary key default 1,
  pub text,
  priv text,
  cron_secret text not null default replace(gen_random_uuid()::text, '-', '') || replace(gen_random_uuid()::text, '-', '')
);
insert into public.push_keys (id) values (1) on conflict do nothing;

alter table public.push_subs enable row level security;
alter table public.push_jobs enable row level security;
alter table public.push_keys enable row level security;
drop policy if exists "own subs" on public.push_subs;
create policy "own subs" on public.push_subs for all to authenticated using (user_id = auth.uid()) with check (user_id = auth.uid());
drop policy if exists "own jobs" on public.push_jobs;
create policy "own jobs" on public.push_jobs for all to authenticated using (user_id = auth.uid()) with check (user_id = auth.uid());
grant select, insert, update, delete on public.push_subs, public.push_jobs to authenticated;
revoke all on public.push_keys from anon, authenticated;

-- Every 5 seconds: if a rest timer is about to end, wake the push function.
create or replace function public.push_tick() returns void
language plpgsql security definer set search_path = public as $$
begin
  delete from push_jobs where fire_at < now() - interval '2 minutes';
  if exists (select 1 from push_jobs where fire_at <= now() + interval '6 seconds') then
    perform net.http_post(
      url := 'https://vclrywmvatzlwcrnlbhd.supabase.co/functions/v1/push',
      body := jsonb_build_object('action', 'tick'),
      headers := jsonb_build_object(
        'Content-Type', 'application/json',
        'Authorization', 'Bearer ',
        'x-cron', (select cron_secret from push_keys where id = 1)));
  end if;
end $$;
revoke all on function public.push_tick() from public, anon, authenticated;

select cron.unschedule('shebo-push') where exists (select 1 from cron.job where jobname = 'shebo-push');
select cron.schedule('shebo-push', '5 seconds', 'select public.push_tick()');
