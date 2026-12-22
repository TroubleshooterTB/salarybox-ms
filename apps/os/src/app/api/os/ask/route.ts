// Ask the ERP: POST { question } with the person's sign-in token as  Authorization: Bearer <token>.
import { NextRequest, NextResponse } from 'next/server';
import { serviceDb } from '@/lib/server/leadExtract';
import { ask } from '@/lib/server/ask';

export const dynamic = 'force-dynamic';
export const maxDuration = 60;

export async function POST(req: NextRequest) {
  const token = (req.headers.get('authorization') || '').replace(/^Bearer\s+/i, '');
  if (!token) return NextResponse.json({ error: 'Sign in first' }, { status: 401 });
  const db = serviceDb();
  if (!db) return NextResponse.json({ error: 'The server is not set up for this yet' }, { status: 503 });
  let question = '';
  try { question = String((await req.json())?.question || ''); } catch { return NextResponse.json({ error: 'Bad request' }, { status: 400 }); }
  const r = await ask(db, token, question);
  if (!r.ok) return NextResponse.json({ error: r.error }, { status: r.status });
  return NextResponse.json({ answer: r.answer });
}
