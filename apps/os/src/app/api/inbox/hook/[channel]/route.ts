// Enquiry intake for website forms, forwarded email (Google Apps Script) and other senders.
//
//   POST /api/inbox/hook/<channel>     JSON or form-encoded
//   token: header  x-ms-inbox-token: <token>   (or ?token=<token> for plain HTML forms)
//
// The token is created in Studio → Inbox channels and is stored there only as a hash.
// Accepted fields (all optional): name, phone | mobile, email, city, pincode, message | body, subject, brand (MS/LU/UJ),
// segment, product | product_interest, campaign, utm_source / utm_medium / utm_campaign / utm_content / utm_term,
// external_id | message_id (repeats with the same id are ignored), received_at. Field "website" must stay empty (spam trap).
import { NextRequest, NextResponse, after } from 'next/server';
import { aiKeyPresent, extractInboxItem, serviceDb } from '@/lib/server/leadExtract';

export const dynamic = 'force-dynamic';
export const maxDuration = 60;

const CORS = {
  'Access-Control-Allow-Origin': '*',
  'Access-Control-Allow-Methods': 'POST, OPTIONS',
  'Access-Control-Allow-Headers': 'content-type, x-ms-inbox-token',
};

const str = (v: unknown, max = 4000) => (typeof v === 'string' ? v.trim().slice(0, max) : typeof v === 'number' ? String(v) : '');

async function readBody(req: NextRequest): Promise<Record<string, unknown>> {
  const type = req.headers.get('content-type') || '';
  if (type.includes('application/json')) {
    const j = await req.json().catch(() => null);
    return j && typeof j === 'object' && !Array.isArray(j) ? (j as Record<string, unknown>) : {};
  }
  if (type.includes('form')) {
    const f = await req.formData();
    const o: Record<string, unknown> = {};
    f.forEach((v, k) => { if (typeof v === 'string') o[k] = v; });
    return o;
  }
  const t = await req.text();
  return { message: t };
}

export function OPTIONS() {
  return new NextResponse(null, { status: 204, headers: CORS });
}

export async function POST(req: NextRequest, ctx: { params: Promise<{ channel: string }> }) {
  const { channel } = await ctx.params;
  const token = req.headers.get('x-ms-inbox-token') || req.nextUrl.searchParams.get('token') || '';
  if (!/^[a-z0-9_]{2,40}$/.test(channel) || token.length < 20) {
    return NextResponse.json({ error: 'Unknown channel or wrong token' }, { status: 401, headers: CORS });
  }
  const db = serviceDb();
  if (!db) return NextResponse.json({ error: 'Server is missing Supabase settings' }, { status: 500, headers: CORS });

  const b = await readBody(req);
  if (str(b.website)) return NextResponse.json({ ok: true }, { headers: CORS });  // spam trap filled: pretend success

  const utm: Record<string, string> = {};
  for (const k of ['utm_source', 'utm_medium', 'utm_campaign', 'utm_content', 'utm_term']) {
    const v = str(b[k], 200) || str(req.nextUrl.searchParams.get(k), 200);
    if (v) utm[k.slice(4)] = v;
  }
  const known = new Set(['token', 'website', 'name', 'phone', 'mobile', 'email', 'city', 'pincode', 'message', 'body',
    'subject', 'brand', 'segment', 'product', 'product_interest', 'campaign', 'external_id', 'message_id', 'received_at',
    'utm_source', 'utm_medium', 'utm_campaign', 'utm_content', 'utm_term']);
  // Extra form fields are kept for reference and added to the text the parser reads.
  const extra = Object.entries(b).filter(([k, v]) => !known.has(k) && (typeof v === 'string' || typeof v === 'number'))
    .slice(0, 30).map(([k, v]) => [k.slice(0, 60), str(v, 1000)] as const);
  const body = [str(b.message, 20000) || str(b.body, 20000), ...extra.map(([k, v]) => `${k}: ${v}`)].filter(Boolean).join('\n');

  const p = {
    external_id: str(b.external_id, 200) || str(b.message_id, 200) || null,
    received_at: str(b.received_at, 40) || null,
    name: str(b.name, 120), phone: str(b.phone, 40) || str(b.mobile, 40), email: str(b.email, 160),
    city: str(b.city, 80), pincode: str(b.pincode, 10), subject: str(b.subject, 300), body,
    brand: str(b.brand, 4), segment: str(b.segment, 40),
    product_interest: str(b.product_interest, 300) || str(b.product, 300),
    campaign: str(b.campaign, 200), utm, raw: Object.fromEntries(extra),
  };

  const ai = aiKeyPresent();
  const { data, error } = await db.rpc('os_inbox_webhook', { p_channel: channel, p_token: token, p, p_ai: ai });
  if (error) {
    const denied = error.code === '42501' || /wrong token|switched off|Unknown inbox channel/i.test(error.message);
    return NextResponse.json({ error: denied ? 'Unknown channel or wrong token' : 'Could not save the enquiry' },
      { status: denied ? 401 : 500, headers: CORS });
  }
  const res = data as { id: string; ai?: boolean; duplicate?: boolean };
  if (res?.ai) after(() => extractInboxItem(db, res.id));
  return NextResponse.json({ ok: true, id: res?.id, duplicate: !!res?.duplicate }, { headers: CORS });
}
