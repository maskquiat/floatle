// Floatle: "Read it with AI" for lesson plan imports (a Supabase Edge Function).
// The teacher's browser sends the plan's text; this asks Claude to sort it into board parts and
// sends the parts back. Nothing is stored except a per-teacher daily count (plan_ai_usage).
//
// Needs one secret, set in Supabase (Edge Functions -> Secrets):
//   ANTHROPIC_API_KEY  a key from console.anthropic.com (billed per use; about 1 cent per plan)
// Until it's set, the function answers { error: "not_configured" } and Floatle reads plans without AI.
// SUPABASE_URL, SUPABASE_ANON_KEY and SUPABASE_SERVICE_ROLE_KEY are provided by Supabase automatically.
// Only signed-in Pro teachers can use it, up to DAILY_LIMIT times a day. Refusals come back with
// status 200 and an error code, so the browser can say why.

import { createClient } from "npm:@supabase/supabase-js@2";

const KEY = Deno.env.get("ANTHROPIC_API_KEY") ?? "";
const MODEL = Deno.env.get("PLAN_AI_MODEL") ?? "claude-haiku-5-5";
const DAILY_LIMIT = 25;
const MAX_CHARS = 40000;
const CORS = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers": "authorization, x-client-info, apikey, content-type",
  "Access-Control-Allow-Methods": "POST, OPTIONS",
};
const reply = (body: unknown, status = 200) =>
  new Response(JSON.stringify(body), { status, headers: { ...CORS, "Content-Type": "application/json" } });

const SYSTEM = `You turn a teacher's lesson plan into the parts of a Floatle class board.
Rules:
- Use the plan's own words. Never invent content the plan doesn't have; leave a field empty instead.
- Leave out student names and anything from IEPs, 504 plans or accommodations.
- steps: the lesson's activities in order. Keep each name short (2-8 words) and put the details for a substitute in directions. Give minutes only when the plan says them (or a clock range); otherwise 0.
- materials: what students need, as short plain nouns (e.g. "Chromebook", "planner", "index cards").
- vocabulary: only terms the plan lists as vocabulary or key terms, with the meaning if given.
- sub_notes: notes meant for a substitute teacher (where things are, routines, who to ask).
- name: the lesson's title or topic, short.`;

const TOOL = {
  name: "board",
  description: "The parts of the lesson plan, sorted for a Floatle board.",
  input_schema: {
    type: "object",
    properties: {
      name: { type: "string" },
      objective: { type: "string" },
      do_now: { type: "string" },
      homework: { type: "string" },
      period: { type: "string" },
      steps: { type: "array", items: { type: "object", properties: { name: { type: "string" }, minutes: { type: "number" }, directions: { type: "string" } }, required: ["name"] } },
      materials: { type: "array", items: { type: "string" } },
      vocabulary: { type: "array", items: { type: "object", properties: { term: { type: "string" }, meaning: { type: "string" } }, required: ["term"] } },
      sub_notes: { type: "string" },
    },
    required: ["name", "objective", "do_now", "homework", "steps", "materials", "vocabulary", "sub_notes"],
  },
};

Deno.serve(async (req) => {
  if (req.method === "OPTIONS") return new Response("ok", { headers: CORS });
  if (req.method !== "POST") return reply({ error: "method" }, 405);
  if (!KEY) return reply({ error: "not_configured" });

  // who is asking: a signed-in teacher with Pro
  const auth = req.headers.get("Authorization") ?? "";
  const asUser = createClient(Deno.env.get("SUPABASE_URL")!, Deno.env.get("SUPABASE_ANON_KEY")!, { global: { headers: { Authorization: auth } } });
  const { data: u } = await asUser.auth.getUser();
  const user = u?.user;
  if (!user) return reply({ error: "signin" });
  const db = createClient(Deno.env.get("SUPABASE_URL")!, Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!);
  const { data: plan } = await db.from("plans").select("pro_until").eq("user_id", user.id).maybeSingle();
  if (!plan?.pro_until || new Date(plan.pro_until).getTime() < Date.now()) return reply({ error: "pro" });

  // a daily limit keeps the cost predictable
  const day = new Date().toISOString().slice(0, 10);
  const { data: use } = await db.from("plan_ai_usage").select("n").eq("user_id", user.id).eq("day", day).maybeSingle();
  if ((use?.n ?? 0) >= DAILY_LIMIT) return reply({ error: "limit" });

  let text = "";
  try { text = String((await req.json())?.text ?? ""); } catch { return reply({ error: "bad_request" }, 400); }
  text = text.trim().slice(0, MAX_CHARS);
  if (!text) return reply({ error: "empty" }, 400);

  const r = await fetch("https://api.anthropic.com/v1/messages", {
    method: "POST",
    headers: { "x-api-key": KEY, "anthropic-version": "2023-06-01", "content-type": "application/json" },
    body: JSON.stringify({
      model: MODEL, max_tokens: 3000, system: SYSTEM,
      tools: [TOOL], tool_choice: { type: "tool", name: "board" },
      messages: [{ role: "user", content: `Here is the lesson plan:\n\n<plan>\n${text}\n</plan>` }],
    }),
  });
  if (!r.ok) { console.error("anthropic", r.status, await r.text()); return reply({ error: "ai_failed" }); }
  const out = await r.json();
  const block = (out.content ?? []).find((c: { type: string }) => c.type === "tool_use");
  if (!block) return reply({ error: "ai_failed" });

  await db.from("plan_ai_usage").upsert({ user_id: user.id, day, n: (use?.n ?? 0) + 1 });
  return reply({ plan: block.input });
});
