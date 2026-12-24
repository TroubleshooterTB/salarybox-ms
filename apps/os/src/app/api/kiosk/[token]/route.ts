// The worker tablet at a work centre: opened with its own secret link, no login. Each request carries the worker's badge.
//
//   GET  /api/kiosk/<token>                     tablet name, language, idle seconds (no badge)
//   GET  /api/kiosk/<token>   x-badge: CODE     the worker's jobs
//   POST /api/kiosk/<token>   x-badge: CODE     { action: start | stop | material | problem, ... }
//                                               { action: 'file_begin', problem_id, filename, mime, size } -> signed upload URL
//                                               { action: 'file_done', id }
//
// The token and badge are checked in the database; wrong badges lock the tablet for 10 minutes after 10 tries.
// The tablet never receives pay, rates or other workers' details. Server settings: SUPABASE_SERVICE_ROLE_KEY.
import { NextRequest, NextResponse } from 'next/server';
import { serviceDb } from '@/lib/server/leadExtract';

export const dynamic = 'force-dynamic';

const TOKEN = /^[0-9a-f]{48}$/;
const UUID = /^[0-9a-f-]{36}$/;
const NO_STORE = { 'Cache-Control': 'no-store', 'X-Robots-Tag': 'noindex' };
const gone = () => NextResponse.json({ error: 'This tablet is not set up. Ask the supervisor.' }, { status: 404, headers: NO_STORE });
const str = (v: unknown, max = 500) => (typeof v === 'string' ? v.trim().slice(0, max) : '');
const badgeOf = (req: NextRequest) => (req.headers.get('x-badge') || '').trim().toUpperCase().replace(/[^A-Z0-9]/g, '').slice(0, 20);

// Database messages that are safe to show on the floor; anything else becomes a general message.
const SAFE = /^(Waiting for|Only|Badge not recognised|Too many|Pick|Say|This job card|You are not|File not found|Upload a photo|Files can be|This tablet|This machine|Enter|Pieces)/;
function dbError(e: { message?: string } | null) {
  const m = (e?.message || '').replace(/^.*?ERROR:\s*/, '');
  return SAFE.test(m) ? m : 'Something went wrong. Please try again, or tell the supervisor.';
}

export async function GET(req: NextRequest, { params }: { params: Promise<{ token: string }> }) {
  const { token } = await params;
  if (!TOKEN.test(token)) return gone();
  const db = serviceDb();
  if (!db) return NextResponse.json({ error: 'Not set up' }, { status: 500 });
  const badge = badgeOf(req);
  const { data, error } = await db.rpc('os_kiosk_view', { p_token: token, p_badge: badge || null });
  if (error) return NextResponse.json({ error: dbError(error) }, { status: 400, headers: NO_STORE });
  if (!data) return gone();
  // Pictures for the worker's jobs: the product or line picture and the chosen material swatches, as short-lived links
  const v = data as { open?: { id: string } | null; cards?: { id: string }[] };
  const ids = [...new Set([v.open?.id, ...(v.cards || []).map((c) => c.id)].filter(Boolean) as string[])].slice(0, 60);
  if (badge && ids.length) {
    const { data: pics } = await db.rpc('os_card_pictures', { p_cards: ids });
    const map = (pics || {}) as Record<string, { image: string | null; image_bucket: string; swatches: { slot: string; name: string; code: string | null; image: string | null }[] }>;
    const sign = async (bucket: string, path: string | null) => {
      if (!path) return null;
      const { data: u } = await db.storage.from(bucket).createSignedUrl(path, 3600);
      return u?.signedUrl || null;
    };
    const out: Record<string, { image: string | null; swatches: { name: string; code: string | null; image: string | null }[] }> = {};
    await Promise.all(Object.entries(map).map(async ([id, p]) => {
      out[id] = {
        image: await sign(p.image_bucket || 'os-catalogue', p.image),
        swatches: await Promise.all((p.swatches || []).slice(0, 8).map(async (sw) => ({ name: sw.name, code: sw.code, image: await sign('os-catalogue', sw.image) }))),
      };
    }));
    (data as Record<string, unknown>).pictures = out;
  }
  return NextResponse.json(data, { headers: NO_STORE });
}

