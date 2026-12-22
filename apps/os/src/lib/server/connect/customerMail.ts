// Emails to customers who said yes to offers and news: approved broadcasts and the monthly news. Sent through the same
// email service as staff alerts (Resend: RESEND_API_KEY), from MARKETING_EMAIL_FROM (else EMAIL_FROM). Every email has a
// stop link; the daily limit is a setting so the free plan is never exceeded.
import type { SupabaseClient } from '@supabase/supabase-js';
import { call, env, mark } from './common';

export const customerMailReady = () => !!(env('RESEND_API_KEY') && (env('MARKETING_EMAIL_FROM') || env('EMAIL_FROM')));
const appUrl = () => env('NEXT_PUBLIC_APP_URL') || 'https://salarybox-ms.vercel.app';
const esc = (s: string) => s.replace(/&/g, '&amp;').replace(/</g, '&lt;').replace(/>/g, '&gt;');

interface Mail { kind: 'broadcast' | 'nurture'; id: string; to: string; brand: string; subject: string; text: string; stop: string }

export async function sendCustomerMail(db: SupabaseClient, limit = 90) {
  if (!customerMailReady()) return { skipped: 'not set up' };
  const { data, error } = await db.rpc('os_customer_mail_claim', { p_limit: limit });
  if (error) return { error: error.message };
  const from = env('MARKETING_EMAIL_FROM') || env('EMAIL_FROM');
  let sent = 0, failed = 0;
  for (const m of (data || []) as Mail[]) {
    const stop = `${appUrl()}/u/${m.stop}`;
    const html = `<div style="font-family:Arial,sans-serif;font-size:15px;line-height:1.5;color:#121316;max-width:560px">`
      + esc(m.text).replace(/\n/g, '<br>')
      + `<p style="margin-top:32px;font-size:12px;color:#777">You get this because you asked ${esc(m.brand)} for news and offers. `
      + `<a href="${stop}" style="color:#777">Stop these emails</a>.</p></div>`;
    try {
      await call('https://api.resend.com/emails', {
        method: 'POST', headers: { Authorization: `Bearer ${env('RESEND_API_KEY')}`, 'Content-Type': 'application/json' },
        body: JSON.stringify({ from, to: [m.to], subject: m.subject, text: `${m.text}\n\nStop these emails: ${stop}`, html,
          headers: { 'List-Unsubscribe': `<${appUrl()}/api/stop/${m.stop}>`, 'List-Unsubscribe-Post': 'List-Unsubscribe=One-Click' } }),
      });
      await db.rpc('os_customer_mail_done', { p_kind: m.kind, p_id: Number(m.id), p_ok: true }); sent++;
    } catch (e) {
      await db.rpc('os_customer_mail_done', { p_kind: m.kind, p_id: Number(m.id), p_ok: false, p_error: (e as Error).message }); failed++;
    }
  }
  if (sent || failed) await mark(db, 'customer_email', failed === 0, failed ? `${failed} emails did not go` : undefined);
  return { sent, failed };
}
