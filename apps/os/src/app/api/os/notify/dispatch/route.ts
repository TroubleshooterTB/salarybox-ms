// Minimal Stroke OS alert sender: delivers queued phone-push and email alerts from notification_outbox.
//
// Run by a scheduler (Vercel cron every few minutes) with  Authorization: Bearer <CRON_SECRET>.
// In-app alerts never come here: they are written to the bell straight away by os_notify() in the database.
//
// Server settings (never in the browser bundle):
//   SUPABASE_URL / NEXT_PUBLIC_SUPABASE_URL, SUPABASE_SERVICE_ROLE_KEY, CRON_SECRET
//   Push:  VAPID_PUBLIC_KEY, VAPID_PRIVATE_KEY, VAPID_SUBJECT (mailto:…)       — push stays queued until set
//   Email: RESEND_API_KEY, EMAIL_FROM (e.g. "Minimal Stroke OS <alerts@mail.minimalstroke.com>") — same
import { NextRequest, NextResponse } from 'next/server';
import { createClient, type SupabaseClient } from '@supabase/supabase-js';
import webpush from 'web-push';
import { runConnections } from '@/lib/server/connect/jobs';

export const dynamic = 'force-dynamic';
export const maxDuration = 60;

interface Row {
  id: number; event_key: string | null; user_id: string; channel: 'push' | 'email'; title: string; body: string | null;
  link: string | null; urgent: boolean; digest: boolean;
}

const env = (k: string) => process.env[k] || '';
const pushReady = () => !!(env('VAPID_PUBLIC_KEY') && env('VAPID_PRIVATE_KEY') && env('VAPID_SUBJECT'));
const emailReady = () => !!(env('RESEND_API_KEY') && env('EMAIL_FROM'));
const appUrl = () => env('NEXT_PUBLIC_APP_URL') || 'https://salarybox-ms.vercel.app';

