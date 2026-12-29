// One issued invoice of the customer's own order, for printing from their link.
import { NextRequest, NextResponse } from 'next/server';
import { serviceDb } from '@/lib/server/leadExtract';

export const dynamic = 'force-dynamic';
const NO_STORE = { 'Cache-Control': 'no-store', 'X-Robots-Tag': 'noindex' };

export async function GET(_req: NextRequest, { params }: { params: Promise<{ token: string; id: string }> }) {
  const { token, id } = await params;
  if (!/^[0-9a-f]{48}$/.test(token) || !/^[0-9a-f-]{36}$/.test(id)) return NextResponse.json({ error: 'This link could not be found. Please ask us for a new one.' }, { status: 404, headers: NO_STORE });
  const db = serviceDb();
  if (!db) return NextResponse.json({ error: 'This page is not available just now. Please try again later, or call us.' }, { status: 500 });
  const { data, error } = await db.rpc('os_link_invoice', { p_token: token, p_invoice: id });
  if (error || !data) return NextResponse.json({ error: 'Invoice not found' }, { status: 404, headers: NO_STORE });
  return NextResponse.json(data, { headers: NO_STORE });
}
