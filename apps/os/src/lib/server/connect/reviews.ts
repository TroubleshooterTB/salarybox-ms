// Google reviews of our showrooms: read new reviews each day and post the replies Marketing approved. Server settings:
// GOOGLE_CLIENT_ID / GOOGLE_CLIENT_SECRET and GOOGLE_BUSINESS_REFRESH_TOKEN (sign in once with the account that manages
// the Business Profiles). Each showroom's location (accounts/…/locations/…) is set on the Connections page.
import type { SupabaseClient } from '@supabase/supabase-js';
import { call, mark } from './common';
import { googleReady, googleToken } from './google';

const TOKEN = 'GOOGLE_BUSINESS_REFRESH_TOKEN';
const API = 'https://mybusiness.googleapis.com/v4';
export const reviewsReady = () => googleReady(TOKEN);
const STARS: Record<string, number> = { ONE: 1, TWO: 2, THREE: 3, FOUR: 4, FIVE: 5 };

interface GReview { name: string; reviewer?: { displayName?: string }; starRating: string; comment?: string; createTime: string; reviewReply?: { comment?: string } }

export async function syncGoogleReviews(db: SupabaseClient) {
  if (!reviewsReady()) return { skipped: 'not set up' };
  try {
    const h = { Authorization: `Bearer ${await googleToken(TOKEN)}`, 'Content-Type': 'application/json' };
    const { data: shops } = await db.from('showrooms').select('id, google_location').not('google_location', 'is', null);
    const rows: Record<string, unknown>[] = [];
    for (const s of (shops || []) as { id: string; google_location: string }[]) {
      const r = await call<{ reviews?: GReview[] }>(`${API}/${s.google_location}/reviews?pageSize=50&orderBy=updateTime%20desc`, { headers: h });
      for (const g of r.reviews || []) rows.push({ external_id: g.name, showroom_id: s.id, reviewer: g.reviewer?.displayName || 'Google user',
        rating: STARS[g.starRating] || null, body: g.comment || null, reviewed_on: g.createTime.slice(0, 10), reply: g.reviewReply?.comment || null });
    }
    const { data: got, error } = await db.rpc('os_google_reviews_import', { p_rows: rows });
    if (error) throw new Error(error.message);
    // Replies written in the ERP go to Google.
    const { data: q } = await db.rpc('os_google_reply_queue');
    let posted = 0;
    for (const x of (q || []) as { id: string; external_id: string; reply: string }[]) {
      try {
        await call(`${API}/${x.external_id}/reply`, { method: 'PUT', headers: h, body: JSON.stringify({ comment: x.reply }) });
        await db.rpc('os_google_reply_done', { p_id: x.id, p_ok: true }); posted++;
      } catch (e) { await db.rpc('os_google_reply_done', { p_id: x.id, p_ok: false, p_error: (e as Error).message }); }
    }
    await mark(db, 'google_reviews', true);
    return { ...(got as object), posted };
  } catch (e) { await mark(db, 'google_reviews', false, (e as Error).message); return { error: (e as Error).message }; }
}
