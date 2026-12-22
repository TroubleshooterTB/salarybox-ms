// Google sends the person back here after they allow calendar access. The sign-in is kept encrypted on the server;
// then they return to their My page. Invites still waiting for them go on their calendar on the next run.
import { NextRequest, NextResponse } from 'next/server';
import { serviceDb } from '@/lib/server/leadExtract';
import { call, env } from '@/lib/server/connect/common';
import { seal, stateUser } from '@/lib/server/connect/secret';
import { redirectUri } from '@/lib/server/connect/secret';

export const dynamic = 'force-dynamic';

export async function GET(req: NextRequest) {
  const back = (s: string) => NextResponse.redirect(new URL(`/me?calendar=${s}`, env('NEXT_PUBLIC_APP_URL') || req.nextUrl.origin));
  const code = req.nextUrl.searchParams.get('code');
  const user = stateUser(req.nextUrl.searchParams.get('state') || '');
  if (!code || !user) return back('failed');
  const db = serviceDb();
  if (!db) return back('failed');
  try {
    const t = await call<{ refresh_token?: string; id_token?: string }>('https://oauth2.googleapis.com/token', {
      method: 'POST', headers: { 'Content-Type': 'application/x-www-form-urlencoded' },
      body: new URLSearchParams({ code, client_id: env('GOOGLE_CLIENT_ID'), client_secret: env('GOOGLE_CLIENT_SECRET'), redirect_uri: redirectUri(req), grant_type: 'authorization_code' }),
    });
    if (!t.refresh_token) return back('again');      // Google gives it only with consent; the start route always asks
    const claims = t.id_token ? JSON.parse(Buffer.from(t.id_token.split('.')[1], 'base64url').toString('utf8')) as { email?: string } : {};
    const { error } = await db.from('user_google_accounts').upsert({ user_id: user, email: claims.email || 'Google account', token_enc: seal(t.refresh_token),
      connected_at: new Date().toISOString(), last_error: null, last_error_at: null });
    if (error) return back('failed');
    return back('connected');
  } catch { return back('failed'); }
}
