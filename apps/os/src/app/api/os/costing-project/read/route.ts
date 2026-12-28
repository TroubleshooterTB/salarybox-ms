// Read a costing project's files with the AI, in two steps (each fits the server's time limit):
//   POST { id, step: 'extract' }            -> { result }   every page read, batches in parallel
//   POST { id, step: 'review', result }     -> { items, questions }   checked as a whole and loaded into the project
// Authorization: Bearer <token>. Costing access is checked by the database.
import { NextRequest, NextResponse } from 'next/server';
import { serviceDb } from '@/lib/server/leadExtract';
import { extractProject, reviewProject, type ExtractResult } from '@/lib/server/costingReader';

export const dynamic = 'force-dynamic';
export const maxDuration = 300;

export async function POST(req: NextRequest) {
  const token = (req.headers.get('authorization') || '').replace(/^Bearer\s+/i, '');
  if (!token) return NextResponse.json({ error: 'Sign in first' }, { status: 401 });
  const db = serviceDb();
  if (!db) return NextResponse.json({ error: 'The reader is not switched on yet.' }, { status: 503 });
  let body: { id?: string; step?: string; result?: ExtractResult };
  try { body = await req.json(); } catch { return NextResponse.json({ error: 'Bad request' }, { status: 400 }); }
  if (!body.id || !/^[0-9a-f-]{36}$/i.test(body.id)) return NextResponse.json({ error: 'Bad request' }, { status: 400 });
  if (body.step === 'review') {
    if (!body.result || !Array.isArray(body.result.items) || !body.result.overview) return NextResponse.json({ error: 'Bad request' }, { status: 400 });
    const r = await reviewProject(db, token, body.id, body.result);
    if (!r.ok) return NextResponse.json({ error: r.error }, { status: r.status });
    return NextResponse.json({ items: r.items, questions: r.questions });
  }
  const r = await extractProject(db, token, body.id);
  if (!r.ok) return NextResponse.json({ error: r.error }, { status: r.status });
  return NextResponse.json({ result: r.result });
}
