// The stop link at the bottom of every message to customers (/u/<token>): no more offers or news.
//   POST /api/stop/<token>   turns marketing messages off for that customer
// The token is checked in the database against its stored hash. Server settings: SUPABASE_SERVICE_ROLE_KEY.
import { NextRequest, NextResponse } from 'next/server';
import { serviceDb } from '@/lib/server/leadExtract';

export const dynamic = 'force-dynamic';
const NO_STORE = { 'Cache-Control': 'no-store', 'X-Robots-Tag': 'noindex' };

export async function POST(_req: NextRequest, { params }: { params: Promise<{ token: string }> }) {
  const { token } = await params;
  if (!/^[0-9a-f]{32}$/.test(token)) return NextResponse.json({ ok: false }, { status: 404, headers: NO_STORE });
  const db = serviceDb();
  if (!db) return NextResponse.json({ ok: false }, { status: 500, headers: NO_STORE });
  const { data, error } = await db.rpc('os_marketing_stop', { p_token: token });
  if (error) return NextResponse.json({ ok: false }, { status: 500, headers: NO_STORE });
  return NextResponse.json({ ok: !!data }, { status: data ? 200 : 404, headers: NO_STORE });
}
