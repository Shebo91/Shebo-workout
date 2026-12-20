// Shebo Workout AI coach: a Supabase Edge Function that calls Claude for approved users only.
// Needs one secret: ANTHROPIC_API_KEY (Supabase dashboard > Edge Functions > Secrets).
// SUPABASE_URL, SUPABASE_ANON_KEY and SUPABASE_SERVICE_ROLE_KEY are provided by Supabase.
import Anthropic from "npm:@anthropic-ai/sdk@1.23.0";
import { createClient } from "npm:@supabase/supabase-js@2.120.1";

const DAILY_LIMIT = 60; // AI requests per user per day, to protect the API bill
const MODEL = "claude-opus-5-5";

const cors = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers": "authorization, x-client-info, apikey, content-type",
  "Access-Control-Allow-Methods": "POST, OPTIONS",
};
const reply = (status: number, body: unknown) =>
  new Response(JSON.stringify(body), { status, headers: { ...cors, "Content-Type": "application/json" } });

type InMsg = { role: "user" | "assistant"; content: string };
type InImg = { type: string; data: string };
const IMG_TYPES = ["image/jpeg", "image/png", "image/webp", "image/gif"] as const;

const anthropic = new Anthropic({ apiKey: Deno.env.get("ANTHROPIC_API_KEY") });

Deno.serve(async (req) => {
  if (req.method === "OPTIONS") return new Response("ok", { headers: cors });
  if (req.method !== "POST") return reply(405, { error: "method" });

  // 1. Who is calling, and are they approved?
  const auth = req.headers.get("Authorization") ?? "";
  const userDb = createClient(Deno.env.get("SUPABASE_URL")!, Deno.env.get("SUPABASE_ANON_KEY")!, {
    global: { headers: { Authorization: auth } },
  });
  const { data: u } = await userDb.auth.getUser();
  if (!u?.user) return reply(401, { error: "signin" });
  const { data: prof } = await userDb.from("profiles").select("approved").eq("id", u.user.id).maybeSingle();
  if (!prof?.approved) return reply(403, { error: "not_approved" });

  // 2. Daily limit per user.
  const admin = createClient(Deno.env.get("SUPABASE_URL")!, Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!);
  const { data: allowed, error: limErr } = await admin.rpc("bump_ai_usage", { uid: u.user.id, cap: DAILY_LIMIT });
  if (limErr) return reply(500, { error: "usage" });
  if (!allowed) return reply(429, { error: "rate_limited" });

  // 3. Check the request.
  let body: { messages?: InMsg[]; images?: InImg[]; json?: boolean };
  try { body = await req.json(); } catch { return reply(400, { error: "bad_json" }); }
  const msgs = (Array.isArray(body.messages) ? body.messages : [])
    .filter((m) => (m?.role === "user" || m?.role === "assistant") && typeof m.content === "string" && m.content.trim())
    .slice(-14);
  while (msgs.length && msgs[0].role !== "user") msgs.shift();
  if (!msgs.length || msgs[msgs.length - 1].role !== "user") return reply(400, { error: "no_question" });
  if (msgs.reduce((n, m) => n + m.content.length, 0) > 80000) return reply(413, { error: "too_long" });
  const imgs = (Array.isArray(body.images) ? body.images : []).slice(0, 2);
  for (const im of imgs) {
    if (!IMG_TYPES.includes(im?.type as typeof IMG_TYPES[number]) || typeof im.data !== "string" || im.data.length > 6_000_000) {
      return reply(400, { error: "bad_image" });
    }
  }

  const messages: Anthropic.Beta.BetaMessageParam[] = msgs.map((m) => ({ role: m.role, content: m.content }));
  if (imgs.length) {
    const last = messages[messages.length - 1];
    last.content = [
      ...imgs.map((im) => ({
        type: "image" as const,
        source: { type: "base64" as const, media_type: im.type as typeof IMG_TYPES[number], data: im.data },
      })),
      { type: "text" as const, text: msgs[msgs.length - 1].content },
    ];
  }

  // 4. Ask Claude.
  try {
    const r = await anthropic.beta.messages.create({
      model: MODEL,
      max_tokens: 8000,
      output_config: { effort: "low" },
      betas: ["server-side-fallback-2026-07-01"],
      fallbacks: "default",
      system:
        "You are the AI coach inside Shebo Workout, a gym app used in Egypt. Be accurate, practical and safe. " +
        "For pain or injury, advise seeing a doctor or physiotherapist when it persists." +
        (body.json ? " Reply with a single valid JSON object only, with no text before or after it and no code fences." : ""),
      messages,
    });
    if (r.stop_reason === "refusal") return reply(200, { text: "", refused: true });
    const text = r.content.map((b) => (b.type === "text" ? b.text : "")).join("").trim();
    return reply(200, { text, truncated: r.stop_reason === "max_tokens" });
  } catch (e) {
    if (e instanceof Anthropic.RateLimitError) return reply(429, { error: "rate_limited" });
    if (e instanceof Anthropic.AuthenticationError) return reply(500, { error: "api_key" });
    if (e instanceof Anthropic.APIError) return reply(502, { error: "api", status: e.status });
    return reply(500, { error: "server" });
  }
});