async function handle(req: NextRequest) {
  const secret = env('CRON_SECRET');
  if (!secret || req.headers.get('authorization') !== `Bearer ${secret}`) {
    return NextResponse.json({ error: 'Unauthorized' }, { status: 401 });
  }
  const url = env('SUPABASE_URL') || env('NEXT_PUBLIC_SUPABASE_URL');
  const key = env('SUPABASE_SERVICE_ROLE_KEY');
  if (!url || !key) return NextResponse.json({ error: 'Server is missing Supabase settings' }, { status: 500 });
  const db = createClient(url, key, { auth: { persistSession: false, autoRefreshToken: false } });

  // Sales reminders (SLA missed, follow-up overdue, quote expiring), inbox catch-up (AI step timed out,
  // reviews waiting) and late kickoff tasks or design jobs are raised here; their bell alerts appear at once.
  const sweep = await db.rpc('os_sales_sweep');
  const inbox = await db.rpc('os_inbox_sweep');
  const kickoff = await db.rpc('os_kickoff_sweep');
  // Costing: overdue requests escalate (owner + GM, then MD), approved rates and MRP changes take effect on their date.
  const costing = await db.rpc('os_costing_sweep');
  // Purchase: material planning at most once an hour, late purchase orders, stock below its minimum.
  const purchase = await db.rpc('os_purchase_sweep');
  // Outside work: today's list of what to send, and challans past their return date.
  const jobwork = await db.rpc('os_jobwork_sweep');
  // Stores: today's stock count for each plant, and the weekly automatic minimum and maximum levels.
  const stores = await db.rpc('os_stores_sweep');
  // Factory orders: draft job work orders and purchase orders by themselves (each PO still waits for the Purchase Manager).
  const autodraft = await db.rpc('os_factory_autodraft');
  const floor = await db.rpc('os_floor_sweep');
  // Daily plan: re-plan the factory, chase delay messages not sent, machine services due, short-staffed work centres.
  const plan = await db.rpc('os_plan_sweep');
  // Ready orders waiting past the storage limit are flagged to the GM once.
  const storage = await db.rpc('os_dispatch_sweep');
  // Installation jobs for ready orders; planned dates that passed without the customer's sign-off.
  const install = await db.rpc('os_install_sweep');
  const accounts = await db.rpc('os_accounts_sweep');
  // After-sales: late tickets climb the ladder (owner, Operations, GM); yearly care calls on delivery anniversaries.
  const service = await db.rpc('os_service_sweep');
  const exportSweep = await db.rpc('os_export_sweep');
  // Reports: the GM/MD morning brief daily, the weekly pack on Mondays, last month's scorecards on the 1st.
  const misSweep = await db.rpc('os_mis_sweep');
  // Partners: royalty and commissions once paid, held orders that can now go ahead, exclusivity reviews, renewals.
  const partnerSweep = await db.rpc('os_partner_sweep');
  // Partner requests not answered in time go to the GM.
  const partnerRequests = await db.rpc('os_partner_request_sweep');
  // Sales tools: commission worked out on the 2nd, old campaigns stopped, Monday bank-matching reminder.
  const salesTools = await db.rpc('os_sales_tools_sweep');
  // Marketing: consented installation photos to review, referral codes and rewards, monthly nurture on the 1st.
  const marketing = await db.rpc('os_marketing_sweep');
  const hr = await db.rpc('os_hr_sweep');
  // Office: filing deadlines, renewals, returnable gate items, stock against insurance, approval cover from leave.
  const office = await db.rpc('os_office_sweep');
  // Collaborators (architects, designers, builders…) due for a meeting: their owner is reminded.
  const collaborators = await db.rpc('os_collaborator_sweep');
  // Things the MD noticed that are past their time go to the GM once.
  const noticed = await db.rpc('os_noticed_sweep');
  // Saved reports people asked to receive daily, weekly or monthly.
  const reportSweep = await db.rpc('os_report_sweep');
  // Monday: last week's note on why we lose (Sales Head, GM, MD).
  const whyLost = await db.rpc('os_why_lost_sweep');
  // Sent quotes gone quiet: one alert to the salesperson per quiet spell.
  const quiet = await db.rpc('os_quote_quiet_sweep');
  // Sales incentives become payable as customers pay those orders.
  const incentiveRelease = await db.rpc('os_incentive_release_sweep');
  // Reconnect: quiet architects, designers, builders and past buyers put on the sales team's daily list.
  const reconnect = await db.rpc('os_reconnect_refresh');
  // Who now meets the promotion rule (HR and the GM are told once).
  const promotion = await db.rpc('os_promotion_sweep');
  const loyalty = await db.rpc('os_loyalty_sweep');
  const cash = await db.rpc('os_cash_sweep');
  const usage = await db.rpc('os_usage_sweep');
  const times = await db.rpc('os_learned_time_sweep');
  // Issues that sat too long move up; the red zone is checked and the MD and GM alerted on any change.
  const control = await db.rpc('os_control_sweep');
  // Outside services: carrier tracking, calendar invites, mailboxes. Each stays idle until its keys are saved.
  const connections = await runConnections(db).catch((e: Error) => ({ error: e.message }));
  const raised = {
    sales: sweep.error ? { error: sweep.error.message } : sweep.data,
    savedReports: reportSweep.error ? { error: reportSweep.error.message } : reportSweep.data,
    whyLost: whyLost.error ? { error: whyLost.error.message } : whyLost.data,
    quietQuotes: quiet.error ? { error: quiet.error.message } : quiet.data,
    incentiveRelease: incentiveRelease.error ? { error: incentiveRelease.error.message } : incentiveRelease.data,
    reconnect: reconnect.error ? { error: reconnect.error.message } : reconnect.data,
    promotion: promotion.error ? { error: promotion.error.message } : promotion.data,
    loyalty: loyalty.error ? { error: loyalty.error.message } : loyalty.data,
    cash: cash.error ? { error: cash.error.message } : cash.data,
    usage: usage.error ? { error: usage.error.message } : usage.data,
    times: times.error ? { error: times.error.message } : times.data,
    inbox: inbox.error ? { error: inbox.error.message } : inbox.data,
    kickoff: kickoff.error ? { error: kickoff.error.message } : kickoff.data,
    costing: costing.error ? { error: costing.error.message } : costing.data,
    purchase: purchase.error ? { error: purchase.error.message } : purchase.data,
    jobwork: jobwork.error ? { error: jobwork.error.message } : jobwork.data,
    stores: stores.error ? { error: stores.error.message } : stores.data,
    autodraft: autodraft.error ? { error: autodraft.error.message } : autodraft.data,
    floor: floor.error ? { error: floor.error.message } : floor.data,
    plan: plan.error ? { error: plan.error.message } : plan.data,
    storage: storage.error ? { error: storage.error.message } : storage.data,
    install: install.error ? { error: install.error.message } : install.data,
    accounts: accounts.error ? { error: accounts.error.message } : accounts.data,
    service: service.error ? { error: service.error.message } : service.data,
    exports: exportSweep.error ? { error: exportSweep.error.message } : exportSweep.data,
    reports: misSweep.error ? { error: misSweep.error.message } : misSweep.data,
    noticed: noticed.error ? { error: noticed.error.message } : noticed.data,
    partners: partnerSweep.error ? { error: partnerSweep.error.message } : partnerSweep.data,
    partnerRequests: partnerRequests.error ? { error: partnerRequests.error.message } : partnerRequests.data,
    salesTools: salesTools.error ? { error: salesTools.error.message } : salesTools.data,
    marketing: marketing.error ? { error: marketing.error.message } : marketing.data,
    hr: hr.error ? { error: hr.error.message } : hr.data,
    office: office.error ? { error: office.error.message } : office.data,
    collaborators: collaborators.error ? { error: collaborators.error.message } : collaborators.data,
    control: control.error ? { error: control.error.message } : control.data,
    connections,
  };
  // Kept for the System health page: when the daily run last worked and which parts failed.
  await db.rpc('os_job_record', { p_job: 'daily', p_ok: !Object.values(raised).some((v) => v && typeof v === 'object' && 'error' in v), p_result: raised });

  if (!pushReady() && !emailReady()) {
    // Nothing can be delivered yet: leave every alert queued instead of burning its retries.
    return NextResponse.json({ ok: true, sent: 0, raised, note: 'Push and email are not set up yet; alerts stay queued.' });
  }
  if (pushReady()) webpush.setVapidDetails(env('VAPID_SUBJECT'), env('VAPID_PUBLIC_KEY'), env('VAPID_PRIVATE_KEY'));

  const { data, error } = await db.rpc('os_outbox_claim', { p_limit: 200 });
  if (error) return NextResponse.json({ error: error.message }, { status: 500 });
  const rows = (data || []) as Row[];

  // One message per alert, except digests: one message per person and channel.
  const groups = new Map<string, Row[]>();
  for (const r of rows) {
    const g = r.digest ? `${r.user_id}:${r.channel}:digest` : `single:${r.id}`;
    groups.set(g, [...(groups.get(g) || []), r]);
  }

  let sent = 0, retried = 0;
  for (const group of groups.values()) {
    const ids = group.map((r) => r.id);
    const first = group[0];
    try {
      if (first.channel === 'push') {
        if (!pushReady()) throw new Error('Phone push is not set up yet');
        await sendPush(db, first.user_id, group);
      } else {
        if (!emailReady()) throw new Error('Email is not set up yet');
        await sendEmail(db, first.user_id, group);
      }
      await db.rpc('os_outbox_mark', { p_ids: ids, p_ok: true });
      sent += ids.length;
    } catch (e) {
      await db.rpc('os_outbox_mark', { p_ids: ids, p_ok: false, p_error: (e as Error).message });
      retried += ids.length;
    }
  }
  return NextResponse.json({ ok: true, raised, claimed: rows.length, sent, retried });
}

