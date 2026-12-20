// Meta webhook: Facebook/Instagram lead ads, WhatsApp Cloud API messages and Instagram DMs → the lead inbox.
//
//   GET  /api/inbox/meta   subscription check (hub.verify_token must equal META_VERIFY_TOKEN)
//   POST /api/inbox/meta   events, signed by Meta (X-Hub-Signature-256 with META_APP_SECRET)
//
// Server settings: META_APP_SECRET, META_VERIFY_TOKEN, META_PAGE_TOKEN (to read a lead form's answers).
// Until META_APP_SECRET is set this route refuses everything. Each source lands only while its channel is
// switched on in Studio → Inbox channels (meta_leads, whatsapp, instagram_dm); otherwise events are acknowledged and dropped.
// Channel config may map an account to a brand: { "accounts": { "<page, IG or WhatsApp number id>": "UJ" } }.
import { NextRequest, NextResponse, after } from 'next/server';
import { createHmac, timingSafeEqual } from 'node:crypto';
import type { SupabaseClient } from '@supabase/supabase-js';
import { aiKeyPresent, extractInboxItem, serviceDb } from '@/lib/server/leadExtract';

export const dynamic = 'force-dynamic';
export const maxDuration = 60;

const GRAPH = 'https://graph.facebook.com/v21.0';
const env = (k: string) => process.env[k] || '';

type Obj = Record<string, unknown>;
const arr = (v: unknown): Obj[] => (Array.isArray(v) ? (v as Obj[]) : []);
const s = (v: unknown) => (typeof v === 'string' ? v : typeof v === 'number' ? String(v) : '');
const iso = (v: unknown) => {
  const n = Number(v);
  if (Number.isFinite(n) && n > 0) return new Date(n < 1e12 ? n * 1000 : n).toISOString();
  const t = s(v);
  return t && !Number.isNaN(Date.parse(t)) ? new Date(t).toISOString() : null;
};

export function GET(req: NextRequest) {
  const q = req.nextUrl.searchParams;
  const want = env('META_VERIFY_TOKEN');
  if (want && q.get('hub.mode') === 'subscribe' && q.get('hub.verify_token') === want) {
    return new NextResponse(q.get('hub.challenge') || '', { status: 200, headers: { 'content-type': 'text/plain' } });
  }
  return new NextResponse('Forbidden', { status: 403 });
}

function signatureOk(raw: string, header: string | null) {
  const secret = env('META_APP_SECRET');
  if (!secret || !header?.startsWith('sha256=')) return false;
  const want = Buffer.from(createHmac('sha256', secret).update(raw, 'utf8').digest('hex'));
  const got = Buffer.from(header.slice(7));
  return want.length === got.length && timingSafeEqual(want, got);
}

interface Channel { code: string; is_active: boolean; config: { accounts?: Record<string, string> } | null }

