'use client';

// Lead inbox: every enquiry from forms, ads, WhatsApp, Instagram, email, pasted messages and lists.
// Most become leads by themselves (rules + duplicate check); this screen is for the ones that need a person.

import Link from 'next/link';
import { useRouter, useSearchParams } from 'next/navigation';
import { Suspense, useCallback, useEffect, useMemo, useState } from 'react';
import { Badge, Button, Card, Field, Input, Notice, PageHeader, Select } from '@ms/ui/components';
import { supabase } from '@/lib/supabase';
import { useWorkspaceAccess } from '@/components/os/WorkspaceShell';
import { ago, rpcError, useSalesSettings, when } from '@/lib/sales';
import { STATUS, type InboxItem, type Preview } from '@/lib/inbox';

type Tab = 'review' | 'reading' | 'done' | 'dismissed' | 'all';
const TABS: [Tab, string][] = [
  ['review', 'Needs review'], ['reading', 'Being read'], ['done', 'Became leads'], ['dismissed', 'Spam / not sales'], ['all', 'All'],
];
const TAB_STATUS: Record<Tab, string[] | null> = {
  review: ['needs_review'], reading: ['new'], done: ['converted', 'merged'], dismissed: ['spam', 'ignored'], all: null,
};

export default function InboxPage() {
  return <Suspense fallback={<p className="text-sm text-ms-muted">Loading…</p>}><Inbox /></Suspense>;
}

