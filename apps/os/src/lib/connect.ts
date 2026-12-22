// Screens calling the server routes that talk to outside services (Razorpay, carriers, calendar, mailboxes).
import { supabase } from '@/lib/supabase';

export async function serverCall<T = Record<string, unknown>>(path: string, body?: unknown, method: 'GET' | 'POST' = 'POST'): Promise<T & { error?: string }> {
  const { data: s } = await supabase.auth.getSession();
  try {
    const r = await fetch(path, { method, headers: { 'Content-Type': 'application/json', Authorization: `Bearer ${s.session?.access_token || ''}` },
      body: method === 'POST' ? JSON.stringify(body ?? {}) : undefined });
    const j = await r.json().catch(() => ({}));
    return (r.ok ? j : { ...j, error: j.error || `The server answered ${r.status}` }) as T & { error?: string };
  } catch (e) { return { error: (e as Error).message } as T & { error?: string }; }
}

/** After booking or moving an interview or a visit: send the calendar invites now instead of at the daily run. */
export const pushCalendar = () => { void serverCall('/api/os/connections', { job: 'calendar' }); };

export const LINK_STATUS: Record<string, { label: string; tone: 'neutral' | 'ok' | 'warn' | 'bad' }> = {
  requested: { label: 'Making…', tone: 'neutral' }, created: { label: 'Waiting for payment', tone: 'warn' }, paid: { label: 'Paid', tone: 'ok' },
  cancelled: { label: 'Cancelled', tone: 'neutral' }, expired: { label: 'Expired', tone: 'neutral' }, failed: { label: 'Not made', tone: 'bad' },
};
