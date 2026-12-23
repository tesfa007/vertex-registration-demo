// @ts-nocheck
// Supabase Edge Function: send-sms
// Takes waiting customer SMS from the queue, gives them to the provider and records the answer.
//
// To connect a provider:
//   1. Add its code to SENDERS below (the code must match Admin > Messages > Providers).
//   2. Put its key in the Supabase secrets, for example: supabase secrets set AFROMESSAGE_TOKEN=...
//   3. Set SMS_WORKER_SECRET to a long random text, deploy this function, and call it every minute
//      with the header  x-worker-secret: <that text>  (Supabase > Integrations > Cron).
// Until step 1 is done it answers "not connected" and leaves the queue untouched.
import { createClient } from 'https://esm.sh/@supabase/supabase-js@2';

type Message = { id: string; phone: string; body: string; provider: string; sender: string | null };
type Answer = { accepted: boolean; id?: string; reason?: string };

// One entry per provider code. Return accepted: true only when the provider confirmed it took the message.
const SENDERS: Record<string, (m: Message) => Promise<Answer>> = {
  // afromessage: async (m) => { const res = await fetch('https://...', { ... Deno.env.get('AFROMESSAGE_TOKEN') ... }); ... },
};

const json = (body: Record<string, unknown>, status = 200) =>
  new Response(JSON.stringify(body), { status, headers: { 'Content-Type': 'application/json' } });

Deno.serve(async (req) => {
  const secret = Deno.env.get('SMS_WORKER_SECRET');
  if (!secret || req.headers.get('x-worker-secret') !== secret) return json({ error: 'Forbidden' }, 403);

  const db = createClient(Deno.env.get('SUPABASE_URL')!, Deno.env.get('SUPABASE_SERVICE_ROLE_KEY')!);
  const { data: active, error: provErr } = await db.from('sms_providers').select('code').eq('is_active', true).maybeSingle();
  if (provErr) return json({ error: provErr.message }, 500);
  if (!active) return json({ sent: 0, note: 'No provider is switched on' });
  const send = SENDERS[active.code];
  if (!send) return json({ sent: 0, note: `Provider ${active.code} is not connected in this function yet` }, 501);

  const { data: batch, error } = await db.rpc('sms_claim', { p_limit: 25 });
  if (error) return json({ error: error.message }, 500);
  let sent = 0, failed = 0;
  for (const m of batch as Message[]) {
    let a: Answer;
    try { a = m.provider === active.code ? await send(m) : { accepted: false, reason: 'The provider was changed' }; }
    catch (e) { a = { accepted: false, reason: e instanceof Error ? e.message : 'Unknown error' }; }
    const { error: saveErr } = await db.rpc('sms_result', { p_id: m.id, p_accepted: a.accepted, p_provider_message_id: a.id ?? null, p_reason: a.reason ?? null });
    if (saveErr) console.error('Result not saved for', m.id, saveErr.message);
    a.accepted ? sent++ : failed++;
  }
  return json({ sent, failed });
});
