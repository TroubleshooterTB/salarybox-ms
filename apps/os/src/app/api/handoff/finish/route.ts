// "Open Minimal Stroke OS" from SalaryBox, step 2 of 2.
//   POST /api/handoff/finish   { code, device }   -> { token_hash }
// The code must be unused and less than 60 seconds old; it is marked used at once. The answer is a single-use
// sign-in token for that same person, which the page exchanges for a new, separate Minimal Stroke OS sign-in.
// The device came from a signed-in SalaryBox, so this browser is approved as one of the person's devices (GM, 24 Dec
// 2026: "if the device has SalaryBox they should not need device approval"). A blocked device stays blocked.
// Server settings: SUPABASE_SERVICE_ROLE_KEY.
import { NextRequest, NextResponse } from 'next/server';
import { createHash } from 'crypto';
import { serviceDb } from '@/lib/server/leadExtract';

export const dynamic = 'force-dynamic';
const NO_STORE = { 'Cache-Control': 'no-store', 'X-Robots-Tag': 'noindex' };
const fail = (status: number, error: string) => NextResponse.json({ error }, { status, headers: NO_STORE });

export async function POST(req: NextRequest) {
  const body = await req.json().catch(() => null) as { code?: unknown; device?: unknown } | null;
  const device = typeof body?.device === 'string' && body.device.length >= 16 && body.device.length <= 100 ? body.device : '';
  const code = typeof body?.code === 'string' ? body.code.trim() : '';
  if (!/^[A-Za-z0-9_-]{40,60}$/.test(code)) return fail(400, 'This link is not valid. Open it again from SalaryBox.');
  const db = serviceDb();
  if (!db) return fail(500, 'Not set up');

  const now = new Date().toISOString();
  const { data: row } = await db.from('os_login_handoffs').update({ used_at: now })
    .eq('code_hash', createHash('sha256').update(code).digest('hex')).is('used_at', null).gt('expires_at', now)
    .select('user_id').maybeSingle();
  if (!row) return fail(410, 'This link has expired or was already used. Tap “Open Minimal Stroke OS” in SalaryBox again.');

  if (device) {
    const hash = createHash('sha256').update(device).digest('hex');
    const ua = (req.headers.get('user-agent') || '').slice(0, 300);
    const { data: d } = await db.from('os_devices').select('id, status').eq('user_id', row.user_id).eq('device_hash', hash).maybeSingle();
    if (!d) await db.from('os_devices').insert({ user_id: row.user_id, device_hash: hash, user_agent: ua, label: 'Opened from SalaryBox', status: 'approved', decided_at: now });
    else if (d.status === 'pending') await db.from('os_devices').update({ status: 'approved', decided_at: now, last_seen: now }).eq('id', d.id);
  }
  const { data: u } = await db.auth.admin.getUserById(row.user_id);
  const email = u?.user?.email;
  if (!email) return fail(400, 'Your account has no sign-in name. Ask the Super Admin.');
  const { data: link, error } = await db.auth.admin.generateLink({ type: 'magiclink', email });
  const hash = link?.properties?.hashed_token;
  if (error || !hash) return fail(500, 'Could not sign you in. Try again.');
  return NextResponse.json({ token_hash: hash }, { headers: NO_STORE });
}
