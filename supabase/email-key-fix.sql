-- Shebo Workout: replace the saved Resend key.
-- 1. In Resend > API Keys, click Create API key (Full access), then copy it with the copy button.
--    It starts with re_ and is shown only once.
-- 2. Replace PASTE_NEW_KEY_HERE below with it, keeping the quotes and without spaces.
-- 3. Paste into Supabase > SQL Editor and press Run. The result should say key_ok = true.
select vault.update_secret(
  (select id from vault.secrets where name = 'resend_api_key'),
  trim('PASTE_NEW_KEY_HERE')
);
select (select left(decrypted_secret, 3) = 're_' and length(decrypted_secret) > 20
        from vault.decrypted_secrets where name = 'resend_api_key') as key_ok;
