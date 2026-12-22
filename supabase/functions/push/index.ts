// Shebo Workout "push" Edge Function: sends Lock Screen rest alerts.
// action 'key'  -> returns the public key the phone needs to subscribe.
// action 'tick' -> called by pg_cron (push.sql); sends alerts whose rest is ending.
import { createClient } from 'npm:@supabase/supabase-js@2.120.1';
import * as webpush from 'npm:web-push@4.0.0';

const db = createClient(Deno.env.get('SUPABASE_URL')!, Deno.env.get('SUPABASE_SERVICE_ROLE_KEY')!);
const cors = {
  'Access-Control-Allow-Origin': '*',
  'Access-Control-Allow-Headers': 'authorization, x-client-info, apikey, content-type',
};
const json = (o: unknown, status = 200) => new Response(JSON.stringify(o), { status, headers: { ...cors, 'Content-Type': 'application/json' } });

type Keys = { pub: string; priv: string; cron_secret: string };
async function keys(): Promise<Keys> {
  const { data, error } = await db.from('push_keys').select('pub, priv, cron_secret').eq('id', 1).single();
  if (error) throw error;
  if (data.pub && data.priv) return data as Keys;
  const k = webpush.generateVAPIDKeys();
  await db.from('push_keys').update({ pub: k.publicKey, priv: k.privateKey }).eq('id', 1).is('pub', null);
  const again = await db.from('push_keys').select('pub, priv, cron_secret').eq('id', 1).single();
  if (again.error) throw again.error;
  return again.data as Keys;
}

const sleep = (ms: number) => new Promise((r) => setTimeout(r, ms));

Deno.serve(async (req) => {
  if (req.method === 'OPTIONS') return new Response('ok', { headers: cors });
  try {
    const body = await req.json().catch(() => ({}));
    const k = await keys();
    if (body.action === 'key') return json({ key: k.pub });
    if (body.action !== 'tick') return json({ error: 'unknown action' }, 400);
    if (req.headers.get('x-cron') !== k.cron_secret) return json({ error: 'forbidden' }, 403);

    // Claim the jobs that end within the next 6 seconds (delete = nobody else sends them).
    const soon = new Date(Date.now() + 6000).toISOString();
    const { data: jobs, error } = await db.from('push_jobs').delete().lte('fire_at', soon).select('id, user_id, fire_at, title, body');
    if (error) throw error;
    if (!jobs?.length) return json({ sent: 0 });
    const users = [...new Set(jobs.map((j) => j.user_id))];
    const { data: subs } = await db.from('push_subs').select('user_id, sub').in('user_id', users);
    const byUser = new Map((subs || []).map((s) => [s.user_id, s.sub]));
    let sent = 0;
    await Promise.all(jobs.map(async (j) => {
      const sub = byUser.get(j.user_id);
      if (!sub) return;
      await sleep(Math.max(0, new Date(j.fire_at).getTime() - Date.now()));
      try {
        await webpush.sendNotification(sub, JSON.stringify({ title: j.title || 'Rest is over', body: j.body || '' }), {
          TTL: 60, urgency: 'high',
          vapidDetails: { subject: 'https://shebo91.github.io/Shebo-workout/', publicKey: k.pub, privateKey: k.priv },
        });
        sent++;
      } catch (e) {
        const code = (e as { statusCode?: number }).statusCode;
        if (code === 404 || code === 410) await db.from('push_subs').delete().eq('user_id', j.user_id);
      }
    }));
    return json({ sent });
  } catch (e) {
    return json({ error: String((e as Error).message || e) }, 500);
  }
});
