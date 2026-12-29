// Links our staff send to customers, opened with no login (/s/<token>): a designed catalogue, one product, a visiting
// card, the approval page for an order's materials and drawings, a quote's final sizes to approve, or the quotation itself.
//
//   GET  /api/share/<token>                                       what the link shows (pictures as short-lived links)
//   POST /api/share/<token>  { action: 'seen', page?, seconds? }  records a view (the salesperson is told)
//                            { action: 'answer', what: 'materials' | 'drawing' | 'quote', id?, approve, name, note? }
//                            { action: 'pick', lines: [line ids], name, note? }   the customer's choice on a Selection quote
//
// The token is checked in the database against its stored hash. Server settings: SUPABASE_SERVICE_ROLE_KEY.
import { NextRequest, NextResponse } from 'next/server';
import { serviceDb } from '@/lib/server/leadExtract';

export const dynamic = 'force-dynamic';

const TOKEN = /^[0-9a-f]{32}$/;
const UUID = /^[0-9a-f-]{36}$/;
const NO_STORE = { 'Cache-Control': 'no-store', 'X-Robots-Tag': 'noindex' };
const gone = () => NextResponse.json({ error: 'This link has expired. Please ask us for a new one.' }, { status: 404, headers: NO_STORE });
const str = (v: unknown, max = 500) => (typeof v === 'string' ? v.trim().slice(0, max) : '');
const SAFE = /^(This link has expired|Please |Some items|Drawing not found|Unknown)/;
function dbError(e: { message?: string } | null) {
  const m = (e?.message || '').replace(/^.*?ERROR:\s*/, '');
  return SAFE.test(m) ? m : 'Something went wrong. Please try again, or call us.';
}

// A short in-memory limit per link so a page left open cannot flood the views or answers.
const hits = new Map<string, number[]>();
function tooMany(token: string, max: number) {
  const now = Date.now();
  const list = (hits.get(token) || []).filter((t) => now - t < 60_000);
  list.push(now);
  hits.set(token, list);
  return list.length > max;
}

type Json = Record<string, unknown>;

export async function GET(_req: NextRequest, { params }: { params: Promise<{ token: string }> }) {
  const { token } = await params;
  if (!TOKEN.test(token)) return gone();
  const db = serviceDb();
  if (!db) return NextResponse.json({ error: 'This page is not available just now. Please try again later, or call us.' }, { status: 500 });
  const { data, error } = await db.rpc('os_share_view', { p_token: token });
  if (error) return NextResponse.json({ error: dbError(error) }, { status: 500, headers: NO_STORE });
  if (!data) return gone();
  const v = data as { kind: string; by: Json | null; data: Json | null };
  const d = (v.data || {}) as Json;

  // Swap stored picture paths for links valid one hour.
  const sign = async (bucket: string, paths: string[]) => {
    const list = Array.from(new Set(paths.filter(Boolean)));
    if (!list.length) return {} as Record<string, string>;
    const { data: s } = await db.storage.from(bucket).createSignedUrls(list, 3600);
    return Object.fromEntries((s || []).filter((x) => x.signedUrl).map((x) => [x.path as string, x.signedUrl]));
  };
  if (v.kind === 'book') {
    const pages = (d.pages as { image_path: string | null }[]) || [];
    const urls = await sign('os-catalogue', [...pages.map((p) => p.image_path || ''), String(d.pdf_path || '')]);
    d.pages = pages.map((p) => ({ ...p, url: p.image_path ? urls[p.image_path] || null : null }));
    d.pdf_url = d.pdf_path ? urls[String(d.pdf_path)] || null : null;
  } else if (v.kind === 'product') {
    const urls = await sign('os-catalogue', [String(d.image_path || '')]);
    d.url = d.image_path ? urls[String(d.image_path)] || null : null;
  } else if (v.kind === 'approval') {
    const mats = (d.materials as { sets: { choices: { image_path: string | null }[] }[] }[]) || [];
    const swatches = mats.flatMap((m) => m.sets.flatMap((s) => s.choices.map((c) => c.image_path || '')));
    const sw = await sign('os-catalogue', swatches);
    d.materials = mats.map((m) => ({ ...m, sets: m.sets.map((s) => ({ ...s, choices: s.choices.map((c) => ({ ...c, url: c.image_path ? sw[c.image_path] || null : null })) })) }));
    const drawings = (d.drawings as { file_path: string | null }[]) || [];
    const dr = await sign('os-files', drawings.map((x) => x.file_path || ''));
    d.drawings = drawings.map((x) => ({ ...x, url: x.file_path ? dr[x.file_path] || null : null }));
  } else if (v.kind === 'quote' || v.kind === 'offer') {
    type It = { image_path: string | null; own_image_path: string | null; sets: { choices: { image_path: string | null }[] }[] };
    const items = (d.items as It[]) || [];
    const cat = await sign('os-catalogue', [...items.map((i) => i.image_path || ''), ...items.flatMap((i) => i.sets.flatMap((s) => s.choices.map((c) => c.image_path || '')))]);
    const own = await sign('os-files', items.map((i) => i.own_image_path || ''));
    d.items = items.map(({ own_image_path, ...i }) => ({
      ...i, url: (own_image_path && own[own_image_path]) || (i.image_path ? cat[i.image_path] : null) || null,
      sets: i.sets.map((s) => ({ ...s, choices: s.choices.map((c) => ({ ...c, url: c.image_path ? cat[c.image_path] || null : null })) })),
    }));
  }
  return NextResponse.json({ kind: v.kind, by: v.by, data: d }, { headers: NO_STORE });
}