export async function POST(req: NextRequest, { params }: { params: Promise<{ token: string }> }) {
  const { token } = await params;
  if (!TOKEN.test(token)) return gone();
  const badge = badgeOf(req);
  if (!badge) return NextResponse.json({ error: 'Badge not recognised' }, { status: 400, headers: NO_STORE });
  const db = serviceDb();
  if (!db) return NextResponse.json({ error: 'Not set up' }, { status: 500 });
  const body = (await req.json().catch(() => null)) as Record<string, unknown> | null;
  if (!body || typeof body !== 'object') return NextResponse.json({ error: 'Bad request' }, { status: 400 });
  const action = str(body.action, 20);

  if (action === 'file_begin') {
    const problem = str(body.problem_id, 40);
    const size = Number(body.size);
    if (!UUID.test(problem)) return NextResponse.json({ error: 'Bad request' }, { status: 400 });
    const { data, error } = await db.rpc('os_kiosk_file_begin', {
      p_token: token, p_badge: badge, p_problem: problem, p_filename: str(body.filename, 200), p_mime: str(body.mime, 60),
      p_size: Number.isFinite(size) ? size : null,
    });
    if (error) return NextResponse.json({ error: dbError(error) }, { status: 400, headers: NO_STORE });
    const f = data as { id: string; bucket: string; path: string };
    const up = await db.storage.from(f.bucket || 'os-files').createSignedUploadUrl(f.path);
    if (up.error || !up.data) return NextResponse.json({ error: 'Upload could not start. Please try again.' }, { status: 500, headers: NO_STORE });
    return NextResponse.json({ id: f.id, signedUrl: up.data.signedUrl }, { headers: NO_STORE });
  }

  if (action === 'file_done') {
    const id = str(body.id, 40);
    if (!UUID.test(id)) return NextResponse.json({ error: 'Bad request' }, { status: 400 });
    const { error } = await db.rpc('os_kiosk_file_done', { p_token: token, p_badge: badge, p_id: id });
    if (error) return NextResponse.json({ error: dbError(error) }, { status: 400, headers: NO_STORE });
    return NextResponse.json({ ok: true }, { headers: NO_STORE });
  }

  if (!['start', 'stop', 'material', 'problem'].includes(action)) return NextResponse.json({ error: 'Unknown action' }, { status: 400 });
  const card = str(body.card_id, 40);
  const machine = str(body.machine_id, 40);
  const num = (v: unknown) => ((typeof v === 'number' || typeof v === 'string') && String(v).trim() !== '' && Number.isFinite(Number(v)) ? String(Number(v)) : null);
  const p = {
    card_id: UUID.test(card) ? card : null, machine_id: UUID.test(machine) ? machine : null, pieces: num(body.pieces), qty: num(body.qty), unit: str(body.unit, 20) || null,
    description: str(body.description, 300) || null, kind: str(body.kind, 20) || null, note: str(body.note, 500) || null,
  };
  // Sent later from a tablet that was offline: the time it really happened (the database checks it is recent).
  const at = typeof body.at === 'string' && !Number.isNaN(Date.parse(body.at)) ? new Date(body.at).toISOString() : null;
  const { data, error } = at && action !== 'problem'
    ? await db.rpc('os_kiosk_act_at', { p_token: token, p_badge: badge, p_action: action, p, p_at: at })
    : await db.rpc('os_kiosk_act', { p_token: token, p_badge: badge, p_action: action, p });
  if (error) return NextResponse.json({ error: dbError(error) }, { status: 400, headers: NO_STORE });
  return NextResponse.json(data ?? { ok: true }, { headers: NO_STORE });
}