function Inbox() {
  const router = useRouter();
  const params = useSearchParams();
  const access = useWorkspaceAccess();
  const canDecide = access.can('sales.inbox', 'approve');
  const canAdd = access.can('sales.inbox', 'create');
  const [tab, setTab] = useState<Tab>('review');
  const [q, setQ] = useState('');
  const [rows, setRows] = useState<InboxItem[] | null>(null);
  const [counts, setCounts] = useState<Record<string, number>>({});
  const [error, setError] = useState('');
  const selected = params.get('item');

  const load = useCallback(async () => {
    let query = supabase.from('sales_inbox_list').select('*').order('received_at', { ascending: false }).limit(200);
    const st = TAB_STATUS[tab];
    if (st) query = query.in('status', st);
    if (q.trim()) {
      const s = q.trim().replace(/[%,()]/g, ' ');
      query = query.or(`name.ilike.%${s}%,body.ilike.%${s}%,subject.ilike.%${s}%,city.ilike.%${s}%,campaign.ilike.%${s}%`);
    }
    const [r, c1, c2] = await Promise.all([
      query,
      supabase.from('sales_inbox_list').select('id', { count: 'exact', head: true }).eq('status', 'needs_review'),
      supabase.from('sales_inbox_list').select('id', { count: 'exact', head: true }).eq('status', 'new'),
    ]);
    if (r.error) setError(rpcError(r.error));
    setRows((r.data as InboxItem[]) || []);
    setCounts({ review: c1.count || 0, reading: c2.count || 0 });
  }, [tab, q]);
  useEffect(() => { const t = setTimeout(load, q ? 300 : 0); return () => clearTimeout(t); }, [load, q]);

  // Opening an item from an alert: show it whatever tab it is in
  const [extra, setExtra] = useState<InboxItem | null>(null);
  useEffect(() => {
    if (!selected || rows?.some((r) => r.id === selected)) { setExtra(null); return; }
    supabase.from('sales_inbox_list').select('*').eq('id', selected).maybeSingle().then(({ data }) => setExtra(data as InboxItem | null));
  }, [selected, rows]);
  const current = rows?.find((r) => r.id === selected) || extra;

  const open = (id: string | null) => router.replace(id ? `/sales/inbox?item=${id}` : '/sales/inbox', { scroll: false });

  return (
    <>
      <PageHeader
        title="Lead inbox"
        subtitle="Enquiries from every channel. Most become leads by themselves; the ones the rules could not place wait here."
        actions={
          <div className="flex gap-2">
            {canAdd && <Link href="/sales/inbox/add"><Button variant="accent" size="sm">Add enquiries</Button></Link>}
            <Link href="/sales/inbox/rules"><Button variant="ghost" size="sm">Assignment rules</Button></Link>
          </div>
        }
      />
      <div className="mb-4 flex flex-wrap items-center gap-1">
        {TABS.map(([t, label]) => (
          <button key={t} onClick={() => setTab(t)}
            className={`rounded-ms border px-3 py-1.5 text-sm ${tab === t ? 'border-ms-ink bg-ms-ink text-ms-bg' : 'border-ms-line text-ms-muted hover:text-ms-ink'}`}>
            {label}{counts[t] ? ` · ${counts[t]}` : ''}
          </button>
        ))}
        <div className="ml-auto w-full sm:w-64"><Input placeholder="Search name, text, city, campaign" value={q} onChange={(e) => setQ(e.target.value)} /></div>
      </div>
      {error && <div className="mb-3"><Notice tone="bad">{error}</Notice></div>}
      <div className="grid gap-5 lg:grid-cols-[minmax(0,1fr)_minmax(0,1.3fr)]">
        <div className={`${current ? 'hidden lg:block' : ''} space-y-2`}>
          {!rows ? <p className="text-sm text-ms-muted">Loading…</p> : rows.length === 0 ? (
            <Notice>{tab === 'review' ? 'Nothing waiting. Every enquiry found an owner.' : 'No enquiries here.'}</Notice>
          ) : rows.map((r) => (
            <button key={r.id} onClick={() => open(r.id)}
              className={`block w-full rounded-ms border p-3 text-left transition ${r.id === selected ? 'border-ms-ink bg-ms-surface-2' : 'border-ms-line bg-ms-surface hover:border-ms-ink'}`}>
              <div className="flex items-start justify-between gap-2">
                <div className="min-w-0">
                  <div className="truncate font-semibold">{r.name || r.phone || r.email || r.subject || 'Unknown sender'}</div>
                  <div className="truncate text-xs text-ms-muted">{r.channel_name} · {ago(r.received_at)}{r.city ? ` · ${r.city}` : ''}</div>
                </div>
                <Badge tone={STATUS[r.status].tone}>{STATUS[r.status].label}</Badge>
              </div>
              <p className="mt-1 line-clamp-2 text-sm text-ms-muted">{r.ai_summary || r.product_interest || r.body || r.subject}</p>
              {r.status === 'needs_review' && r.review_reason && <p className="mt-1 text-xs font-semibold text-ms-warn">{r.review_reason}</p>}
              {(r.status === 'converted' || r.status === 'merged') && r.assigned_name &&
                <p className="mt-1 text-xs text-ms-muted">→ {r.assigned_name}{r.rule_name ? ` (rule: ${r.rule_name})` : ''}</p>}
            </button>
          ))}
        </div>
        <div>
          {current ? <Detail key={current.id} item={current} canDecide={canDecide} onBack={() => open(null)} onDone={load} />
            : <div className="hidden lg:block"><Notice>Choose an enquiry to see the message and what to do with it.</Notice></div>}
        </div>
      </div>
    </>
  );
}

interface Person { id: string; full_name: string }

