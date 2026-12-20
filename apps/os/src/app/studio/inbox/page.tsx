'use client';

// Inbox channels: where enquiries come from (website forms, Meta lead ads, WhatsApp, Instagram DMs, forwarded email,
// pasted messages, lists), their defaults, webhook tokens and setup notes; plus the inbox and AI settings.

import { useCallback, useEffect, useState } from 'react';
import { Badge, Button, Card, Field, Input, Notice, PageHeader, Select, Toggle } from '@ms/ui/components';
import { supabase } from '@/lib/supabase';
import { useStudioAccess } from '@/components/studio/StudioShell';
import { errorText } from '@/lib/os';
import { useSalesSettings, ago } from '@/lib/sales';
import { CHANNEL_KIND, type Channel } from '@/lib/inbox';

interface AiSettings { enabled: boolean; model: string; effort: 'low' | 'medium' | 'high'; daily_limit: number }
const MODELS: [string, string][] = [
  ['claude-opus-5-5', 'Claude Opus 5.5 (most accurate)'],
  ['claude-sonnet-5-5', 'Claude Sonnet 5.5 (cheaper)'],
  ['claude-haiku-5-5', 'Claude Haiku 5.5 (cheapest)'],
];
const TOKEN_KINDS = ['webhook', 'email', 'import'];

async function saveSetting(key: string, value: unknown) {
  const { data: u } = await supabase.auth.getUser();
  return supabase.from('os_settings').update({ value, updated_at: new Date().toISOString(), updated_by: u.user?.id ?? null }).eq('key', key);
}

