// Fill the quote request form from spoken words: POST { words } with Authorization: Bearer <token>.
import { NextRequest, NextResponse } from 'next/server';
import { serviceDb } from '@/lib/server/leadExtract';
import { readBrief } from '@/lib/server/quoteBrief';

export const dynamic = 'force-dynamic';
export const maxDuration = 60;

export async function POST(req: NextRequest) {
  const token = (req.headers.get('authorization') || '').replace(/^Bearer\s+/i, '');
  if (!token) return NextResponse.json({ error: 'Sign in first' }, { status: 401 });
  const db = serviceDb();
  if (!db) return NextResponse.json({ error: 'Not switched on yet. Please fill the form.' }, { status: 503 });
  let body: { words?: string };
  try { body = await req.json(); } catch { return NextResponse.json({ error: 'Bad request' }, { status: 400 }); }
  const words = (body.words || '').trim();
  if (words.length < 5) return NextResponse.json({ error: 'Say a little more first' }, { status: 400 });
  const r = await readBrief(db, token, words);
  if (!r.ok) return NextResponse.json({ error: r.error }, { status: r.status });
  return NextResponse.json({ fields: r.fields, matches: r.matches });
}