function summary(group: Row[]) {
  if (group.length === 1) return { title: group[0].title, body: group[0].body || '', link: group[0].link || '/' };
  return {
    title: `${group.length} updates`,
    body: group.slice(0, 6).map((r) => `• ${r.title}`).join('\n') + (group.length > 6 ? `\n…and ${group.length - 6} more` : ''),
    link: '/',
  };
}

async function sendPush(db: SupabaseClient, userId: string, group: Row[]) {
  const { data: subs } = await db.from('push_subscriptions').select('id, endpoint, p256dh, auth_key').eq('user_id', userId);
  if (!subs?.length) return;                                       // no phone registered: nothing to deliver
  const m = summary(group);
  const payload = JSON.stringify({ title: m.title, body: m.body, url: m.link, urgent: group.some((r) => r.urgent) });
  let delivered = 0;
  for (const s of subs) {
    try {
      await webpush.sendNotification({ endpoint: s.endpoint, keys: { p256dh: s.p256dh, auth: s.auth_key } }, payload,
        { TTL: 60 * 60 * 24, urgency: group.some((r) => r.urgent) ? 'high' : 'normal' });
      delivered++;
      await db.from('push_subscriptions').update({ last_used_at: new Date().toISOString() }).eq('id', s.id);
    } catch (e) {
      const code = (e as { statusCode?: number }).statusCode;
      if (code === 404 || code === 410) await db.from('push_subscriptions').delete().eq('id', s.id);  // phone unsubscribed
    }
  }
  if (!delivered && subs.length) throw new Error('No registered device accepted the alert');
}

async function sendEmail(db: SupabaseClient, userId: string, group: Row[]) {
  const { data: u } = await db.auth.admin.getUserById(userId);
  const to = u?.user?.email;
  if (!to) return;
  // SalaryBox logins use a generated "<employee id>@minimalstroke.com" address that may not be a real mailbox.
  const { data: p } = await db.from('profiles').select('employee_id').eq('id', userId).maybeSingle();
  const generated = p?.employee_id ? `${String(p.employee_id).toLowerCase().replace(/\s/g, '')}@minimalstroke.com` : '';
  if (to.toLowerCase() === generated) return;
  const m = summary(group);
  const esc = (s: string) => s.replace(/[&<>"]/g, (c) => ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;' }[c]!));
  const html = `<div style="font-family:Manrope,Arial,sans-serif;color:#121316;max-width:560px">
    <p style="font-size:12px;letter-spacing:.08em;text-transform:uppercase;color:#e8452c;margin:0 0 8px">Minimal Stroke OS</p>
    <h2 style="margin:0 0 12px;font-size:18px">${esc(m.title)}</h2>
    <p style="white-space:pre-line;font-size:14px;line-height:1.5">${esc(m.body)}</p>
    <p><a href="${appUrl()}${m.link}" style="background:#121316;color:#fff;padding:8px 14px;border-radius:6px;text-decoration:none;font-size:13px">Open</a></p>
  </div>`;
  const r = await fetch('https://api.resend.com/emails', {
    method: 'POST',
    headers: { Authorization: `Bearer ${env('RESEND_API_KEY')}`, 'Content-Type': 'application/json' },
    body: JSON.stringify({ from: env('EMAIL_FROM'), to: [to], subject: m.title, html, text: `${m.title}\n\n${m.body}` }),
  });
  if (!r.ok) throw new Error(`Email provider: HTTP ${r.status}`);
}

export const GET = handle;   // Vercel cron uses GET
export const POST = handle;
