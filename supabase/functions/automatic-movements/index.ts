import { createClient } from 'npm:@supabase/supabase-js@2.57.0';

// This function authenticates a device credential, not a Supabase user JWT.
const reply = (status: number, body: unknown) => new Response(JSON.stringify(body), {
  status, headers: { 'Content-Type': 'application/json', 'Cache-Control': 'no-store' },
});
Deno.serve(async (req) => {
  if (req.method !== 'POST') return reply(405, { ok: false, code: 'method_not_allowed' });
  const token = req.headers.get('Authorization')?.match(/^Bearer (fw_[a-f0-9]{64})$/)?.[1];
  if (!token) return reply(401, { ok: false, code: 'invalid_token' });
  try {
    // Bound the actual body, including requests without Content-Length.
    const reader = req.body?.getReader();
    if (!reader) return reply(400, { ok: false, code: 'invalid_payload' });
    const decoder = new TextDecoder(); let body = '', bytes = 0;
    for (;;) {
      const { done, value } = await reader.read(); if (done) break;
      bytes += value.byteLength;
      if (bytes > 8192) { await reader.cancel(); return reply(413, { ok: false, code: 'payload_too_large' }); }
      body += decoder.decode(value, { stream: true });
    }
    body += decoder.decode();
    let payload: unknown;
    try { payload = JSON.parse(body); } catch { return reply(400, { ok: false, code: 'invalid_json' }); }
    const db = createClient(Deno.env.get('SUPABASE_URL')!, Deno.env.get('SUPABASE_SERVICE_ROLE_KEY')!, { auth: { persistSession: false, autoRefreshToken: false } });
    const { data, error } = await db.rpc('ingest_automatic_movement', { device_token: token, payload });
    if (error || !data) return reply(500, { ok: false, code: 'internal_error' });
    const statuses: Record<string, number> = { accepted: 201, duplicate: 200, invalid_token: 401, invalid_payload: 400, invalid_wallet: 409, id_conflict: 409, rate_limited: 429 };
    return reply(statuses[data.code] ?? 500, data);
  } catch { return reply(500, { ok: false, code: 'internal_error' }); }
});
