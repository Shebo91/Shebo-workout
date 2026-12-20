-- Shebo Workout: access rights for signed-in users. Paste into Supabase > SQL Editor and press Run.
-- (Safe to run more than once. The row rules in setup.sql still limit everyone to their own data.)
grant usage on schema public to authenticated;
grant select on public.profiles to authenticated;
grant update (approved) on public.profiles to authenticated;
grant select, insert, update, delete on public.app_main, public.app_docs to authenticated;
grant execute on function public.is_approved(), public.is_admin() to authenticated;
