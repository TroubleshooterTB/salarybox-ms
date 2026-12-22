// Connect a person's own Google Calendar: POST with their sign-in token; returns Google's consent address to open.
// Server settings: GOOGLE_CLIENT_ID, GOOGLE_CLIENT_SECRET, GOOGLE_TOKEN_KEY; the OAuth client must list
// <app address>/api/os/connect/google/callback as an allowed redirect.
import { NextRequest, NextResponse } from 'next/server';
import { bearer, env, userDb } from '@/lib/server/connect/common';
import { personalReady } from '@/lib/server/connect/calendar';
import { redirectUri, stateFor } from '@/lib/server/connect/secret';

export const dynamic = 'force-dynamic';

export async function POST(req: NextRequest) {
  const token = bearer(req);
  if (!token) return NextResponse.json({ error: 'Sign in first' }, { status: 401 });
  if (!personalReady()) return NextResponse.json({ error: 'Google is not set up on the server yet. Ask the Super Admin.' }, { status: 503 });
  const { data: u, error } = await userDb(token).auth.getUser(token);
  if (error || !u.user) return NextResponse.json({ error: 'Sign in again' }, { status: 401 });
  const q = new URLSearchParams({
    client_id: env('GOOGLE_CLIENT_ID'), redirect_uri: redirectUri(req), response_type: 'code', access_type: 'offline', prompt: 'consent',
    include_granted_scopes: 'true', scope: 'openid email https://www.googleapis.com/auth/calendar.events', state: stateFor(u.user.id),
    login_hint: u.user.email || '',
  });
  return NextResponse.json({ url: `https://accounts.google.com/o/oauth2/v2/auth?${q}` });
}
