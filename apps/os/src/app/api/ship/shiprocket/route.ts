// Shiprocket tracking webhook (Shiprocket → Settings → API → Webhooks: this URL and the token SHIPROCKET_WEBHOOK_TOKEN,
// which Shiprocket sends in the x-api-key header).
import { NextRequest, NextResponse } from 'next/server';
import { serviceDb } from '@/lib/server/leadExtract';
import { env } from '@/lib/server/connect/common';

export const dynamic = 'force-dynamic';

export async function POST(req: NextRequest) {
  const want = env('SHIPROCKET_WEBHOOK_TOKEN');
  if (!want || req.headers.get('x-api-key') !== want) return NextResponse.json({ error: 'bad token' }, { status: 401 });
  const db = serviceDb();
  if (!db) return NextResponse.json({ error: 'not set up' }, { status: 503 });
  const b = await req.json().catch(() => ({})) as { awb?: string | number; current_status?: string; shipment_status?: string; current_timestamp?: string; scans?: { date?: string; activity?: string; location?: string }[] };
  if (!b.awb) return NextResponse.json({ ok: true });
  const scan = b.scans?.[b.scans.length - 1];
  await db.rpc('os_ship_tracking', { p_key: String(b.awb), p_status: b.current_status || b.shipment_status || 'Update',
    p_event: { at: scan?.date || b.current_timestamp || new Date().toISOString(), what: scan?.activity || b.current_status, where: scan?.location || null }, p_url: null });
  return NextResponse.json({ ok: true });
}
