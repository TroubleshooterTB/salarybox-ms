// Photo to product: POST { mime, data (base64) } with Authorization: Bearer <token>. Returns what the item is and the
// closest catalogue products; the salesperson picks one.
import { NextRequest, NextResponse } from 'next/server';
import { serviceDb } from '@/lib/server/leadExtract';
import { photoProduct } from '@/lib/server/photoProduct';

export const dynamic = 'force-dynamic';
export const maxDuration = 60;

export async function POST(req: NextRequest) {
  const token = (req.headers.get('authorization') || '').replace(/^Bearer\s+/i, '');
  if (!token) return NextResponse.json({ error: 'Sign in first' }, { status: 401 });
  const db = serviceDb();
  if (!db) return NextResponse.json({ error: 'Finding products from a photo is not switched on yet. Search by name instead.' }, { status: 503 });
  let body: { mime?: string; data?: string };
  try { body = await req.json(); } catch { return NextResponse.json({ error: 'Bad request' }, { status: 400 }); }
  if (!body.data || body.data.length > 7_000_000) return NextResponse.json({ error: 'Send one photo under 5 MB' }, { status: 400 });
  const r = await photoProduct(db, token, body.mime || 'image/jpeg', body.data);
  if (!r.ok) return NextResponse.json({ error: r.error }, { status: r.status });
  return NextResponse.json({ look: r.look, products: r.products });
}
