// Read a photo of the Cost Accountant's working paper: POST { sheet_id, bucket, path } with Authorization: Bearer <token>.
// Returns the figures only; nothing is saved. Costing access is checked by the database.
import { NextRequest, NextResponse } from 'next/server';
import { serviceDb } from '@/lib/server/leadExtract';
import { readPaper } from '@/lib/server/paperReader';

export const dynamic = 'force-dynamic';
export const maxDuration = 120;

export async function POST(req: NextRequest) {
  const token = (req.headers.get('authorization') || '').replace(/^Bearer\s+/i, '');
  if (!token) return NextResponse.json({ error: 'Sign in first' }, { status: 401 });
  const db = serviceDb();
  if (!db) return NextResponse.json({ error: 'Reading papers is not switched on yet.' }, { status: 503 });
  let body: { sheet_id?: string; bucket?: string; path?: string };
  try { body = await req.json(); } catch { return NextResponse.json({ error: 'Bad request' }, { status: 400 }); }
  if (!body.sheet_id || !/^[0-9a-f-]{36}$/i.test(body.sheet_id) || !body.bucket || !body.path) return NextResponse.json({ error: 'Bad request' }, { status: 400 });
  const r = await readPaper(db, token, body.sheet_id, body.bucket, body.path);
  if (!r.ok) return NextResponse.json({ error: r.error }, { status: r.status });
  return NextResponse.json({ figures: r.figures });
}
