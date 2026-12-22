// The connection jobs the daily run (and the Connections page) start: carrier tracking, calendar invites, mailboxes,
// Meta ad spend, Google reviews, and emails to customers.
import type { SupabaseClient } from '@supabase/supabase-js';
import { mark } from './common';
import { providerReady, track, type Provider } from './logistics';
import { syncCalendar } from './calendar';
import { pollMailboxes } from './mail';
import { syncMetaSpend } from './meta';
import { syncGoogleReviews } from './reviews';
import { sendCustomerMail } from './customerMail';

export async function trackShipments(db: SupabaseClient) {
  const { data, error } = await db.from('ship_track_queue').select('*').limit(60);
  if (error) return { error: error.message };
  let checked = 0;
  for (const s of (data || []) as { mode: Provider; awb: string | null; provider_order_id: string | null }[]) {
    if (!providerReady(s.mode)) continue;
    const key = s.mode === 'porter' ? s.provider_order_id : (s.awb || s.provider_order_id);
    if (!key) continue;
    try {
      const t = await track(s.mode, key);
      await db.rpc('os_ship_tracking', { p_key: key, p_status: t.status, p_event: t.event, p_url: t.url });
      checked++;
    } catch (e) { await mark(db, s.mode, false, (e as Error).message); }
  }
  return { checked };
}

export async function runConnections(db: SupabaseClient) {
  const [tracking, calendar, mail, adSpend, reviews, customerMail] = await Promise.all([
    trackShipments(db).catch((e: Error) => ({ error: e.message })),
    syncCalendar(db).catch((e: Error) => ({ error: e.message })),
    pollMailboxes(db).catch((e: Error) => ({ error: e.message })),
    syncMetaSpend(db).catch((e: Error) => ({ error: e.message })),
    syncGoogleReviews(db).catch((e: Error) => ({ error: e.message })),
    sendCustomerMail(db).catch((e: Error) => ({ error: e.message })),
  ]);
  return { tracking, calendar, mail, adSpend, reviews, customerMail };
}
