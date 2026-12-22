// Cancel an open payment link: POST { id } with the person's sign-in token.
import { NextRequest, NextResponse } from 'next/server';
import { bearer, userDb } from '@/lib/server/connect/common';
import { cancelLink, razorpayReady } from '@/lib/server/connect/razorpay';

export const dynamic = 'force-dynamic';

export async function POST(req: NextRequest) {
  const token = bearer(req);
  if (!token) return NextResponse.json({ error: 'Sign in first' }, { status: 401 });
  const b = await req.json().catch(() => ({}));
  const { data, error } = await userDb(token).rpc('os_paylink_cancel', { p_id: b.id });
  if (error) return NextResponse.json({ error: error.message }, { status: 400 });
  if (data && razorpayReady()) await cancelLink(String(data)).catch(() => null);   // already paid or expired there: ours stays cancelled
  return NextResponse.json({ ok: true });
}
