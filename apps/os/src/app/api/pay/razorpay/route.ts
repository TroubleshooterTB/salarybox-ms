// Razorpay webhook (set in Razorpay → Settings → Webhooks: this URL, events payment_link.paid, payment_link.cancelled,
// payment_link.expired, and the same secret as RAZORPAY_WEBHOOK_SECRET). A paid link records a verified payment.
import { NextRequest, NextResponse } from 'next/server';
import { serviceDb } from '@/lib/server/leadExtract';
import { mark } from '@/lib/server/connect/common';
import { webhookOk } from '@/lib/server/connect/razorpay';

export const dynamic = 'force-dynamic';

export async function POST(req: NextRequest) {
  const raw = await req.text();
  if (!webhookOk(raw, req.headers.get('x-razorpay-signature'))) return NextResponse.json({ error: 'bad signature' }, { status: 401 });
  const db = serviceDb();
  if (!db) return NextResponse.json({ error: 'not set up' }, { status: 503 });
  let ev: { event?: string; payload?: { payment_link?: { entity?: { id?: string; status?: string } }; payment?: { entity?: { id?: string; amount?: number; method?: string } } } };
  try { ev = JSON.parse(raw); } catch { return NextResponse.json({ error: 'bad body' }, { status: 400 }); }
  const link = ev.payload?.payment_link?.entity?.id;
  if (!link) return NextResponse.json({ ok: true, ignored: ev.event });
  if (ev.event === 'payment_link.paid') {
    const p = ev.payload?.payment?.entity;
    const { data, error } = await db.rpc('os_paylink_paid', { p_rzp_link: link, p_rzp_payment: p?.id, p_amount_paise: p?.amount, p_method: p?.method ?? null });
    if (error) { await mark(db, 'razorpay', false, error.message); return NextResponse.json({ error: error.message }, { status: 500 }); }   // Razorpay retries
    await mark(db, 'razorpay', true);
    return NextResponse.json(data);
  }
  if (ev.event === 'payment_link.cancelled' || ev.event === 'payment_link.expired') {
    await db.rpc('os_paylink_closed', { p_rzp_link: link, p_status: ev.event.split('.')[1] });
  }
  return NextResponse.json({ ok: true });
}
