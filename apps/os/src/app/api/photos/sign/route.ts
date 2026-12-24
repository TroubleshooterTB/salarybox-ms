// Catalogue photo links made on the server (product photos, finish swatches): used when the browser's own request
// for links is refused by storage. The person's sign-in is checked and they must be allowed to see the catalogue,
// the same rule as storage; the links are short-lived. Server settings: SUPABASE_SERVICE_ROLE_KEY.
//   POST /api/photos/sign   Authorization: Bearer <sign-in>   { paths: string[] }   -> { urls: { [path]: url } }
import { NextRequest, NextResponse } from 'next/server';
import { serviceDb } from '@/lib/server/leadExtract';

export const dynamic = 'force-dynamic';
const NO_STORE = { 'Cache-Control': 'no-store' };
const fail = (status: number, error: string) => NextResponse.json({ error }, { status, headers: NO_STORE });

export async function POST(req: NextRequest) {
  const token = (req.headers.get('authorization') || '').replace(/^Bearer\s+/i, '').trim();
  if (!token) return fail(401, 'Sign in first');
  const body = await req.json().catch(() => null) as { paths?: unknown } | null;
  const paths = Array.isArray(body?.paths)
    ? [...new Set(body!.paths.filter((p): p is string => typeof p === 'string' && p.length < 300 && !p.includes('..') && !p.startsWith('/')))].slice(0, 200)
    : [];
  if (!paths.length) return NextResponse.json({ urls: {} }, { headers: NO_STORE });
  const db = serviceDb();
  if (!db) return fail(500, 'Not set up');
  const { data: u, error } = await db.auth.getUser(token);
  if (error || !u?.user) return fail(401, 'Sign in again');
  const { data: ok } = await db.rpc('os_has_permission', { p_module: 'catalogue', p_action: 'view', p_user: u.user.id });
  if (!ok) return fail(403, 'No catalogue access');
  const { data } = await db.storage.from('os-catalogue').createSignedUrls(paths, 3600);
  const urls: Record<string, string> = {};
  for (const d of data || []) if (d.signedUrl && d.path) urls[d.path] = d.signedUrl;
  return NextResponse.json({ urls }, { headers: NO_STORE });
}
