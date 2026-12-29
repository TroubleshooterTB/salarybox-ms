// Secret links with no login: the customer's order link (/c/<token>) and a contractor's installation job link (/j/<token>).
//
//   GET  /api/link/<token>                              what the link shows
//   POST /api/link/<token>  { action, ... }             customer: feedback | damage;  job: arrive | checklist | issue | done
//                           { action: 'file_begin', kind, filename, mime, size, ref? }  -> signed upload URL
//                           { action: 'file_done', id }
//                           customer: { action: 'help', note, kind?, line_id? } | { action: 'accept_charge' | 'decline_charge', ticket_id }
//
// The token is checked in the database against its stored hash. Server settings: SUPABASE_SERVICE_ROLE_KEY.
import { NextRequest, NextResponse } from 'next/server';
import { serviceDb } from '@/lib/server/leadExtract';

export const dynamic = 'force-dynamic';

const TOKEN = /^[0-9a-f]{48}$/;
const UUID = /^[0-9a-f-]{36}$/;
const NO_STORE = { 'Cache-Control': 'no-store', 'X-Robots-Tag': 'noindex' };
const gone = () => NextResponse.json({ error: 'This link has expired. Please ask us for a new one.' }, { status: 404, headers: NO_STORE });
const str = (v: unknown, max = 500) => (typeof v === 'string' ? v.trim().slice(0, max) : '');

// Database messages that are safe to show; anything else becomes a general message.
const SAFE = /^(This link has expired|Pick a|You can |Thank you|Write |Report the damage|The \d+ hour window|Too many|Unknown|File not found|Files can be|Upload a|This job|Mark that|Tick every|Get the customer|Add at least|Installation not found|Ask for help first|Ticket not found|No charge is waiting)/;
function dbError(e: { message?: string } | null) {
  const m = (e?.message || '').replace(/^.*?ERROR:\s*/, '');
  return SAFE.test(m) ? m : 'Something went wrong. Please try again, or call us.';
}

export async function GET(_req: NextRequest, { params }: { params: Promise<{ token: string }> }) {
  const { token } = await params;
  if (!TOKEN.test(token)) return gone();
  const db = serviceDb();
  if (!db) return NextResponse.json({ error: 'This page is not available just now. Please try again later, or call us.' }, { status: 500 });
  const { data, error } = await db.rpc('os_link_view', { p_token: token });
  if (error) return NextResponse.json({ error: dbError(error) }, { status: 500, headers: NO_STORE });
  if (!data) return gone();
  // The customer's own service tickets (after-sales), shown under "Need help?".
  const svc = await db.rpc('os_link_service_view', { p_token: token });
  return NextResponse.json(svc.data ? { ...data, service: svc.data } : data, { headers: NO_STORE });
}

export async function POST(req: NextRequest, { params }: { params: Promise<{ token: string }> }) {
  const { token } = await params;
  if (!TOKEN.test(token)) return gone();
  const db = serviceDb();
  if (!db) return NextResponse.json({ error: 'This page is not available just now. Please try again later, or call us.' }, { status: 500 });
  const body = (await req.json().catch(() => null)) as Record<string, unknown> | null;
  if (!body || typeof body !== 'object') return NextResponse.json({ error: 'This link is not complete. Please open it again from the message we sent you.' }, { status: 400 });
  const action = str(body.action, 20);

  if (action === 'file_begin') {
    const size = Number(body.size);
    const ref = str(body.ref, 40);
    const { data, error } = await db.rpc('os_link_file_begin', {
      p_token: token, p_kind: str(body.kind, 12), p_filename: str(body.filename, 200), p_mime: str(body.mime, 60),
      p_size: Number.isFinite(size) ? size : null, p_ref: UUID.test(ref) ? ref : null,
    });
    if (error) return NextResponse.json({ error: dbError(error) }, { status: 400, headers: NO_STORE });
    const f = data as { id: string; bucket: string; path: string };
    const up = await db.storage.from(f.bucket || 'os-files').createSignedUploadUrl(f.path);
    if (up.error || !up.data) return NextResponse.json({ error: 'Upload could not start. Please try again.' }, { status: 500, headers: NO_STORE });
    return NextResponse.json({ id: f.id, signedUrl: up.data.signedUrl }, { headers: NO_STORE });
  }

  if (action === 'file_done') {
    const id = str(body.id, 40);
    if (!UUID.test(id)) return NextResponse.json({ error: 'This link is not complete. Please open it again from the message we sent you.' }, { status: 400 });
    const { error } = await db.rpc('os_link_file_done', { p_token: token, p_id: id });
    if (error) return NextResponse.json({ error: dbError(error) }, { status: 400, headers: NO_STORE });
    return NextResponse.json({ ok: true }, { headers: NO_STORE });
  }

  if (action === 'help' || action === 'accept_charge' || action === 'decline_charge') {
    const line = str(body.line_id, 40);
    const ticket = str(body.ticket_id, 40);
    const p = {
      note: str(body.note, 1000) || null, kind: str(body.kind, 12) || null, line_id: UUID.test(line) ? line : null,
      ticket_id: UUID.test(ticket) ? ticket : null,
    };
    const { data, error } = await db.rpc('os_link_service', { p_token: token, p_action: action, p });
    if (error) return NextResponse.json({ error: dbError(error) }, { status: 400, headers: NO_STORE });
    return NextResponse.json(data || { ok: true }, { headers: NO_STORE });
  }

  if (!['feedback', 'damage', 'arrive', 'checklist', 'issue', 'done'].includes(action)) {
    return NextResponse.json({ error: 'Unknown action' }, { status: 400 });
  }
  const checklist = Array.isArray(body.checklist)
    ? (body.checklist as unknown[]).slice(0, 40).map((c) => {
      const o = (c && typeof c === 'object' ? c : {}) as Record<string, unknown>;
      return { item: str(o.item, 200), done: o.done === true };
    })
    : undefined;
  const p = {
    rating: str(body.rating, 1) || null, comment: str(body.comment, 1000) || null, note: str(body.note, 1000) || null,
    lat: str(body.lat, 20) || null, lng: str(body.lng, 20) || null, signed_by: str(body.signed_by, 120) || null,
    photo_consent: body.photo_consent === true, ...(checklist ? { checklist } : {}),
  };
  const { data, error } = await db.rpc('os_link_act', { p_token: token, p_action: action, p });
  if (error) return NextResponse.json({ error: dbError(error) }, { status: 400, headers: NO_STORE });
  return NextResponse.json(data || { ok: true }, { headers: NO_STORE });
}
