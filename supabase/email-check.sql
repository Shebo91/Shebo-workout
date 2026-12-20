-- Shebo Workout: check why the new-user email didn't arrive. Paste into Supabase > SQL Editor, press Run,
-- and send a screenshot of the results. It only reads; it changes nothing and doesn't show your key.
select
  (select count(*) from vault.decrypted_secrets where name = 'resend_api_key') as key_saved,
  (select left(decrypted_secret, 3) from vault.decrypted_secrets where name = 'resend_api_key' limit 1) as key_starts_with,
  (select count(*) from pg_trigger where tgname = 'on_profile_created_notify') as trigger_on,
  (select string_agg(email, ', ') from public.profiles where is_admin) as admin_email,
  (select status_code || ' ' || left(coalesce(content::text, error_msg, ''), 200) from net._http_response order by created desc limit 1) as last_email_reply;
