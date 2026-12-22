// What the Connections page shows: which keys are saved on the server (yes / no only, never the values), each
// connection's last success or error, and buttons to run a job now or test a connection.
import { NextRequest, NextResponse } from 'next/server';
import { serviceDb } from '@/lib/server/leadExtract';
import { bearer, call, env, mark, userDb } from '@/lib/server/connect/common';
import { razorpayReady } from '@/lib/server/connect/razorpay';
import { providerReady } from '@/lib/server/connect/logistics';
import { calendarReady, syncCalendar } from '@/lib/server/connect/calendar';
import { googleToken } from '@/lib/server/connect/google';
import { mailboxReady, pollMailboxes, type Mailbox } from '@/lib/server/connect/mail';
import { trackShipments } from '@/lib/server/connect/jobs';

export const dynamic = 'force-dynamic';
export const maxDuration = 60;

const has = (...k: string[]) => k.every((x) => !!env(x));

async function allowed(token: string) {
  const { data, error } = await userDb(token).from('integration_status_list').select('key').limit(1);
  return !error && (data || []).length > 0;
}

export async function GET(req: NextRequest) {
  const token = bearer(req);
  if (!token || !(await allowed(token))) return NextResponse.json({ error: 'Only the Super Admin and developer see connections' }, { status: 403 });
  const db = serviceDb();
  const { data: boxes } = db ? await db.from('mailboxes').select('code, provider, secret_env') : { data: [] };
  return NextResponse.json({
    server: !!db,
    keys: {
      razorpay: { ready: razorpayReady(), webhook: has('RAZORPAY_WEBHOOK_SECRET'), names: ['RAZORPAY_KEY_ID', 'RAZORPAY_KEY_SECRET', 'RAZORPAY_WEBHOOK_SECRET'] },
      shiprocket: { ready: providerReady('shiprocket'), webhook: has('SHIPROCKET_WEBHOOK_TOKEN'), names: ['SHIPROCKET_EMAIL', 'SHIPROCKET_PASSWORD', 'SHIPROCKET_WEBHOOK_TOKEN'] },
      porter: { ready: providerReady('porter'), maps: has('GOOGLE_MAPS_KEY'), names: ['PORTER_API_KEY', 'GOOGLE_MAPS_KEY'] },
      google_calendar: { ready: calendarReady(), names: ['GOOGLE_CLIENT_ID', 'GOOGLE_CLIENT_SECRET', 'GOOGLE_CALENDAR_REFRESH_TOKEN'] },
    },
    mailboxes: Object.fromEntries(((boxes || []) as Mailbox[]).map((m) => [m.code, mailboxReady(m)])),
  });
}

export async function POST(req: NextRequest) {
  const token = bearer(req);
  if (!token) return NextResponse.json({ error: 'Sign in first' }, { status: 401 });
  const db = serviceDb();
  if (!db) return NextResponse.json({ error: 'The server is not set up for this yet' }, { status: 503 });
  const b = await req.json().catch(() => ({})) as { job?: string; code?: string };
  // Anyone signed in may ask for calendar invites to go out now (screens call this after booking a visit or interview).
  if (b.job === 'calendar') return NextResponse.json(await syncCalendar(db, 15));
  if (!(await allowed(token))) return NextResponse.json({ error: 'Only the Super Admin and developer run connections' }, { status: 403 });
  try {
    if (b.job === 'mail') return NextResponse.json(await pollMailboxes(db, b.code));
    if (b.job === 'track') return NextResponse.json(await trackShipments(db));
    if (b.job === 'test') {
      const k = b.code;
      if (k === 'razorpay') {
        if (!razorpayReady()) throw new Error('Keys not saved');
        await call('https://api.razorpay.com/v1/payment_links?count=1', { headers: { Authorization: 'Basic ' + Buffer.from(`${env('RAZORPAY_KEY_ID')}:${env('RAZORPAY_KEY_SECRET')}`).toString('base64') } });
      } else if (k === 'shiprocket') {
        if (!providerReady('shiprocket')) throw new Error('Keys not saved');
        await call('https://apiv2.shiprocket.in/v1/external/auth/login', { method: 'POST', headers: { 'Content-Type': 'application/json' }, body: JSON.stringify({ email: env('SHIPROCKET_EMAIL'), password: env('SHIPROCKET_PASSWORD') }) });
      } else if (k === 'google_calendar') {
        if (!calendarReady()) throw new Error('Keys not saved');
        await googleToken('GOOGLE_CALENDAR_REFRESH_TOKEN');
      } else if (k === 'porter') {
        if (!providerReady('porter')) throw new Error('Key not saved');
      } else throw new Error('Unknown connection');
      await mark(db, k, true);
      return NextResponse.json({ ok: true });
    }
  } catch (e) {
    if (b.job === 'test' && b.code) await mark(db, b.code, false, (e as Error).message);
    return NextResponse.json({ error: (e as Error).message }, { status: 400 });
  }
  return NextResponse.json({ error: 'Unknown job' }, { status: 400 });
}
