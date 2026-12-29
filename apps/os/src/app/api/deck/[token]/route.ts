// A project presentation our salesperson sent to a client, opened with no login (/d/<token>).
//   GET  /api/deck/<token>[?seen=1]                       the slides (pictures as links valid one hour); seen=1 counts a visit
//   POST /api/deck/<token>  { picks: {area: option}, name, note? }   the client's choice of one option per area
// The token is checked in the database against its stored hash. Server settings: SUPABASE_SERVICE_ROLE_KEY.
import { NextRequest, NextResponse } from 'next/server';
import { serviceDb } from '@/lib/server/leadExtract';
import { type Deck, deckPaths } from '@/lib/presentation';

export const dynamic = 'force-dynamic';

const TOKEN = /^[0-9a-f]{32}$/;
const UUID = /^[0-9a-f-]{36}$/;
const NO_STORE = { 'Cache-Control': 'no-store', 'X-Robots-Tag': 'noindex' };
const gone = () => NextResponse.json({ error: 'This link has expired. Please ask us for a new one.' }, { status: 404, headers: NO_STORE });
const str = (v: unknown, max = 500) => (typeof v === 'string' ? v.trim().slice(0, max) : '');
const SAFE = /^(This link has expired|Please )/;

const hits = new Map<string, number[]>();
function tooMany(key: string, max: number) {
  const now = Date.now();
  const list = (hits.get(key) || []).filter((t) => now - t < 60_000);
  list.push(now);
  hits.set(key, list);
  return list.length > max;
}

export async function GET(req: NextRequest, { params }: { params: Promise<{ token: string }> }) {
  const { token } = await params;
  if (!TOKEN.test(token)) return gone();
  if (tooMany('g' + token, 60)) return NextResponse.json({ error: 'Please wait a minute and try again.' }, { status: 429, headers: NO_STORE });
  const db = serviceDb();
  if (!db) return NextResponse.json({ error: 'This page is not available just now. Please try again later, or call us.' }, { status: 500 });
  const seen = req.nextUrl.searchParams.get('seen') === '1';
  const { data, error } = await db.rpc('os_pres_public', { p_token: token, p_seen: seen });
  if (error) return NextResponse.json({ error: 'Something went wrong. Please try again, or call us.' }, { status: 500, headers: NO_STORE });
  if (!data) return gone();
  const deck = data as Deck;
  const { files, catalogue } = deckPaths(deck);
  const urls: Record<string, string> = {};
  for (const [bucket, list] of [['os-files', files], ['os-catalogue', catalogue]] as const) {
    if (!list.length) continue;
    const { data: s } = await db.storage.from(bucket).createSignedUrls(list, 3600);
    for (const x of s || []) if (x.signedUrl && x.path) urls[x.path] = x.signedUrl;
  }
  return NextResponse.json({ deck, urls }, { headers: NO_STORE });
}

export async function POST(req: NextRequest, { params }: { params: Promise<{ token: string }> }) {
  const { token } = await params;
  if (!TOKEN.test(token)) return gone();
  if (tooMany('p' + token, 10)) return NextResponse.json({ error: 'Please wait a minute and try again.' }, { status: 429, headers: NO_STORE });
  const db = serviceDb();
  if (!db) return NextResponse.json({ error: 'This page is not available just now. Please try again later, or call us.' }, { status: 500 });
  const body = (await req.json().catch(() => null)) as Record<string, unknown> | null;
  if (!body || typeof body !== 'object') return NextResponse.json({ error: 'This link is not complete. Please open it again from the message we sent you.' }, { status: 400 });
  const raw = (body.picks && typeof body.picks === 'object' ? body.picks : {}) as Record<string, unknown>;
  const picks: Record<string, string> = {};
  for (const [k, v] of Object.entries(raw).slice(0, 100)) { const val = str(v, 40); if (UUID.test(k) && UUID.test(val)) picks[k] = val; }
  const { data, error } = await db.rpc('os_pres_pick', { p_token: token, p: { picks, name: str(body.name, 100), note: str(body.note, 1000) || null } });
  if (error) {
    const m = (error.message || '').replace(/^.*?ERROR:\s*/, '');
    return NextResponse.json({ error: SAFE.test(m) ? m : 'Something went wrong. Please try again, or call us.' }, { status: 400, headers: NO_STORE });
  }
  return NextResponse.json({ result: data }, { headers: NO_STORE });
}
