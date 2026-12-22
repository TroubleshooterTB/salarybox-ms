// Disconnect a person's own Google Calendar: their sign-in is removed (and given back to Google).
import { NextRequest, NextResponse } from 'next/server';
import { serviceDb } from '@/lib/server/leadExtract';
import { bearer, userDb } from '@/lib/server/connect/common';
import { open } from '@/lib/server/connect/secret';

export const dynamic = 'force-dynamic';

export async function POST(req: NextRequest) {
  const token = bearer(req);
  if (!token) return NextResponse.json({ error: 'Sign in first' }, { status: 401 });
  const udb = userDb(token);
  const { data: u } = await udb.auth.getUser(token);
  const db = serviceDb();
  if (u?.user && db) {
    const { data } = await db.from('user_google_accounts').select('token_enc').eq('user_id', u.user.id).maybeSingle();
    if (data?.token_enc) {
      try { await fetch(`https://oauth2.googleapis.com/revoke?token=${encodeURIComponent(open(data.token_enc))}`, { method: 'POST' }); } catch { /* already gone */ }
    }
  }
  const { error } = await udb.rpc('os_google_account_drop');
  if (error) return NextResponse.json({ error: error.message }, { status: 400 });
  return NextResponse.json({ ok: true });
}