export async function POST(req: NextRequest, { params }: { params: Promise<{ token: string }> }) {
  const { token } = await params;
  if (!TOKEN.test(token)) return gone();
  const db = serviceDb();
  if (!db) return NextResponse.json({ error: 'This page is not available just now. Please try again later, or call us.' }, { status: 500 });
  const body = (await req.json().catch(() => null)) as Json | null;
  if (!body || typeof body !== 'object') return NextResponse.json({ error: 'This link is not complete. Please open it again from the message we sent you.' }, { status: 400 });
  const action = str(body.action, 20);

  if (action === 'seen') {
    if (tooMany(token, 60)) return NextResponse.json({ ok: true }, { headers: NO_STORE });
    const page = Number(body.page);
    const seconds = Number(body.seconds);
    await db.rpc('os_share_track', {
      p_token: token, p_page: Number.isInteger(page) && page > 0 ? page : null,
      p_seconds: Number.isFinite(seconds) ? Math.round(seconds) : 0,
    });
    return NextResponse.json({ ok: true }, { headers: NO_STORE });
  }

  if (action === 'pick') {
    if (tooMany(token, 10)) return NextResponse.json({ error: 'Please wait a minute and try again.' }, { status: 429, headers: NO_STORE });
    const lines = Array.isArray(body.lines) ? (body.lines as unknown[]).map((x) => str(x, 40)).filter((x) => UUID.test(x)).slice(0, 200) : [];
    const { data, error } = await db.rpc('os_offer_pick', { p_token: token, p: { lines, name: str(body.name, 100), note: str(body.note, 1000) || null } });
    if (error) return NextResponse.json({ error: dbError(error) }, { status: 400, headers: NO_STORE });
    return NextResponse.json({ result: data }, { headers: NO_STORE });
  }

  if (action === 'answer') {
    if (tooMany(token, 10)) return NextResponse.json({ error: 'Please wait a minute and try again.' }, { status: 429, headers: NO_STORE });
    const id = str(body.id, 40);
    const p = {
      what: str(body.what, 12), id: UUID.test(id) ? id : null, approve: body.approve === true,
      name: str(body.name, 100), note: str(body.note, 1000) || null,
    };
    const { data, error } = await db.rpc('os_approval_answer', { p_token: token, p });
    if (error) return NextResponse.json({ error: dbError(error) }, { status: 400, headers: NO_STORE });
    return NextResponse.json({ result: data }, { headers: NO_STORE });
  }

  return NextResponse.json({ error: 'Unknown' }, { status: 400, headers: NO_STORE });
}
