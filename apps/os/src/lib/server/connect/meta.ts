// Meta ad spend into campaign returns: once a day, the last 7 days of spend per Meta campaign. Server settings:
// META_ADS_TOKEN (a system-user token with ads_read from Meta Business Settings) and META_AD_ACCOUNT_IDS (one or more
// ad account numbers, comma separated). A Meta campaign joins ours when our campaign code appears in its name.
import type { SupabaseClient } from '@supabase/supabase-js';
import { call, env, mark } from './common';

const V = 'v21.0';
export const metaReady = () => !!(env('META_ADS_TOKEN') && env('META_AD_ACCOUNT_IDS'));

interface Insight { campaign_id: string; campaign_name: string; date_start: string; spend: string }

export async function syncMetaSpend(db: SupabaseClient, days = 7) {
  if (!metaReady()) return { skipped: 'not set up' };
  const rows: { campaign_id: string; campaign_name: string; date: string; spend: string }[] = [];
  try {
    for (const acct of env('META_AD_ACCOUNT_IDS').split(',').map((s) => s.trim().replace(/^act_/, '')).filter(Boolean)) {
      const q = new URLSearchParams({ level: 'campaign', fields: 'campaign_id,campaign_name,spend', time_increment: '1',
        date_preset: days <= 7 ? 'last_7d' : 'last_30d', limit: '500', access_token: env('META_ADS_TOKEN') });
      let url: string | null = `https://graph.facebook.com/${V}/act_${acct}/insights?${q}`;
      for (let page = 0; url && page < 20; page++) {
        const r: { data: Insight[]; paging?: { next?: string } } = await call(url);
        for (const d of r.data || []) rows.push({ campaign_id: d.campaign_id, campaign_name: d.campaign_name, date: d.date_start, spend: d.spend });
        url = r.paging?.next || null;
      }
    }
    const { data, error } = await db.rpc('os_meta_spend_import', { p_rows: rows });
    if (error) throw new Error(error.message);
    await mark(db, 'meta_ads', true);
    return data;
  } catch (e) { await mark(db, 'meta_ads', false, (e as Error).message); return { error: (e as Error).message }; }
}
