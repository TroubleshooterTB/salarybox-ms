// Make a Razorpay payment link for an order: POST { order_id, kind: 'advance'|'balance'|'other', amount? } with the
// person's sign-in token. The database checks who may ask and how much is still due; Razorpay texts and emails the link.
import { NextRequest, NextResponse } from 'next/server';
import { serviceDb } from '@/lib/server/leadExtract';
import { bearer, mark, userDb } from '@/lib/server/connect/common';
import { createLink, razorpayReady, type LinkRequest } from '@/lib/server/connect/razorpay';

export const dynamic = 'force-dynamic';

export async function POST(req: NextRequest) {
  const token = bearer(req);
  if (!token) return NextResponse.json({ error: 'Sign in first' }, { status: 401 });
  const db = serviceDb();
  if (!db || !razorpayReady()) return NextResponse.json({ error: 'Razorpay is not connected yet. Share the UPI QR or bank details for now.' }, { status: 503 });
  const b = await req.json().catch(() => ({}));
  const { data, error } = await userDb(token).rpc('os_paylink_request', { p_order: b.order_id, p_kind: b.kind || 'balance', p_amount: b.amount ?? null });
  if (error) return NextResponse.json({ error: error.message }, { status: 400 });
  const r = data as LinkRequest;
  try {
    const link = await createLink(r);
    await db.rpc('os_paylink_created', { p_id: r.id, p_rzp_id: link.id, p_url: link.short_url, p_expires: new Date(link.expire_by * 1000).toISOString() });
    await mark(db, 'razorpay', true);
    return NextResponse.json({ id: r.id, url: link.short_url, amount: r.amount });
  } catch (e) {
    await db.rpc('os_paylink_created', { p_id: r.id, p_rzp_id: null, p_url: null, p_expires: null, p_error: (e as Error).message });
    await mark(db, 'razorpay', false, (e as Error).message);
    return NextResponse.json({ error: 'Razorpay did not make the link: ' + (e as Error).message }, { status: 502 });
  }
}
