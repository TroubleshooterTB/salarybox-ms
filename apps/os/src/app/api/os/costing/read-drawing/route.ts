// Frame members from a drawing for a cost sheet: POST { sheet_id, bucket, path, page?, hint? } with Authorization: Bearer
// <token>. Returns the members only (no weights, nothing saved); the screen works out the kilograms.
import { NextRequest, NextResponse } from 'next/server';
import { serviceDb } from '@/lib/server/leadExtract';
import { readDrawing } from '@/lib/server/drawingWeight';

export const dynamic = 'force-dynamic';
export const maxDuration = 180;

export async function POST(req: NextRequest) {
  const token = (req.headers.get('authorization') || '').replace(/^Bearer\s+/i, '');
  if (!token) return NextResponse.json({ error: 'Sign in first' }, { status: 401 });
  const db = serviceDb();
  if (!db) return NextResponse.json({ error: 'This is not switched on yet.' }, { status: 503 });
  let b: { sheet_id?: string; bucket?: string; path?: string; page?: number | null; hint?: string };
  try { b = await req.json(); } catch { return NextResponse.json({ error: 'Bad request' }, { status: 400 }); }
  if (!b.sheet_id || !/^[0-9a-f-]{36}$/i.test(b.sheet_id) || !b.bucket || !b.path) return NextResponse.json({ error: 'Bad request' }, { status: 400 });
  const page = typeof b.page === 'number' && b.page > 0 ? Math.floor(b.page) : null;
  const r = await readDrawing(db, token, b.sheet_id, { bucket: b.bucket, path: b.path, page }, typeof b.hint === 'string' ? b.hint : '');
  if (!r.ok) return NextResponse.json({ error: r.error }, { status: r.status });
  return NextResponse.json({ drawing: r.drawing });
}
