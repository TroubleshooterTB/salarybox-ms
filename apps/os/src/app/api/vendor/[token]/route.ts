// The vendor's secret link: one purchase order, one outside-work challan or one quote request, opened on the vendor's phone with no login.
//
//   GET  /api/vendor/<token>                         what the vendor sees
//   POST /api/vendor/<token>  { action, ... }        confirm | propose | progress | note | quote | decline
//                             { action: 'file_begin', kind: 'invoice'|'photo'|'quote', filename, mime, size }  -> signed upload URL
//                             { action: 'file_done', id }
//
// The token is checked in the database against its stored hash; the link closes when the document is finished or a new
// link is made. Actions are limited per hour per link in the database. Server settings: SUPABASE_SERVICE_ROLE_KEY.
import { NextRequest, NextResponse } from 'next/server';
import { serviceDb } from '@/lib/server/leadExtract';

export const dynamic = 'force-dynamic';

const TOKEN = /^[0-9a-f]{48}$/;
const NO_STORE = { 'Cache-Control': 'no-store', 'X-Robots-Tag': 'noindex' };
const gone = () => NextResponse.json({ error: 'This link has expired or the work is finished.' }, { status: 404, headers: NO_STORE });
const str = (v: unknown, max = 500) => (typeof v === 'string' ? v.trim().slice(0, max) : '');

// Database messages that are safe to show the vendor; anything else becomes a general message.
const SAFE = /^(This link has expired|Say why|Pick a date|Pick the|Upload a photo|Files can be|Too many|Unknown|File not found|The date|The valid-until|Progress steps|Only|Enter your rate|Check the|Write a message)/;
function dbError(e: { message?: string } | null) {
  const m = (e?.message || '').replace(/^.*?ERROR:\s*/, '');
  return SAFE.test(m) ? m : 'Something went wrong. Please try again, or call us.';
}

export async function GET(_req: NextRequest, { params }: { params: Promise<{ token: string }> }) {
  const { token } = await params;
  if (!TOKEN.test(token)) return gone();
  const db = serviceDb();
  if (!db) return NextResponse.json({ error: 'This page is not available just now. Please try again later, or call us.' }, { status: 500 });
  const { data, error } = await db.rpc('os_vendor_link_view', { p_token: token });
  if (error) return NextResponse.json({ error: dbError(error) }, { status: 500, headers: NO_STORE });
  if (!data) return gone();
  return NextResponse.json(data, { headers: NO_STORE });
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
    const { data, error } = await db.rpc('os_vendor_link_file_begin', {
      p_token: token, p_kind: str(body.kind, 10), p_filename: str(body.filename, 200), p_mime: str(body.mime, 60), p_size: Number.isFinite(size) ? size : null,
    });
    if (error) return NextResponse.json({ error: dbError(error) }, { status: 400, headers: NO_STORE });
    const f = data as { id: string; bucket: string; path: string };
    const up = await db.storage.from(f.bucket || 'os-files').createSignedUploadUrl(f.path);
    if (up.error || !up.data) return NextResponse.json({ error: 'Upload could not start. Please try again.' }, { status: 500, headers: NO_STORE });
    return NextResponse.json({ id: f.id, signedUrl: up.data.signedUrl }, { headers: NO_STORE });
  }

  if (action === 'file_done') {
    const id = str(body.id, 40);
    if (!/^[0-9a-f-]{36}$/.test(id)) return NextResponse.json({ error: 'This link is not complete. Please open it again from the message we sent you.' }, { status: 400 });
    const { error } = await db.rpc('os_vendor_link_file_done', { p_token: token, p_id: id });
    if (error) return NextResponse.json({ error: dbError(error) }, { status: 400, headers: NO_STORE });
    return NextResponse.json({ ok: true }, { headers: NO_STORE });
  }

  if (!['confirm', 'propose', 'progress', 'note', 'quote', 'decline'].includes(action)) return NextResponse.json({ error: 'Unknown action' }, { status: 400 });
  const num = (v: unknown) => (typeof v === 'number' || typeof v === 'string') && String(v).trim() !== '' && Number.isFinite(Number(v)) ? String(Number(v)) : null;
  const day = (v: unknown) => (/^\d{4}-\d{2}-\d{2}$/.test(str(v, 10)) ? str(v, 10) : null);
  const p = action === 'quote'
    ? { rate: num(body.rate), lead_days: num(body.lead_days), min_qty: num(body.min_qty), valid_until: day(body.valid_until), note: str(body.note, 500) || null }
    : { date: day(body.date), note: str(body.note, 500) || null, status: str(body.status, 20) || null };
  const { error } = await db.rpc('os_vendor_link_act', { p_token: token, p_action: action, p });
  if (error) return NextResponse.json({ error: dbError(error) }, { status: 400, headers: NO_STORE });
  return NextResponse.json({ ok: true }, { headers: NO_STORE });
}
