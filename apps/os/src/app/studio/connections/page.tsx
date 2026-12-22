'use client';

// Connections: the outside services the ERP talks to (Razorpay, Shiprocket, Porter, Google Calendar, company mailboxes).
// Each stays off until its keys are saved on the server; this page shows which are saved (never the keys themselves),
// when each last worked, the last error, and lets the Super Admin test a connection or run it now.
import { useCallback, useEffect, useState } from 'react';
import { Badge, Button, Card, Field, Input, Notice, PageHeader, Select, Toggle } from '@ms/ui/components';
import { supabase } from '@/lib/supabase';
import { errorText } from '@/lib/os';
import { when } from '@/lib/sales';
import { serverCall } from '@/lib/connect';

interface Status { key: string; enabled: boolean; last_ok_at: string | null; last_error: string | null; last_error_at: string | null }
interface Keys { server: boolean; keys: Record<string, { ready: boolean; webhook?: boolean; maps?: boolean; names: string[] }>; mailboxes: Record<string, boolean> }
interface Box { code: string; name: string; kind: string; address: string; provider: 'gmail' | 'imap'; imap_host: string | null; imap_port: number | null; username: string | null;
  secret_env: string; channel_code: string | null; enabled: boolean; last_ok_at: string | null; last_error: string | null; waiting: number }

const SERVICES: { key: string; name: string; what: string; hook?: string; steps: string }[] = [
  { key: 'razorpay', name: 'Razorpay', what: 'Payment links for advances and balances; a paid link records and verifies the payment by itself.', hook: '/api/pay/razorpay',
    steps: 'Razorpay → Settings → API keys (Key ID and secret). Settings → Webhooks: add the webhook address above with events payment_link.paid, payment_link.cancelled and payment_link.expired, and choose a secret.' },
  { key: 'shiprocket', name: 'Shiprocket', what: 'Book outstation shipments from Dispatch and follow their tracking.', hook: '/api/ship/shiprocket',
    steps: 'Shiprocket → Settings → API → make an API user (email and password). Webhooks: add the webhook address above and a token. Name the pickup place in Shiprocket “Chakan Factory” (or ask the developer to use another name).' },
  { key: 'porter', name: 'Porter', what: 'Book local deliveries from Dispatch and follow the driver.',
    steps: 'Porter gives a business API key on request (Porter for Business). It also needs a Google Maps key to place the pickup and drop on the map.' },
  { key: 'google_calendar', name: 'Google Calendar', what: 'Invites for interviews and customer visits, sent to the people involved.',
    steps: 'Google Cloud → an OAuth client (client id and secret), then sign in once with the company calendar account to get its refresh token. Guests on GoDaddy email get the invite by normal email.' },
];
const KIND: Record<string, string> = { sales: 'Sales enquiries → Inbox', purchase: 'Purchase (vendor quotes and bills)', accounts: 'Accounts (payment advices)', partners: 'Partners (dealer and franchise mail)' };
const BLANK: Partial<Box> = { kind: 'purchase', provider: 'imap', imap_host: 'imap.secureserver.net', imap_port: 993, enabled: false };

