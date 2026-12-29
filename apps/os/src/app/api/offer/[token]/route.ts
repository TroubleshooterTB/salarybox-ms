// The job offer link a candidate gets (/o/<token>).
//   GET  /api/offer/<token>    the offer (name, role, yearly salary, joining date, terms)
//   POST /api/offer/<token>    { accept: boolean, name: string, note?: string }  accept or decline with a typed name
// The token is checked in the database against its stored hash. Server settings: SUPABASE_SERVICE_ROLE_KEY.
import { NextRequest, NextResponse } from 'next/server';
import { serviceDb } from '@/lib/server/leadExtract';

export const dynamic = 'force-dynamic';
const NO_STORE = { 'Cache-Control': 'no-store', 'X-Robots-Tag': 'noindex' };
const ok = (t: string) => /^[0-9a-f]{32}$/.test(t);

export async function GET(_req: NextRequest, { params }: { params: Promise<{ token: string }> }) {
  const { token } = await params;
  if (!ok(token)) return NextResponse.json({ error: 'This link has expired.' }, { status: 404, headers: NO_STORE });
  const db = serviceDb();
  if (!db) return NextResponse.json({ error: 'This page is not available just now. Please try again later, or call us.' }, { status: 500, headers: NO_STORE });
  const { data, error } = await db.rpc('os_offer_view', { p_token: token });
  if (error || !data) return NextResponse.json({ error: 'This link has expired.' }, { status: 404, headers: NO_STORE });
  return NextResponse.json(data, { headers: NO_STORE });
}

export async function POST(req: NextRequest, { params }: { params: Promise<{ token: string }> }) {
  const { token } = await params;
  if (!ok(token)) return NextResponse.json({ error: 'This link has expired.' }, { status: 404, headers: NO_STORE });
  const body = await req.json().catch(() => null) as { accept?: boolean; name?: string; note?: string } | null;
  if (!body || typeof body.accept !== 'boolean' || typeof body.name !== 'string' || body.name.length > 120 || (body.note && body.note.length > 1000)) {
    return NextResponse.json({ error: 'Please type your full name.' }, { status: 400, headers: NO_STORE });
  }
  const db = serviceDb();
  if (!db) return NextResponse.json({ error: 'This page is not available just now. Please try again later, or call us.' }, { status: 500, headers: NO_STORE });
  const { error } = await db.rpc('os_offer_answer', { p_token: token, p_accept: body.accept, p_name: body.name, p_note: body.note || null });
  if (error) return NextResponse.json({ error: error.code === 'P0001' ? error.message : 'Your answer could not be saved. Please try again, or call us.' }, { status: 400, headers: NO_STORE });
  return NextResponse.json({ ok: true }, { headers: NO_STORE });
}
