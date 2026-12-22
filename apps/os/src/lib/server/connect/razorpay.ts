// Razorpay payment links. Settings: RAZORPAY_KEY_ID, RAZORPAY_KEY_SECRET, RAZORPAY_WEBHOOK_SECRET.
// Card and cardless EMI are offered on the link page when they are switched on in the Razorpay account.
import crypto from 'crypto';
import { call, env } from './common';

const API = 'https://api.razorpay.com/v1';
export const razorpayReady = () => !!(env('RAZORPAY_KEY_ID') && env('RAZORPAY_KEY_SECRET'));
const auth = () => 'Basic ' + Buffer.from(`${env('RAZORPAY_KEY_ID')}:${env('RAZORPAY_KEY_SECRET')}`).toString('base64');

export interface LinkRequest { id: string; amount: number; order_number: string; customer: string | null; phone: string | null; email: string | null; brand: string | null; expire_days: number }

export async function createLink(r: LinkRequest): Promise<{ id: string; short_url: string; expire_by: number }> {
  const expire_by = Math.floor(Date.now() / 1000) + Math.max(1, r.expire_days) * 86400;
  const phone = (r.phone || '').replace(/\D/g, '').slice(-10);
  return call(`${API}/payment_links`, {
    method: 'POST',
    headers: { Authorization: auth(), 'Content-Type': 'application/json' },
    body: JSON.stringify({
      amount: Math.round(r.amount * 100), currency: 'INR', accept_partial: false, expire_by,
      reference_id: r.id.replace(/-/g, '').slice(0, 40),
      description: `${r.brand || 'Minimal Stroke'} · ${r.order_number}`.slice(0, 2048),
      customer: { name: r.customer || undefined, contact: phone ? `+91${phone}` : undefined, email: r.email || undefined },
      notify: { sms: !!phone, email: !!r.email }, reminder_enable: true,
      notes: { erp_link: r.id, order: r.order_number },
    }),
  });
}
export async function cancelLink(id: string) {
  return call(`${API}/payment_links/${encodeURIComponent(id)}/cancel`, { method: 'POST', headers: { Authorization: auth() } });
}
/** Razorpay signs the raw webhook body with the webhook secret (HMAC SHA-256, hex). */
export function webhookOk(raw: string, signature: string | null) {
  const secret = env('RAZORPAY_WEBHOOK_SECRET');
  if (!secret || !signature) return false;
  const want = crypto.createHmac('sha256', secret).update(raw).digest('hex');
  return want.length === signature.length && crypto.timingSafeEqual(Buffer.from(want), Buffer.from(signature));
}