export default function InboxChannelsPage() {
  const access = useStudioAccess();
  const canEdit = access.can('studio.settings', 'edit');
  const settings = useSalesSettings();
  const [channels, setChannels] = useState<Channel[] | null>(null);
  const [open, setOpen] = useState<string | null>(null);
  const [token, setToken] = useState<{ code: string; value: string } | null>(null);
  const [auto, setAuto] = useState(true);
  const [reviewMins, setReviewMins] = useState('30');
  const [ai, setAi] = useState<AiSettings>({ enabled: true, model: 'claude-opus-5-5', effort: 'low', daily_limit: 300 });
  const [aiToday, setAiToday] = useState<number | null>(null);
  const [msg, setMsg] = useState<{ tone: 'ok' | 'bad'; text: string } | null>(null);
  const [add, setAdd] = useState({ code: '', name: '', kind: 'webhook' });
  const report = (e: unknown, ok = 'Saved.') => setMsg(e ? { tone: 'bad', text: errorText(e) } : { tone: 'ok', text: ok });

  const load = useCallback(async () => {
    const [c, s, n] = await Promise.all([
      supabase.from('inbox_channels').select('code, name, kind, source_code, brand_id, segment_code, campaign, is_active, token_hint, token_created_at, config, notes, last_received_at, received_count, sort').order('sort'),
      supabase.from('os_settings').select('key, value').in('key', ['inbox.auto_assign', 'inbox.review_alert_minutes', 'ai.lead_extract']),
      supabase.from('ai_calls').select('id', { count: 'exact', head: true }).eq('feature', 'lead_extract').gte('created_at', new Date(Date.now() - 864e5).toISOString()),
    ]);
    if (c.error) report(c.error);
    setChannels((c.data as Channel[]) || []);
    for (const r of (s.data || []) as { key: string; value: unknown }[]) {
      if (r.key === 'inbox.auto_assign') setAuto(r.value !== false);
      if (r.key === 'inbox.review_alert_minutes') setReviewMins(String(r.value));
      if (r.key === 'ai.lead_extract') setAi((x) => ({ ...x, ...(r.value as AiSettings) }));
    }
    setAiToday(n.count ?? null);
  }, []);
  useEffect(() => { load(); }, [load]);

  const saveChannel = async (c: Channel, patch: Partial<Channel>) => {
    const { error } = await supabase.rpc('os_inbox_channel_save', { p_channel: c.code, p: patch });
    report(error); if (!error) load();
  };
  const newToken = async (c: Channel) => {
    if (c.token_hint && !confirm('Create a new token? The old one stops working at once, so update the website or script too.')) return;
    const { data, error } = await supabase.rpc('os_inbox_channel_token', { p_channel: c.code });
    if (error) return report(error);
    setToken({ code: c.code, value: data as string }); load();
  };
  const addChannel = async () => {
    const { error } = await supabase.rpc('os_inbox_channel_add', { p_code: add.code, p_name: add.name, p_kind: add.kind });
    report(error, 'Channel added. Switch it on and create its token.');
    if (!error) { setAdd({ code: '', name: '', kind: 'webhook' }); load(); }
  };
  const saveInbox = async () => {
    const m = Math.max(5, Math.min(1440, Number(reviewMins) || 30));
    const [a, b, c] = await Promise.all([
      saveSetting('inbox.auto_assign', auto), saveSetting('inbox.review_alert_minutes', m),
      saveSetting('ai.lead_extract', { ...ai, daily_limit: Math.max(0, Math.min(10000, Number(ai.daily_limit) || 0)) }),
    ]);
    report(a.error || b.error || c.error);
  };

  const origin = typeof window !== 'undefined' ? window.location.origin : '';

  return (
    <>
      <PageHeader title="Inbox channels"
        subtitle="Where enquiries come from. Each one lands in Sales → Lead inbox, is read, checked for duplicates and given an owner by the assignment rules." />
      {!canEdit && <div className="mb-4"><Notice>You can view these settings. Only Studio settings editors can change them.</Notice></div>}
      {msg && <div className="mb-4"><Notice tone={msg.tone}>{msg.text}</Notice></div>}
      {token && (
        <div className="mb-4">
          <Card title="New token — copy it now">
            <p className="text-sm">This is shown only once. Only a fingerprint is kept, so if it is lost, create a new one.</p>
            <code className="mt-2 block break-all rounded-ms bg-ms-surface-2 p-3 text-sm">{token.value}</code>
            <div className="mt-2 flex gap-2">
              <Button size="sm" onClick={() => navigator.clipboard?.writeText(token.value)}>Copy</Button>
              <Button size="sm" variant="ghost" onClick={() => setToken(null)}>Done</Button>
            </div>
          </Card>
        </div>
      )}

      <div className="grid gap-5 xl:grid-cols-[1fr_360px]">
        <div className="space-y-3">
          {!channels ? <p className="text-sm text-ms-muted">Loading…</p> : channels.map((c) => (
            <Card key={c.code}>
              <div className="flex flex-wrap items-start justify-between gap-3">
                <div className="min-w-0">
                  <div className="flex items-center gap-2"><span className="font-bold">{c.name}</span><Badge>{CHANNEL_KIND[c.kind] || c.kind}</Badge></div>
                  <div className="text-xs text-ms-muted">
                    {c.received_count} received{c.last_received_at ? ` · last ${ago(c.last_received_at)}` : ''}
                    {TOKEN_KINDS.includes(c.kind) ? (c.token_hint ? ` · token …${c.token_hint}` : ' · no token yet') : ''}
                  </div>
                </div>
                <div className="flex items-center gap-2">
                  <span className="text-xs text-ms-muted">{c.is_active ? 'On' : 'Off'}</span>
                  <Toggle checked={c.is_active} disabled={!canEdit} onChange={(v) => saveChannel(c, { is_active: v })} label={`${c.name} on`} />
                  <Button size="sm" variant="ghost" onClick={() => setOpen(open === c.code ? null : c.code)}>{open === c.code ? 'Close' : 'Set up'}</Button>
                </div>
              </div>
              {open === c.code && (
                <ChannelForm c={c} canEdit={canEdit} settings={settings} origin={origin}
                  onSave={(p) => saveChannel(c, p)} onToken={() => newToken(c)} />
              )}
            </Card>
          ))}
          {canEdit && (
            <Card title="Add a channel">
              <p className="mb-3 text-xs text-ms-muted">For example one website form per brand, so each brand&apos;s enquiries get the right defaults.</p>
              <div className="grid gap-3 sm:grid-cols-[1fr_1.4fr_1fr_auto] sm:items-end">
                <Field label="Code" hint="a–z, 0–9, _"><Input value={add.code} onChange={(e) => setAdd({ ...add, code: e.target.value.toLowerCase().replace(/[^a-z0-9_]/g, '') })} placeholder="website_uj" /></Field>
                <Field label="Name"><Input value={add.name} onChange={(e) => setAdd({ ...add, name: e.target.value })} placeholder="Urban Jula website" /></Field>
                <Field label="Kind">
                  <Select value={add.kind} onChange={(e) => setAdd({ ...add, kind: e.target.value })}>
                    <option value="webhook">Website form</option><option value="email">Forwarded email</option><option value="import">List</option>
                  </Select>
                </Field>
                <Button disabled={!add.code || !add.name} onClick={addChannel}>Add</Button>
              </div>
            </Card>
          )}
        </div>

        <div className="space-y-4">
          <Card title="Inbox">
            <div className="space-y-3">
              <label className="flex items-center justify-between gap-3 text-sm">
                <span>Give new enquiries an owner automatically</span>
                <Toggle checked={auto} disabled={!canEdit} onChange={setAuto} label="Automatic assignment" />
              </label>
              <p className="text-xs text-ms-muted">Off: every enquiry waits for the Sales Head, even when a rule matches.</p>
              <Field label="Remind the Sales Head after (minutes)">
                <Input value={reviewMins} disabled={!canEdit} onChange={(e) => setReviewMins(e.target.value.replace(/\D/g, ''))} inputMode="numeric" />
              </Field>
            </div>
          </Card>
          <Card title="AI reading">
            <div className="space-y-3">
              <label className="flex items-center justify-between gap-3 text-sm">
                <span>Read messages with AI</span>
                <Toggle checked={ai.enabled} disabled={!canEdit} onChange={(v) => setAi({ ...ai, enabled: v })} label="AI reading" />
              </label>
              <p className="text-xs text-ms-muted">
                Used only when the rules can&apos;t find a name, number or product in free text. Needs the AI key on the server;
                without it only the rules run. If the model declines a message, it is retried on a fallback model automatically.
              </p>
              <Field label="Model">
                <Select value={ai.model} disabled={!canEdit} onChange={(e) => setAi({ ...ai, model: e.target.value })}>
                  {MODELS.map(([v, l]) => <option key={v} value={v}>{l}</option>)}
                </Select>
              </Field>
              <Field label="Effort">
                <Select value={ai.effort} disabled={!canEdit} onChange={(e) => setAi({ ...ai, effort: e.target.value as AiSettings['effort'] })}>
                  <option value="low">Low (fast, cheapest)</option><option value="medium">Medium</option><option value="high">High</option>
                </Select>
              </Field>
              <Field label="Most AI readings per day" hint={aiToday != null ? `${aiToday} in the last 24 hours` : undefined}>
                <Input value={String(ai.daily_limit)} disabled={!canEdit} onChange={(e) => setAi({ ...ai, daily_limit: Number(e.target.value.replace(/\D/g, '')) || 0 })} inputMode="numeric" />
              </Field>
            </div>
          </Card>
          {canEdit && <Button variant="accent" onClick={saveInbox}>Save inbox settings</Button>}
        </div>
      </div>
    </>
  );
}