function Detail({ item, canDecide, onBack, onDone }: { item: InboxItem; canDecide: boolean; onBack: () => void; onDone: () => void }) {
  const router = useRouter();
  const settings = useSalesSettings();
  const [pv, setPv] = useState<Preview | null>(null);
  const [people, setPeople] = useState<Person[]>([]);
  const [f, setF] = useState<Record<string, string>>({});
  const [note, setNote] = useState('');
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState('');
  const open = ['needs_review', 'new', 'spam', 'ignored'].includes(item.status);

  useEffect(() => {
    (async () => {
      const [p, ppl] = await Promise.all([
        supabase.rpc('os_inbox_preview', { p_item: item.id }),
        canDecide ? supabase.rpc('os_sales_people', { p_module: 'sales.leads' }) : Promise.resolve({ data: [] }),
      ]);
      const preview = p.data as Preview | null;
      setPv(preview);
      setPeople((ppl.data as Person[]) || []);
      const fl = preview?.fields || {};
      setF({
        name: fl.name || '', phone: fl.phone || '', email: fl.email || '', city: fl.city || '', pincode: fl.pincode || '',
        product_interest: fl.product_interest || '', segment_code: preview?.set_segment || fl.segment_code || '',
        brand_id: fl.brand_id || '', owner_id: preview?.suggested_owner || '',
      });
    })();
  }, [item.id, canDecide]);

  const set = (k: string, v: string) => setF((x) => ({ ...x, [k]: v }));
  const run = async (fn: () => PromiseLike<{ data: unknown; error: { message?: string } | null }>, after?: (d: unknown) => void) => {
    setBusy(true); setError('');
    const { data, error: e } = await fn();
    setBusy(false);
    if (e) return setError(rpcError(e));
    onDone();
    after?.(data);
  };
  const convert = () => run(() => supabase.rpc('os_inbox_convert', { p_item: item.id, p: f }),
    (lead) => router.push(`/sales/leads/${lead}`));
  const attach = (lead: string) => run(() => supabase.rpc('os_inbox_attach', { p_item: item.id, p_lead: lead }));
  const dismiss = (status: 'spam' | 'ignored' | 'needs_review') =>
    run(() => supabase.rpc('os_inbox_dismiss', { p_item: item.id, p_status: status, p_note: note || null }));

  const utm = useMemo(() => Object.entries(item.utm || {}).map(([k, v]) => `${k}: ${v}`).join(' · '), [item.utm]);

  return (
    <div className="space-y-4">
      <button className="text-sm text-ms-muted lg:hidden" onClick={onBack}>← Back to the list</button>
      <Card>
        <div className="flex items-start justify-between gap-3">
          <div className="min-w-0">
            <div className="text-lg font-bold">{item.name || 'Unknown sender'}</div>
            <div className="text-sm text-ms-muted">
              {item.channel_name} · {when(item.received_at)}{item.campaign ? ` · ${item.campaign}` : ''}
            </div>
            {(item.phone || item.email) && <div className="mt-1 text-sm">{[item.phone, item.email].filter(Boolean).join(' · ')}</div>}
          </div>
          <Badge tone={STATUS[item.status].tone}>{STATUS[item.status].label}</Badge>
        </div>
        {item.status === 'needs_review' && item.review_reason &&
          <div className="mt-3"><Notice tone="warn">Why it is here: {item.review_reason}</Notice></div>}
        {item.subject && <div className="mt-3 text-sm font-semibold">{item.subject}</div>}
        {item.body && <pre className="mt-2 max-h-72 overflow-auto whitespace-pre-wrap rounded-ms bg-ms-surface-2 p-3 font-ms text-sm">{item.body}</pre>}
        {item.ai_summary && <p className="mt-2 text-sm"><span className="font-semibold">AI summary:</span> {item.ai_summary}</p>}
        <div className="mt-2 text-xs text-ms-muted">
          {item.extract_status === 'done' ? 'Read by the rules and AI' : item.extract_status === 'pending' ? 'AI is reading it…' : 'Read by the rules'}
          {utm ? ` · ${utm}` : ''}{item.created_by_name ? ` · added by ${item.created_by_name}` : ''}
        </div>
        {(item.status === 'converted' || item.status === 'merged') && item.lead_id && (
          <div className="mt-3 text-sm">
            {item.status === 'converted' ? 'New lead ' : 'Added to lead '}
            <Link href={`/sales/leads/${item.lead_id}`} className="font-semibold underline">{item.lead_title || 'open'}</Link>
            {item.assigned_name ? ` · owner ${item.assigned_name}` : ''}
            {item.rule_name ? ` · by rule "${item.rule_name}"` : item.decided_by_name ? ` · by ${item.decided_by_name}` : ' · automatically'}
          </div>
        )}
        {(item.status === 'spam' || item.status === 'ignored') && (
          <div className="mt-3 text-sm text-ms-muted">
            Marked {STATUS[item.status].label.toLowerCase()} by {item.decided_by_name || 'someone'}{item.note ? `: “${item.note}”` : ''}
          </div>
        )}
      </Card>

      {pv && pv.matches.length > 0 && (
        <Card title="Same customer already on file">
          <ul className="space-y-2 text-sm">
            {pv.matches.map((m) => (
              <li key={m.lead_id} className="flex items-center justify-between gap-2 rounded-ms border border-ms-line p-2">
                <div className="min-w-0">
                  <Link href={`/sales/leads/${m.lead_id}`} className="font-semibold hover:underline">{m.title}</Link>
                  <div className="text-xs text-ms-muted">{settings.stageName(m.stage_code)} · {m.owner_name || 'Unassigned'} · {when(m.created_at, false)}</div>
                </div>
                {canDecide && open && <Button size="sm" variant="ghost" disabled={busy} onClick={() => attach(m.lead_id)}>Add to this lead</Button>}
              </li>
            ))}
          </ul>
        </Card>
      )}

      {canDecide && open && pv && (
        <Card title="Make it a lead">
          {pv.rule ? (
            <p className="mb-3 text-xs text-ms-muted">Rule “{pv.rule.name}” suggests {pv.suggested_owner_name || 'someone'}.</p>
          ) : (
            <p className="mb-3 text-xs text-ms-muted">No rule matches. Choose the owner; add a rule so similar enquiries go straight to them.</p>
          )}
          <div className="grid gap-3 sm:grid-cols-2">
            <Field label="Name *"><Input value={f.name || ''} onChange={(e) => set('name', e.target.value)} /></Field>
            <Field label="Mobile"><Input value={f.phone || ''} onChange={(e) => set('phone', e.target.value)} inputMode="tel" /></Field>
            <Field label="Email"><Input value={f.email || ''} onChange={(e) => set('email', e.target.value)} /></Field>
            <Field label="City"><Input value={f.city || ''} onChange={(e) => set('city', e.target.value)} /></Field>
            <Field label="Pincode"><Input value={f.pincode || ''} onChange={(e) => set('pincode', e.target.value.replace(/\D/g, '').slice(0, 6))} inputMode="numeric" /></Field>
            <Field label="Interested in"><Input value={f.product_interest || ''} onChange={(e) => set('product_interest', e.target.value)} /></Field>
            <Field label="Segment *">
              <Select value={f.segment_code || ''} onChange={(e) => set('segment_code', e.target.value)}>
                <option value="">Choose…</option>
                {settings.segments.map((s) => <option key={s.code} value={s.code}>{s.name}</option>)}
              </Select>
            </Field>
            <Field label="Brand">
              <Select value={f.brand_id || ''} onChange={(e) => set('brand_id', e.target.value)}>
                <option value="">Not sure</option>
                {settings.brands.map((b) => <option key={b.id} value={b.id}>{b.name}</option>)}
              </Select>
            </Field>
            <Field label="Owner *">
              <Select value={f.owner_id || ''} onChange={(e) => set('owner_id', e.target.value)}>
                <option value="">Choose…</option>
                {people.map((p) => <option key={p.id} value={p.id}>{p.full_name}</option>)}
              </Select>
            </Field>
          </div>
          <div className="mt-4 flex flex-wrap gap-2">
            <Button variant="accent" disabled={busy} onClick={convert}>{busy ? 'Saving…' : 'Create lead'}</Button>
          </div>
        </Card>
      )}

      {canDecide && open && (
        <Card title="Not a lead?">
          <div className="space-y-2">
            <Input placeholder="Note (needed for “Not sales”, e.g. job seeker, vendor)" value={note} onChange={(e) => setNote(e.target.value)} />
            <div className="flex flex-wrap gap-2">
              {item.status !== 'spam' && <Button variant="ghost" size="sm" disabled={busy} onClick={() => dismiss('spam')}>Spam</Button>}
              {item.status !== 'ignored' && <Button variant="ghost" size="sm" disabled={busy} onClick={() => dismiss('ignored')}>Not a sales enquiry</Button>}
              {(item.status === 'spam' || item.status === 'ignored') &&
                <Button variant="ghost" size="sm" disabled={busy} onClick={() => dismiss('needs_review')}>Put back for review</Button>}
            </div>
          </div>
        </Card>
      )}
      {!canDecide && open && <Notice>The Sales Head decides on enquiries that need review. Contact details are masked for you.</Notice>}
      {error && <Notice tone="bad">{error}</Notice>}
    </div>
  );
}
