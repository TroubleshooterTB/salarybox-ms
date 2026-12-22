// What the Connections page shows: which keys are saved on the server (yes / no only, never the values), each
// connection's last success or error, and buttons to run a job now or test a connection.
import { NextRequest, NextResponse } from 'next/server';
import { serviceDb } from '@/lib/server/leadExtract';
import { bearer, call, env, mark, userDb } from '@/lib/server/connect/common';
import { razorpayReady } from '@/lib/server/connect/razorpay';
import { providerReady } from '@/lib/server/connect/logistics';
import { calendarReady, personalReady, syncCalendar } from '@/lib/server/connect/calendar';
import { metaReady, syncMetaSpend } from '@/lib/server/connect/meta';
import { reviewsReady, syncGoogleReviews } from '@/lib/server/connect/reviews';
import { customerMailReady, sendCustomerMail } from '@/lib/server/connect/customerMail';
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
      shiprocket_cargo: { ready: providerReady('shiprocket_cargo'), names: ['SHIPROCKET_CARGO_TOKEN'] },
      google_calendar: { ready: calendarReady(), personal: personalReady(), names: ['GOOGLE_CLIENT_ID', 'GOOGLE_CLIENT_SECRET', 'GOOGLE_TOKEN_KEY', 'GOOGLE_CALENDAR_REFRESH_TOKEN (optional)'] },
      meta_ads: { ready: metaReady(), names: ['META_ADS_TOKEN', 'META_AD_ACCOUNT_IDS'] },
      google_reviews: { ready: reviewsReady(), names: ['GOOGLE_CLIENT_ID', 'GOOGLE_CLIENT_SECRET', 'GOOGLE_BUSINESS_REFRESH_TOKEN'] },
      customer_email: { ready: customerMailReady(), names: ['RESEND_API_KEY', 'MARKETING_EMAIL_FROM'] },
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
    if (b.job === 'meta') return NextResponse.json(await syncMetaSpend(db, 30));
    if (b.job === 'reviews') return NextResponse.json(await syncGoogleReviews(db));
    if (b.job === 'customer_mail') return NextResponse.json(await sendCustomerMail(db));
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
        if (env('GOOGLE_CALENDAR_REFRESH_TOKEN')) await googleToken('GOOGLE_CALENDAR_REFRESH_TOKEN');
      } else if (k === 'shiprocket_cargo') {
        if (!providerReady('shiprocket_cargo')) throw new Error('Token not saved');
      } else if (k === 'meta_ads') {
        if (!metaReady()) throw new Error('Keys not saved');
        await call(`https://graph.facebook.com/v21.0/me?access_token=${encodeURIComponent(env('META_ADS_TOKEN'))}`);
      } else if (k === 'google_reviews') {
        if (!reviewsReady()) throw new Error('Keys not saved');
        await googleToken('GOOGLE_BUSINESS_REFRESH_TOKEN');
      } else if (k === 'customer_email') {
        if (!customerMailReady()) throw new Error('Keys not saved');
        await call('https://api.resend.com/domains', { headers: { Authorization: `Bearer ${env('RESEND_API_KEY')}` } });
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
