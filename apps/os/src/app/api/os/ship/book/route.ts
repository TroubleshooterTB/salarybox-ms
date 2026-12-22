// Book the packed boxes of an order with Shiprocket, Shiprocket Cargo or Porter: POST { order_id, provider, insured? } with the dispatch
// person's sign-in token. The carrier booking is made first, then the shipment is recorded with its ids.
import { NextRequest, NextResponse } from 'next/server';
import { serviceDb } from '@/lib/server/leadExtract';
import { bearer, mark, userDb } from '@/lib/server/connect/common';
import { book, providerReady, type Payload, type Provider } from '@/lib/server/connect/logistics';

export const dynamic = 'force-dynamic';
export const maxDuration = 60;

export async function POST(req: NextRequest) {
  const token = bearer(req);
  if (!token) return NextResponse.json({ error: 'Sign in first' }, { status: 401 });
  const b = await req.json().catch(() => ({}));
  const provider = b.provider as Provider;
  if (!['shiprocket', 'shiprocket_cargo', 'porter'].includes(provider)) return NextResponse.json({ error: 'Pick Shiprocket, Shiprocket Cargo or Porter' }, { status: 400 });
  const db = serviceDb();
  if (!db || !providerReady(provider)) return NextResponse.json({ error: `${provider === 'porter' ? 'Porter' : provider === 'shiprocket_cargo' ? 'Shiprocket Cargo' : 'Shiprocket'} is not connected yet. Book in their app and type the booking id here.` }, { status: 503 });
  const udb = userDb(token);
  const { data: payload, error } = await udb.rpc('os_ship_payload', { p_order: b.order_id });
  if (error) return NextResponse.json({ error: error.message }, { status: 400 });
  let bk;
  try { bk = await book(provider, payload as Payload); await mark(db, provider, true); }
  catch (e) { await mark(db, provider, false, (e as Error).message); return NextResponse.json({ error: `${provider} did not take the booking: ${(e as Error).message}` }, { status: 502 }); }
  const { data: shipId, error: e2 } = await udb.rpc('os_shipment_book', { p_order: b.order_id, p_mode: provider, p_carrier: bk.carrier, p_ref: bk.awb || bk.provider_order_id,
    p_vehicle: bk.vehicle ?? null, p_driver: bk.driver ?? null, p_driver_phone: bk.driver_phone ?? null, p_freight: bk.freight, p_insured: !!b.insured });
  if (e2) return NextResponse.json({ error: `Booked with ${provider} (${bk.awb || bk.provider_order_id}) but not saved here: ${e2.message}. Type it in by hand.` }, { status: 500 });
  await db.rpc('os_ship_provider_set', { p_shipment: shipId, p_provider_order: bk.provider_order_id, p_awb: bk.awb, p_url: bk.tracking_url });
  return NextResponse.json({ shipment_id: shipId, ...bk });
}