export async function POST(req: NextRequest) {
  if (!env('META_APP_SECRET')) return NextResponse.json({ error: 'Meta is not set up on this server' }, { status: 503 });
  const raw = await req.text();
  if (!signatureOk(raw, req.headers.get('x-hub-signature-256'))) {
    return NextResponse.json({ error: 'Bad signature' }, { status: 401 });
  }
  const db = serviceDb();
  if (!db) return NextResponse.json({ error: 'Server is missing Supabase settings' }, { status: 500 });

  let evt: Obj;
  try { evt = JSON.parse(raw) as Obj; } catch { return NextResponse.json({ ok: true }); }

  const { data: chans } = await db.from('inbox_channels').select('code, is_active, config')
    .in('code', ['meta_leads', 'whatsapp', 'instagram_dm']);
  const ch = new Map(((chans || []) as Channel[]).map((c) => [c.code, c]));
  const brandFor = (code: string, account: string) => ch.get(code)?.config?.accounts?.[account] || '';

  const jobs: { code: string; p: Obj }[] = [];
  const object = s(evt.object);

  for (const entry of arr(evt.entry)) {
    const account = s(entry.id);

    // Facebook / Instagram lead ads (object "page", field "leadgen")
    if (object === 'page') {
      for (const c of arr(entry.changes)) {
        if (c.field !== 'leadgen') continue;
        const v = (c.value || {}) as Obj;
        jobs.push({ code: 'meta_leads', p: await leadgen(v, brandFor('meta_leads', s(v.page_id) || account)) });
      }
    }

    // WhatsApp Cloud API (object "whatsapp_business_account")
    if (object === 'whatsapp_business_account') {
      for (const c of arr(entry.changes)) {
        const v = (c.value || {}) as Obj;
        const phoneId = s(((v.metadata || {}) as Obj).phone_number_id);
        const names = new Map(arr(v.contacts).map((k) => [s(k.wa_id), s(((k.profile || {}) as Obj).name)]));
        for (const m of arr(v.messages)) {
          const from = s(m.from);
          const type = s(m.type);
          const text = type === 'text' ? s(((m.text || {}) as Obj).body)
            : type === 'button' ? s(((m.button || {}) as Obj).text)
            : type === 'interactive' ? JSON.stringify(m.interactive).slice(0, 500)
            : `[${type || 'message'} received — open WhatsApp to see it]`;
          jobs.push({
            code: 'whatsapp',
            p: {
              external_id: s(m.id), received_at: iso(m.timestamp), thread_key: `wa:${from}`,
              name: names.get(from) || '', phone: from ? `+${from}` : '', body: text,
              brand: brandFor('whatsapp', phoneId), raw: { wa_id: from, phone_number_id: phoneId, type },
            },
          });
        }
      }
    }

    // Instagram DMs (object "instagram", messaging[])
    if (object === 'instagram') {
      for (const m of arr(entry.messaging)) {
        const msg = (m.message || {}) as Obj;
        if (msg.is_echo) continue;                       // our own replies
        const sender = s(((m.sender || {}) as Obj).id);
        if (!sender || sender === account) continue;
        const text = s(msg.text) || (arr(msg.attachments).length ? '[attachment received — open Instagram to see it]' : '');
        if (!text) continue;
        jobs.push({
          code: 'instagram_dm',
          p: {
            external_id: s(msg.mid), received_at: iso(m.timestamp), thread_key: `ig:${sender}`,
            body: text, brand: brandFor('instagram_dm', account), raw: { ig_sender: sender, ig_account: account },
          },
        });
      }
    }
  }

  const ai = aiKeyPresent();
  let saved = 0;
  for (const j of jobs) {
    if (!ch.get(j.code)?.is_active) continue;                  // switched off: acknowledge and drop
    const r = await receive(db, j.code, j.p, ai);
    if (r) { saved++; if (r.ai) after(() => extractInboxItem(db, r.id)); }
  }
  // Always 200 for a signed event, so Meta does not keep retrying; failures are in the server log.
  return NextResponse.json({ ok: true, received: jobs.length, saved });
}

async function receive(db: SupabaseClient, code: string, p: Obj, ai: boolean) {
  const { data, error } = await db.rpc('os_inbox_receive', { p_channel: code, p, p_ai: ai });
  if (error) { console.error(`inbox ${code}:`, error.message); return null; }
  return data as { id: string; ai?: boolean };
}

// A lead-ad submission: read the answers from Graph if a page token is set, else keep the ids for review.
async function leadgen(v: Obj, brand: string): Promise<Obj> {
  const id = s(v.leadgen_id);
  const base: Obj = {
    external_id: id, received_at: iso(v.created_time), brand,
    raw: { leadgen_id: id, form_id: s(v.form_id), ad_id: s(v.ad_id), page_id: s(v.page_id), adgroup_id: s(v.adgroup_id) },
  };
  const token = env('META_PAGE_TOKEN');
  if (!token || !id) return { ...base, body: `Meta lead form ${s(v.form_id)} — answers not read (page token not set on the server)` };
  try {
    const r = await fetch(`${GRAPH}/${encodeURIComponent(id)}?fields=field_data,campaign_name,ad_name,form_id,created_time`,
      { headers: { Authorization: `Bearer ${token}` }, cache: 'no-store' });
    if (!r.ok) throw new Error(`Graph ${r.status}`);
    const d = (await r.json()) as Obj;
    const f = new Map(arr(d.field_data).map((x) => [s(x.name).toLowerCase(), arr(x.values).map(s).join(', ')]));
    const pick = (...keys: string[]) => keys.map((k) => f.get(k)).find(Boolean) || '';
    const known = ['full_name', 'first_name', 'last_name', 'phone_number', 'phone', 'email', 'city', 'zip', 'post_code', 'pincode'];
    const rest = [...f.entries()].filter(([k]) => !known.includes(k)).map(([k, val]) => `${k.replace(/_/g, ' ')}: ${val}`);
    return {
      ...base,
      name: pick('full_name') || [pick('first_name'), pick('last_name')].filter(Boolean).join(' '),
      phone: pick('phone_number', 'phone'), email: pick('email'), city: pick('city'),
      pincode: pick('zip', 'post_code', 'pincode'),
      campaign: s(d.campaign_name), subject: s(d.ad_name) ? `Lead ad: ${s(d.ad_name)}` : 'Lead ad',
      body: rest.join('\n'),
    };
  } catch (e) {
    return { ...base, body: `Meta lead form ${s(v.form_id)} — answers could not be read (${(e as Error).message})` };
  }
}
