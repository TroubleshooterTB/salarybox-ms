// Google sign-in for the server: GOOGLE_CLIENT_ID and GOOGLE_CLIENT_SECRET (one Google Cloud OAuth client), and a
// refresh token per Google account: each person's own (connected from their My page, kept encrypted), the company
// calendar's GOOGLE_CALENDAR_REFRESH_TOKEN, GOOGLE_BUSINESS_REFRESH_TOKEN for reviews, and one per Gmail mailbox.
import { call, env } from './common';

const cache = new Map<string, { t: string; until: number }>();
export const googleClientReady = () => !!(env('GOOGLE_CLIENT_ID') && env('GOOGLE_CLIENT_SECRET'));
export const googleReady = (refreshEnv: string) => googleClientReady() && !!env(refreshEnv);

/** An access token from a refresh token (cached until shortly before it runs out). */
export async function googleAccess(refresh: string, cacheKey: string): Promise<string> {
  const hit = cache.get(cacheKey);
  if (hit && hit.until > Date.now() + 60e3) return hit.t;
  const r = await call<{ access_token: string; expires_in: number }>('https://oauth2.googleapis.com/token', {
    method: 'POST', headers: { 'Content-Type': 'application/x-www-form-urlencoded' },
    body: new URLSearchParams({ client_id: env('GOOGLE_CLIENT_ID'), client_secret: env('GOOGLE_CLIENT_SECRET'), refresh_token: refresh, grant_type: 'refresh_token' }),
  });
  cache.set(cacheKey, { t: r.access_token, until: Date.now() + r.expires_in * 1000 });
  return r.access_token;
}
export const googleToken = (refreshEnv: string) => googleAccess(env(refreshEnv), `env:${refreshEnv}`);
