// Google sign-in for the server: GOOGLE_CLIENT_ID and GOOGLE_CLIENT_SECRET (one Google Cloud OAuth client), and a
// refresh token per Google account: GOOGLE_CALENDAR_REFRESH_TOKEN for the calendar, and one per Gmail mailbox.
import { call, env } from './common';

const cache = new Map<string, { t: string; until: number }>();
export const googleReady = (refreshEnv: string) => !!(env('GOOGLE_CLIENT_ID') && env('GOOGLE_CLIENT_SECRET') && env(refreshEnv));

export async function googleToken(refreshEnv: string): Promise<string> {
  const hit = cache.get(refreshEnv);
  if (hit && hit.until > Date.now() + 60e3) return hit.t;
  const r = await call<{ access_token: string; expires_in: number }>('https://oauth2.googleapis.com/token', {
    method: 'POST', headers: { 'Content-Type': 'application/x-www-form-urlencoded' },
    body: new URLSearchParams({ client_id: env('GOOGLE_CLIENT_ID'), client_secret: env('GOOGLE_CLIENT_SECRET'), refresh_token: env(refreshEnv), grant_type: 'refresh_token' }),
  });
  cache.set(refreshEnv, { t: r.access_token, until: Date.now() + r.expires_in * 1000 });
  return r.access_token;
}