export default function ConnectionsPage() {
  const [status, setStatus] = useState<Record<string, Status>>({});
  const [keys, setKeys] = useState<Keys | null>(null);
  const [boxes, setBoxes] = useState<Box[]>([]);
  const [channels, setChannels] = useState<{ code: string; name: string }[]>([]);
  const [edit, setEdit] = useState<Partial<Box> | null>(null);
  const [isNew, setIsNew] = useState(false);
  const [msg, setMsg] = useState<{ tone: 'ok' | 'bad'; text: string } | null>(null);
  const [busy, setBusy] = useState('');
  const origin = typeof window === 'undefined' ? '' : window.location.origin;

  const load = useCallback(async () => {
    const [s, b, c, k] = await Promise.all([
      supabase.from('integration_status_list').select('*'),
      supabase.from('mailbox_list').select('*').order('code'),
      supabase.from('inbox_channels').select('code, name').order('sort'),
      serverCall<Keys>('/api/os/connections', undefined, 'GET'),
    ]);
    if (s.error) setMsg({ tone: 'bad', text: errorText(s.error) });
    setStatus(Object.fromEntries(((s.data as Status[]) || []).map((x) => [x.key, x])));
    setBoxes((b.data as Box[]) || []);
    setChannels((c.data as { code: string; name: string }[]) || []);
    setKeys(k.error ? null : k);
  }, []);
  useEffect(() => { void load(); }, [load]);

  const job = async (body: Record<string, string>, ok: string) => {
    setBusy(JSON.stringify(body)); setMsg(null);
    const r = await serverCall('/api/os/connections', body);
    setBusy('');
    setMsg(r.error ? { tone: 'bad', text: r.error } : { tone: 'ok', text: ok + (Object.keys(r).length ? ` ${JSON.stringify(r)}` : '') });
    void load();
  };
  const saveBox = async () => {
    if (!edit) return;
    const { error } = await supabase.rpc('os_mailbox_save', { p: edit });
    if (error) { setMsg({ tone: 'bad', text: errorText(error) }); return; }
    setMsg({ tone: 'ok', text: 'Mailbox saved.' }); setEdit(null); void load();
  };

  return (
    <>
      <PageHeader title="Connections" subtitle="Outside services the ERP uses. Each stays off until its keys are saved on the server (Vercel → Settings → Environment Variables). Keys are never typed or shown here." />
      {keys && !keys.server && <div className="mb-4"><Notice tone="warn">The server key for the database is not saved yet, so no connection can run.</Notice></div>}
      {!keys && <div className="mb-4"><Notice>Could not ask the server which keys are saved. On the test copy this is normal.</Notice></div>}
      {msg && <div className="mb-4"><Notice tone={msg.tone}>{msg.text}</Notice></div>}

      <div className="grid gap-4 lg:grid-cols-2">
        {SERVICES.map((sv) => {
          const k = keys?.keys[sv.key]; const st = status[sv.key];
          return (
            <Card key={sv.key} title={sv.name} actions={<Badge tone={k?.ready ? (st?.last_error_at && (!st.last_ok_at || st.last_error_at > st.last_ok_at) ? 'bad' : 'ok') : 'neutral'}>
              {k?.ready ? (st?.last_error_at && (!st.last_ok_at || st.last_error_at > st.last_ok_at) ? 'Failing' : 'On') : 'Not set up'}</Badge>}>
              <p className="text-sm">{sv.what}</p>
              <dl className="mt-3 grid grid-cols-[9rem_1fr] gap-1 text-xs">
                <dt className="text-ms-muted">Last worked</dt><dd>{st?.last_ok_at ? when(st.last_ok_at) : 'Never'}</dd>
                {st?.last_error && <><dt className="text-ms-muted">Last error</dt><dd className="text-ms-bad">{st.last_error} ({when(st.last_error_at)})</dd></>}
                <dt className="text-ms-muted">Server settings</dt><dd className="font-mono">{(k?.names || []).join(', ') || '—'}</dd>
                {sv.hook && <><dt className="text-ms-muted">Webhook address</dt><dd><span className="break-all font-mono">{origin}{sv.hook}</span>{k && <span className="block text-ms-muted">{k.webhook ? 'Webhook secret saved' : 'Webhook secret not saved'}</span>}</dd></>}
                {sv.key === 'porter' && k && <><dt className="text-ms-muted">Map key</dt><dd>{k.maps ? 'Saved' : 'Not saved'}</dd></>}
              </dl>
              <p className="mt-3 text-xs text-ms-muted">{sv.steps}</p>
              <div className="mt-3 flex flex-wrap gap-2">
                <Button size="sm" variant="ghost" disabled={!k?.ready || !!busy} onClick={() => job({ job: 'test', code: sv.key }, `${sv.name} answered.`)}>Test</Button>
                {(sv.key === 'shiprocket' || sv.key === 'porter') && <Button size="sm" variant="ghost" disabled={!k?.ready || !!busy} onClick={() => job({ job: 'track' }, 'Tracking checked.')}>Check tracking now</Button>}
                {sv.key === 'google_calendar' && <Button size="sm" variant="ghost" disabled={!k?.ready || !!busy} onClick={() => job({ job: 'calendar' }, 'Invites sent.')}>Send invites now</Button>}
              </div>
            </Card>
          );
        })}
      </div>

      <div className="mt-6">
        <Card title="Company mailboxes" actions={<Button size="sm" onClick={() => { setIsNew(true); setEdit({ ...BLANK }); }}>Add mailbox</Button>}>
          <p className="mb-3 text-sm text-ms-muted">New mail is read at each run. Sales mail becomes an enquiry in the Inbox; purchase, accounts and partner mail waits in that team&apos;s Emails page.
            Google mailboxes use Google sign-in; GoDaddy mailboxes use an app password (GoDaddy → Email & Office → the mailbox → app passwords, or the mailbox password if app passwords are off).</p>
          {boxes.length === 0 && <p className="text-sm text-ms-muted">No mailboxes yet.</p>}
          <div className="grid gap-2">
            {boxes.map((m) => (
              <div key={m.code} className="flex flex-wrap items-center gap-3 rounded-ms border border-ms-line p-3 text-sm">
                <div className="min-w-0 basis-full sm:basis-0 sm:flex-1">
                  <div className="font-semibold">{m.name} <span className="font-normal text-ms-muted">· {m.address}</span></div>
                  <div className="text-xs text-ms-muted">{KIND[m.kind]} · {m.provider === 'gmail' ? 'Google' : `${m.imap_host}`} · setting {m.secret_env}
                    {keys && ` (${keys.mailboxes[m.code] ? 'saved' : 'not saved'})`} · last read {m.last_ok_at ? when(m.last_ok_at) : 'never'}{m.waiting > 0 && ` · ${m.waiting} waiting`}</div>
                  {m.last_error && <div className="text-xs text-ms-bad">{m.last_error}</div>}
                </div>
                <Badge tone={m.enabled ? 'ok' : 'neutral'}>{m.enabled ? 'On' : 'Off'}</Badge>
                <Button size="sm" variant="ghost" disabled={!m.enabled || !!busy} onClick={() => job({ job: 'mail', code: m.code }, 'Mailbox read.')}>Read now</Button>
                <Button size="sm" variant="ghost" onClick={() => { setIsNew(false); setEdit(m); }}>Edit</Button>
              </div>
            ))}
          </div>
          {edit && (
            <div className="mt-4 grid gap-3 border-t border-ms-line pt-4 md:grid-cols-2">
              <Field label="Short code" hint="Small letters and _ only, e.g. purchase"><Input value={edit.code || ''} disabled={!isNew} onChange={(e) => setEdit({ ...edit, code: e.target.value })} /></Field>
              <Field label="Name"><Input value={edit.name || ''} placeholder="Purchase mailbox" onChange={(e) => setEdit({ ...edit, name: e.target.value })} /></Field>
              <Field label="Email address"><Input value={edit.address || ''} placeholder="purchase@minimalstroke.com" onChange={(e) => setEdit({ ...edit, address: e.target.value })} /></Field>
              <Field label="What it is for"><Select value={edit.kind} onChange={(e) => setEdit({ ...edit, kind: e.target.value })}>
                {Object.entries(KIND).map(([k, v]) => <option key={k} value={k}>{v}</option>)}</Select></Field>
              <Field label="Mail is with"><Select value={edit.provider} onChange={(e) => setEdit({ ...edit, provider: e.target.value as Box['provider'] })}>
                <option value="imap">GoDaddy or other (IMAP)</option><option value="gmail">Google Workspace (Gmail)</option></Select></Field>
              {edit.kind === 'sales' && <Field label="Inbox channel"><Select value={edit.channel_code || ''} onChange={(e) => setEdit({ ...edit, channel_code: e.target.value })}>
                <option value="">Pick…</option>{channels.map((c) => <option key={c.code} value={c.code}>{c.name}</option>)}</Select></Field>}
              {edit.provider === 'imap' && <>
                <Field label="Mail server"><Input value={edit.imap_host || ''} onChange={(e) => setEdit({ ...edit, imap_host: e.target.value })} /></Field>
                <Field label="Port"><Input inputMode="numeric" value={String(edit.imap_port ?? 993)} onChange={(e) => setEdit({ ...edit, imap_port: Number(e.target.value) || 993 })} /></Field>
                <Field label="Sign-in name" hint="Usually the email address"><Input value={edit.username || ''} onChange={(e) => setEdit({ ...edit, username: e.target.value })} /></Field>
              </>}
              <Field label="Server setting that holds the password" hint={edit.provider === 'gmail' ? 'Holds the Google refresh token for this mailbox' : 'Holds the app password'}>
                <Input className="font-mono" value={edit.secret_env || ''} placeholder={`MAILBOX_${(edit.code || 'CODE').toUpperCase()}_SECRET`} onChange={(e) => setEdit({ ...edit, secret_env: e.target.value })} /></Field>
              <div className="flex items-center gap-4 md:col-span-2">
                <Toggle checked={!!edit.enabled} onChange={(v) => setEdit({ ...edit, enabled: v })} label="Read this mailbox" />
                <Button onClick={saveBox}>Save mailbox</Button>
                <Button variant="ghost" onClick={() => setEdit(null)}>Close</Button>
              </div>
            </div>
          )}
        </Card>
      </div>
    </>
  );
}