function ChannelForm({ c, canEdit, settings, origin, onSave, onToken }: {
  c: Channel; canEdit: boolean; settings: ReturnType<typeof useSalesSettings>; origin: string;
  onSave: (p: Partial<Channel>) => void; onToken: () => void;
}) {
  const [f, setF] = useState({ name: c.name, source_code: c.source_code, brand_id: c.brand_id || '', segment_code: c.segment_code || '', campaign: c.campaign || '', notes: c.notes || '' });
  const hook = `${origin}/api/inbox/hook/${c.code}`;
  return (
    <div className="mt-4 border-t border-ms-line pt-4">
      <div className="grid gap-3 sm:grid-cols-3">
        <Field label="Name"><Input value={f.name} disabled={!canEdit} onChange={(e) => setF({ ...f, name: e.target.value })} /></Field>
        <Field label="Lead source">
          <Select value={f.source_code} disabled={!canEdit} onChange={(e) => setF({ ...f, source_code: e.target.value })}>
            {settings.sources.map((s) => <option key={s.code} value={s.code}>{s.name}</option>)}
          </Select>
        </Field>
        <Field label="Default brand">
          <Select value={f.brand_id} disabled={!canEdit} onChange={(e) => setF({ ...f, brand_id: e.target.value })}>
            <option value="">Work it out from the message</option>
            {settings.brands.map((b) => <option key={b.id} value={b.id}>{b.name}</option>)}
          </Select>
        </Field>
        <Field label="Default segment">
          <Select value={f.segment_code} disabled={!canEdit} onChange={(e) => setF({ ...f, segment_code: e.target.value })}>
            <option value="">Work it out / review</option>
            {settings.segments.map((s) => <option key={s.code} value={s.code}>{s.name}</option>)}
          </Select>
        </Field>
        <Field label="Default campaign"><Input value={f.campaign} disabled={!canEdit} onChange={(e) => setF({ ...f, campaign: e.target.value })} /></Field>
        <Field label="Notes"><Input value={f.notes} disabled={!canEdit} onChange={(e) => setF({ ...f, notes: e.target.value })} /></Field>
      </div>
      {canEdit && (
        <div className="mt-3 flex flex-wrap gap-2">
          <Button size="sm" onClick={() => onSave(f as unknown as Partial<Channel>)}>Save defaults</Button>
          {TOKEN_KINDS.includes(c.kind) && <Button size="sm" variant="ghost" onClick={onToken}>{c.token_hint ? 'Create a new token' : 'Create token'}</Button>}
        </div>
      )}
      <Setup c={c} hook={hook} origin={origin} />
    </div>
  );
}

