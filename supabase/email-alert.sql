-- Shebo Workout: email the admin when someone new signs up and is waiting for approval.
-- Uses Resend's free plan. Before running:
--   1. Sign up at resend.com with the SAME email you use as Shebo admin, then create an API key.
--   2. Replace PASTE_YOUR_RESEND_KEY_HERE below with that key (keep the quotes).
-- Then paste all of this into Supabase > SQL Editor and press Run. Run it only once.

create extension if not exists pg_net with schema extensions;

select vault.create_secret('PASTE_YOUR_RESEND_KEY_HERE', 'resend_api_key', 'Resend key for Shebo new-user emails');

create or replace function public.notify_admin_new_user() returns trigger
language plpgsql security definer set search_path = public, extensions as $$
declare
  k text; admin_email text; who text;
begin
  if new.approved then return new; end if;
  select decrypted_secret into k from vault.decrypted_secrets where name = 'resend_api_key' limit 1;
  select email into admin_email from public.profiles where is_admin and approved order by created_at limit 1;
  if k is null or admin_email is null then return new; end if;
  who := replace(replace(coalesce(nullif(new.name, ''), '(no name)'), '<', ''), '>', '');
  perform net.http_post(
    url := 'https://api.resend.com/emails',
    headers := jsonb_build_object('Authorization', 'Bearer ' || k, 'Content-Type', 'application/json'),
    body := jsonb_build_object(
      'from', 'Shebo Workout <onboarding@resend.dev>',
      'to', jsonb_build_array(admin_email),
      'subject', 'New Shebo Workout user waiting: ' || who,
      'html', '<p><b>' || who || '</b> (' || replace(replace(coalesce(new.email, ''), '<', ''), '>', '') ||
              ') created an account and is waiting for your approval.</p>' ||
              '<p>Open <a href="https://shebo91.github.io/Shebo-workout/">Shebo Workout</a>, then Settings &gt; Users to approve.</p>'
    )
  );
  return new;
exception when others then
  return new; -- never block a sign-up because of email
end $$;

drop trigger if exists on_profile_created_notify on public.profiles;
create trigger on_profile_created_notify after insert on public.profiles
  for each row execute function public.notify_admin_new_user();
