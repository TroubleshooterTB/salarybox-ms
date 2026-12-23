// Read a photo into form fields: POST { kind: 'card' | 'bill', mime, data (base64) } with Authorization: Bearer <token>.
import { NextRequest, NextResponse } from 'next/server';
import { serviceDb } from '@/lib/server/leadExtract';
import { readImage } from '@/lib/server/readImage';

export const dynamic = 'force-dynamic';
export const maxDuration = 60;

export async function POST(req: NextRequest) {
  const token = (req.headers.get('authorization') || '').replace(/^Bearer\s+/i, '');
  if (!token) return NextResponse.json({ error: 'Sign in first' }, { status: 401 });
  const db = serviceDb();
  if (!db) return NextResponse.json({ error: 'Reading photos is not switched on yet. Please type the details.' }, { status: 503 });
  let body: { kind?: string; mime?: string; data?: string };
  try { body = await req.json(); } catch { return NextResponse.json({ error: 'Bad request' }, { status: 400 }); }
  const kind = body.kind === 'bill' ? 'bill' : body.kind === 'card' ? 'card' : null;
  if (!kind || !body.data || body.data.length > 7_000_000) return NextResponse.json({ error: 'Send one photo under 5 MB' }, { status: 400 });
  const r = await readImage(db, token, kind, body.mime || 'image/jpeg', body.data);
  if (!r.ok) return NextResponse.json({ error: r.error }, { status: r.status });
  return NextResponse.json({ fields: r.fields });
}