function Setup({ c, hook, origin }: { c: Channel; hook: string; origin: string }) {
  const pre = 'mt-2 overflow-x-auto whitespace-pre rounded-ms bg-ms-surface-2 p-3 font-mono text-[11px] leading-relaxed';
  if (c.kind === 'webhook') return (
    <div className="mt-4 text-sm">
      <p className="font-semibold">Connect a website form</p>
      <p className="text-ms-muted">Post the form to the address below. From a site&apos;s own server, send the token in the header <code>x-ms-inbox-token</code>; a plain HTML form can put it in the address.</p>
      <pre className={pre}>{`POST ${hook}
x-ms-inbox-token: <token>
{ "name": "…", "phone": "…", "email": "…", "city": "…", "message": "…",
  "brand": "UJ", "product": "…", "utm_source": "…", "external_id": "<form entry id>" }`}</pre>
      <pre className={pre}>{`<form method="post" action="${hook}?token=<token>">
  <input name="name"> <input name="phone"> <input name="email"> <textarea name="message"></textarea>
  <input name="website" style="display:none">   <!-- spam trap: leave empty -->
  <button>Send</button>
</form>`}</pre>
    </div>
  );
  if (c.kind === 'email') return (
    <div className="mt-4 text-sm">
      <p className="font-semibold">Forward the sales mailbox (Google Workspace)</p>
      <p className="text-ms-muted">In the sales mailbox&apos;s Google account: script.google.com → New project → paste this, put in the token, then add a time trigger “every 5 minutes” for <code>forwardEnquiries</code>. It sends unread mails labelled “Enquiry” (set a Gmail filter) and marks them read.</p>
      <pre className={pre}>{`const HOOK = '${hook}';
const TOKEN = '<token>';
function forwardEnquiries() {
  const threads = GmailApp.search('label:Enquiry is:unread', 0, 20);
  for (const t of threads) {
    for (const m of t.getMessages()) {
      if (!m.isUnread()) continue;
      const from = m.getFrom();                       // "Name <mail@x.com>"
      const email = (from.match(/<(.+)>/) || [, from])[1];
      UrlFetchApp.fetch(HOOK, { method: 'post', contentType: 'application/json',
        headers: { 'x-ms-inbox-token': TOKEN }, muteHttpExceptions: true,
        payload: JSON.stringify({ external_id: m.getId(), name: from.replace(/<.*>/, '').replace(/"/g, '').trim(),
          email: email, subject: m.getSubject(), message: m.getPlainBody().slice(0, 8000),
          received_at: m.getDate().toISOString() }) });
      m.markRead();
    }
  }
}`}</pre>
      <p className="mt-2 text-xs text-ms-muted">GoDaddy mailboxes: set a forwarding rule to a Google mailbox that runs this script, or wait for the direct mailbox reader (later phase).</p>
    </div>
  );
  if (['meta_leads', 'whatsapp', 'instagram'].includes(c.kind)) return (
    <div className="mt-4 text-sm">
      <p className="font-semibold">Connect through Meta</p>
      <ol className="mt-1 list-decimal space-y-1 pl-5 text-ms-muted">
        <li>In the Meta app (developers.facebook.com) set the webhook address to <code className="break-all">{origin}/api/inbox/meta</code> and the verify token to the server&apos;s <code>META_VERIFY_TOKEN</code>.</li>
        <li>Subscribe to {c.kind === 'meta_leads' ? <><code>leadgen</code> on each Facebook Page used for lead ads</> : c.kind === 'whatsapp' ? <><code>messages</code> on the WhatsApp Business account</> : <><code>messages</code> for each Instagram account</>}.</li>
        <li>The server needs <code>META_APP_SECRET</code>{c.kind === 'meta_leads' ? <> and <code>META_PAGE_TOKEN</code> (to read the form answers)</> : null}. These are set by the administrator in the hosting settings, never here.</li>
        <li>Optional: to set the brand per account, the administrator adds <code>{`{"accounts": {"<page / number / IG id>": "UJ"}}`}</code> to this channel&apos;s config.</li>
      </ol>
      <p className="mt-2 text-xs text-ms-muted">Messages in the same chat within 24 hours are added to the same enquiry, and to its lead once there is one.</p>
    </div>
  );
  return <p className="mt-4 text-sm text-ms-muted">{c.kind === 'manual' ? 'Used by Sales → Lead inbox → Add enquiries → Paste a message.' : 'Used by Sales → Lead inbox → Add enquiries → Import a list.'}</p>;
}
