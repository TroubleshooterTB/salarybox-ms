// Figures spoken aloud for a cost sheet: POST { sheet_id, text } with Authorization: Bearer <token>. The text comes from
// the phone's or browser's own speech-to-text (English, Hindi or Marathi). Returns the figures only; nothing is saved.
import { NextRequest, NextResponse } from 'next/server';
import { serviceDb } from '@/lib/server/leadExtract';
import { readSpoken } from '@/lib/server/paperReader';

export const dynamic = 'force-dynamic';
export const maxDuration = 60;

export async function POST(req: NextRequest) {
  const token = (req.headers.get('authorization') || '').replace(/^Bearer\s+/i, '');
  if (!token) return NextResponse.json({ error: 'Sign in first' }, { status: 401 });
  const db = serviceDb();
  if (!db) return NextResponse.json({ error: 'This is not switched on yet.' }, { status: 503 });
  let body: { sheet_id?: string; text?: string };
  try { body = await req.json(); } catch { return NextResponse.json({ error: 'Bad request' }, { status: 400 }); }
  if (!body.sheet_id || !/^[0-9a-f-]{36}$/i.test(body.sheet_id) || typeof body.text !== 'string') return NextResponse.json({ error: 'Bad request' }, { status: 400 });
  const r = await readSpoken(db, token, body.sheet_id, body.text);
  if (!r.ok) return NextResponse.json({ error: r.error }, { status: r.status });
  return NextResponse.json({ figures: r.figures });
}
