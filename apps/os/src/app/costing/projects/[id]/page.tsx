'use client';

// One costing project: the client's spec pack costed item by item.
// Left: every item with its state. Middle: the item (size, supply, cost from a similar product, checks, confirm).
// Right: the client's own page for that item, so every figure is checked against the drawing.
// The AI reads the files and fills the items; nothing is priced until the Cost Accountant confirms each item.

import Link from 'next/link';
import { useParams, useRouter, useSearchParams } from 'next/navigation';
import { Suspense, useCallback, useEffect, useMemo, useRef, useState } from 'react';
import { Badge, Button, Card, Field, Input, Notice, Select } from '@ms/ui/components';
import VoiceButton from '@/components/os/VoiceButton';
import { AlertTriangle, Check, CheckCircle2, Copy, FileText, Loader2, PanelRightClose, PanelRightOpen, Plus, Printer, RefreshCw, Search, Sparkles } from 'lucide-react';
import { supabase } from '@/lib/supabase';
import { rpcError, when } from '@/lib/sales';
import { pct, rupees } from '@/lib/costing';
import { type ProjectItem, type ProjectQuestion, type ProjectView, GROUP_LABEL, STATUS_LABEL, STATUS_TONE, dimsText, progress } from '@/lib/costingProjects';
import { type WordKey, useLang } from '@/lib/costingLang';
import { type Attachment, listAttachments } from '@/lib/files';
import SheetEditor, { useSheet } from '@/components/costing/SheetEditor';
import SourcePage, { pickSource } from '@/components/costing/SourcePage';
import WorkingPapers from '@/components/costing/WorkingPapers';
import Attachments from '@/components/os/Attachments';

export default function Page() { return <Suspense><Project /></Suspense>; }

type Tab = 'items' | 'questions' | 'files' | 'activity';
const ITEM_TONE = { to_cost: 'neutral', to_check: 'warn', confirmed: 'ok' } as const;
const DIMS: [string, string][] = [['l', 'W'], ['w', 'D'], ['h', 'H'], ['sh', 'SH'], ['bh', 'BH'], ['dia', 'Ø']];

function Project() {
  const { id } = useParams<{ id: string }>();
  const sp = useSearchParams();
  const router = useRouter();
  const { t } = useLang();
  const [p, setP] = useState<ProjectView | null>(null);
  const [error, setError] = useState('');
  const [msg, setMsg] = useState<{ tone: 'ok' | 'bad' | 'warn'; text: string } | null>(null);
  const [tab, setTab] = useState<Tab>('items');
  const [sel, setSel] = useState<string | null>(sp.get('item'));
  const [files, setFiles] = useState<Attachment[]>([]);
  const [reading, setReading] = useState<'' | 'pages' | 'check'>('');
  const [showPage, setShowPage] = useState(true);
  const autoRead = useRef(sp.get('read') === '1');

  const load = useCallback(async () => {
    const { data, error: e } = await supabase.rpc('os_cproj_view', { p_project: id });
    if (e) { setError(rpcError(e)); return; }
    setP(data as ProjectView);
  }, [id]);
  const loadFiles = useCallback(async () => { try { setFiles(await listAttachments('costing_project', id)); } catch { /* shown in Files */ } }, [id]);
  useEffect(() => { load(); loadFiles(); }, [load, loadFiles]);
  useEffect(() => { if (p && !sel && p.items.length) setSel(p.items.find((i) => i.status !== 'confirmed' && i.supply !== 'exclude')?.id || p.items[0].id); }, [p, sel]);

  const read = useCallback(async () => {
    setReading('pages'); setMsg(null);
    const { data: s } = await supabase.auth.getSession();
    const h = { 'content-type': 'application/json', authorization: `Bearer ${s.session?.access_token || ''}` };
    try {
      const r1 = await fetch('/api/os/costing-project/read', { method: 'POST', headers: h, body: JSON.stringify({ id, step: 'extract' }) });
      const j1 = await r1.json().catch(() => ({}));
      if (!r1.ok) throw new Error(j1.error || 'Could not read the files');
      setReading('check');
      const r2 = await fetch('/api/os/costing-project/read', { method: 'POST', headers: h, body: JSON.stringify({ id, step: 'review', result: j1.result }) });
      const j2 = await r2.json().catch(() => ({}));
      if (!r2.ok) throw new Error(j2.error || 'Could not check the items');
      setMsg({ tone: 'ok', text: `${j2.items} items read from ${j1.result.pages} pages · ${j2.questions} questions to go through. Check each item against its page before confirming.` });
    } catch (e) { setMsg({ tone: 'bad', text: (e as Error).message }); }
    setReading('');
    load();
  }, [id, load]);
  useEffect(() => { if (autoRead.current && p && files.length) { autoRead.current = false; router.replace(`/costing/projects/${id}`); read(); } }, [p, files, read, router, id]);

  const act = async (fn: string, args: Record<string, unknown>, ok?: string) => {
    setMsg(null);
    const { data, error: e } = await supabase.rpc(fn, args);
    if (e) { setMsg({ tone: 'bad', text: rpcError(e) }); return null; }
    if (ok) setMsg({ tone: 'ok', text: ok });
    await load();
    return data ?? true;
  };

  if (error) return <Notice tone="bad">{error}</Notice>;
  if (!p) return <p className="text-sm text-ms-muted">…</p>;
  const item = p.items.find((i) => i.id === sel) || null;
  const tot = p.totals;
  const margin = tot.net > 0 ? ((tot.net - tot.cost) / tot.net) * 100 : null;

  return (
    <>
      <div className="mb-1 text-xs text-ms-muted"><Link href="/costing/projects" className="hover:underline">{t('projects')}</Link> / {p.number}</div>
      <div className="mb-4 flex flex-wrap items-start justify-between gap-3">
        <div className="min-w-0">
          <h1 className="flex flex-wrap items-center gap-2 text-xl font-bold">{p.name} <Badge tone={STATUS_TONE[p.status]}>{STATUS_LABEL[p.status]}</Badge></h1>
          <div className="text-sm text-ms-muted">{[p.number, p.client, p.designer, p.city, p.revision, p.owner_name, p.due_on ? `${t('due')} ${when(p.due_on, false)}` : null].filter(Boolean).join(' · ')}</div>
        </div>
        <div className="flex flex-wrap gap-2">
          {p.can_edit && files.length > 0 && (
            <Button variant={p.read_status === 'done' ? 'ghost' : 'accent'} disabled={!!reading} onClick={read}>
              {reading ? <Loader2 className="mr-1 h-4 w-4 animate-spin" /> : <Sparkles className="mr-1 h-4 w-4" />}{p.read_status === 'done' ? t('read_again') : t('read_files')}
            </Button>
          )}
          <Link href={`/costing/projects/${id}/questions?to=designer`}><Button variant="ghost"><Printer className="mr-1 h-4 w-4" />{t('question_pdf')}</Button></Link>
          <Link href={`/costing/projects/${id}/priced`}><Button variant="ghost"><FileText className="mr-1 h-4 w-4" />{t('priced_list')}</Button></Link>
          {p.can_edit && <Button variant="accent" disabled={tot.items === 0 || tot.confirmed < tot.items}
            title={tot.confirmed < tot.items ? `${tot.items - tot.confirmed} item(s) not confirmed` : undefined}
            onClick={async () => { const r = await act('os_cproj_submit', { p_project: id, p_note: null }); if (r) setMsg({ tone: 'ok', text: String(r) }); }}>{t('finish_project')}</Button>}
          {p.can_decide && <>
            <Button variant="accent" onClick={() => act('os_cproj_decide', { p_project: id, p_approve: true, p_note: null }, 'Approved')}>{t('approve')}</Button>
            <Button variant="ghost" onClick={() => { const n = prompt('What should change?'); if (n) act('os_cproj_decide', { p_project: id, p_approve: false, p_note: n }, 'Sent back to Costing'); }}>{t('send_back')}</Button>
          </>}
          {p.can_send && <Button variant="accent" onClick={async () => { const n = await act('os_cproj_send', { p_project: id }); if (n !== null) setMsg({ tone: 'ok', text: `${n} prices sent to Sales` }); }}>{t('send_sales')}</Button>}
          {(p.can_reopen || (p.status === 'sent' && p.can_send === false)) && p.status !== 'to_cost' && p.status !== 'cancelled' && (
            <Button variant="ghost" onClick={() => { const r = prompt('Why reopen?'); if (r) act('os_cproj_reopen', { p_project: id, p_reason: r }, 'Reopened'); }}>{t('reopen')}</Button>)}
        </div>
      </div>

      {reading && <div className="mb-3"><Notice><Loader2 className="mr-1 inline h-4 w-4 animate-spin" />{reading === 'pages' ? t('reading_pages') : t('checking')} This takes a few minutes for a large pack; keep this page open.</Notice></div>}
      {p.read_status === 'failed' && !reading && <div className="mb-3"><Notice tone="bad">Reading failed: {p.read_error}</Notice></div>}
      {msg && <div className="mb-3"><Notice tone={msg.tone}>{msg.text}</Notice></div>}
      {p.decision_note && p.status === 'to_cost' && <div className="mb-3"><Notice tone="warn">Sent back: {p.decision_note}</Notice></div>}
      {p.approval_reason && p.status === 'waiting_approval' && <div className="mb-3"><Notice tone="warn">{p.approval_reason}</Notice></div>}

      {/* totals: always visible */}
      <div className="mb-4 grid grid-cols-2 gap-2 rounded-ms border border-ms-line bg-ms-surface p-3 text-sm sm:grid-cols-4 lg:grid-cols-7">
        <Fig label={t('confirmed')} value={`${tot.confirmed}/${tot.items}`} sub={<div className="mt-1 h-1.5 overflow-hidden rounded-full bg-ms-surface-2"><div className="h-full bg-ms-ok" style={{ width: `${progress(tot)}%` }} /></div>} />
        <Fig label="Pieces" value={String(tot.pieces)} sub={tot.excluded ? `${tot.excluded} ${t('excluded').toLowerCase()}` : undefined} />
        <Fig label={`${t('unit_cost')} × qty`} value={rupees(tot.cost)} />
        <Fig label={`${t('mrp')} ${t('total')}`} value={rupees(tot.mrp)} accent />
        <Fig label={`${t('project_price')} −${p.expected_discount_pct}%`} value={rupees(tot.net)} sub="before GST" />
        <Fig label={t('margin')} value={pct(margin)} tone={tot.below_floor ? 'bad' : 'ok'} sub={tot.below_floor ? `${tot.below_floor} under floor` : undefined} />
        <div>
          <div className="text-[11px] text-ms-muted">{t('expected_discount')}</div>
          {p.can_edit ? <DiscountBox value={p.expected_discount_pct} onSave={(v) => act('os_cproj_save', { p_id: id, p: { expected_discount_pct: v } }, 'Discount changed: confirmed items need checking again')} />
            : <div className="font-bold">{p.expected_discount_pct}%</div>}
        </div>
      </div>

      <div className="mb-3 flex flex-wrap gap-1 border-b border-ms-line">
        {(['items', 'questions', 'files', 'activity'] as Tab[]).map((k) => (
          <button key={k} onClick={() => setTab(k)} className={`-mb-px border-b-2 px-3 py-2 text-sm font-semibold ${tab === k ? 'border-ms-ink text-ms-ink' : 'border-transparent text-ms-muted hover:text-ms-ink'}`}>
            {k === 'items' ? `${t('items')} (${p.items.length})` : k === 'questions' ? `${t('questions')} (${p.questions.filter((q) => q.status === 'open' && q.route === 'costing').length})` : k === 'files' ? `${t('files')} (${files.filter((f) => f.label !== 'working').length})` : t('activity')}
          </button>
        ))}
      </div>

      {tab === 'items' && (
        p.items.length === 0 ? (
          <Card title={t('items')}>
            <p className="mb-3 text-sm text-ms-muted">{files.length ? 'Read the files to list the items, or add items by hand.' : 'Add the client\'s files under Client files, then read them. Or add items by hand.'}</p>
            {p.can_edit && <AddItem projectId={id} onAdded={(nid) => { setSel(nid); load(); }} />}
          </Card>
        ) : (
          <div className={`grid gap-3 ${showPage ? 'xl:grid-cols-[280px_minmax(0,1fr)_minmax(0,0.9fr)]' : 'xl:grid-cols-[280px_minmax(0,1fr)]'} lg:grid-cols-[260px_minmax(0,1fr)]`}>
            <ItemList p={p} sel={sel} onSel={setSel} onAdded={(nid) => { setSel(nid); load(); }} />
            <div className="min-w-0">
              {item ? <ItemPane key={item.id} p={p} item={item} files={files} reload={load} act={act} showPage={showPage} togglePage={() => setShowPage((v) => !v)} /> : <Notice>{t('nothing')}</Notice>}
            </div>
            {showPage && item && (
              <div className="hidden xl:block">
                <div className="sticky top-4 h-[calc(100vh-2rem)] overflow-hidden rounded-ms border border-ms-line bg-ms-surface">
                  <SourcePage files={files} pages={item.pages} />
                </div>
              </div>
            )}
          </div>
        )
      )}
      {tab === 'questions' && <Questions p={p} act={act} />}
      {tab === 'files' && (
        <div className="grid gap-4 lg:grid-cols-2">
          <div onChangeCapture={() => setTimeout(loadFiles, 1500)}>
            <Attachments entityType="costing_project" entityId={id} canAdd={p.can_edit} canRemove={p.can_edit} title={t('files')}
              exclude={files.filter((f) => f.label === 'working').map((f) => f.id)} emptyText="Drop the specification PDFs, drawings, finishes book and Excel lists here." />
            <Button variant="ghost" className="mt-2" onClick={loadFiles}><RefreshCw className="mr-1 h-4 w-4" />Refresh</Button>
          </div>
          <Card title="What the reader found">
            {p.read_status === 'none' ? <p className="text-sm text-ms-muted">Not read yet.</p> : (
              <div className="space-y-3 text-sm">
                <p className="text-xs text-ms-muted">{p.read_at ? `Read ${when(p.read_at)}` : ''}{p.summary.pages ? ` · ${p.summary.pages} pages` : ''}{p.summary.files?.length ? ` · ${p.summary.files.length} files` : ''}</p>
                {p.summary.skipped?.length ? <Notice tone="warn">Not read: {p.summary.skipped.join(', ')}</Notice> : null}
                {p.summary.scope_note && <p><b>Scope:</b> {p.summary.scope_note}</p>}
                {p.summary.requirements?.length ? <div><b>Rules that add cost to every item</b><ul className="ml-5 list-disc">{p.summary.requirements.map((r, k) => <li key={k}>{r}</li>)}</ul></div> : null}
                {p.summary.header_issues?.length ? <div><b>Problems in the pack</b><ul className="ml-5 list-disc text-ms-warn">{p.summary.header_issues.map((r, k) => <li key={k}>{r}</li>)}</ul></div> : null}
              </div>
            )}
          </Card>
          <WorkingPapers entityType="costing_project" entityId={id} canAdd={p.can_edit} />
          {p.can_edit && <SwapMaterial projectId={id} act={act} />}
        </div>
      )}
      {tab === 'activity' && (
        <Card title={t('activity')}>
          <ul className="space-y-1.5 text-sm">
            {p.events.map((e, k) => (
              <li key={k} className="flex gap-3 border-b border-ms-line/60 pb-1.5">
                <span className="w-36 shrink-0 text-xs text-ms-muted">{when(e.at)}</span>
                <span className="min-w-0"><b className="capitalize">{e.kind.replace(/_/g, ' ')}</b>{e.item_code ? ` · ${e.item_code}` : ''}{e.body ? ` — ${e.body}` : ''}<span className="text-xs text-ms-muted"> · {e.by || 'System'}</span></span>
              </li>
            ))}
          </ul>
        </Card>
      )}
    </>
  );
}

function Fig({ label, value, sub, accent, tone }: { label: string; value: string; sub?: React.ReactNode; accent?: boolean; tone?: 'ok' | 'bad' }) {
  return (
    <div>
      <div className="text-[11px] text-ms-muted">{label}</div>
      <div className={`text-base font-bold tabular-nums ${accent ? 'text-ms-accent' : tone === 'bad' ? 'text-ms-bad' : tone === 'ok' ? 'text-ms-ok' : ''}`}>{value}</div>
      {sub && <div className="text-[11px] text-ms-muted">{sub}</div>}
    </div>
  );
}

function DiscountBox({ value, onSave }: { value: number; onSave: (v: string) => void }) {
  const [v, setV] = useState(String(value));
  useEffect(() => setV(String(value)), [value]);
  return (
    <div className="flex items-center gap-1">
      <Input className="w-16 text-right" value={v} inputMode="decimal" onChange={(e) => setV(e.target.value.replace(/[^\d.]/g, ''))}
        onBlur={() => { if (v && Number(v) !== Number(value)) onSave(v); }} />
      <span className="text-sm">%</span>
    </div>
  );
}

// ─────────────────────────────────────────── item list (left)
function ItemList({ p, sel, onSel, onAdded }: { p: ProjectView; sel: string | null; onSel: (id: string) => void; onAdded: (id: string) => void }) {
  const { t } = useLang();
  const [f, setF] = useState<'all' | 'to_cost' | 'to_check' | 'confirmed' | 'exclude'>('all');
  const [q, setQ] = useState('');
  const [grp, setGrp] = useState('');
  const groups = useMemo(() => Array.from(new Set(p.items.map((i) => i.grp))), [p.items]);
  const s = q.trim().toLowerCase();
  const shown = p.items.filter((i) => (f === 'all' || (f === 'exclude' ? i.supply === 'exclude' : i.status === f && i.supply !== 'exclude'))
    && (!grp || i.grp === grp) && (!s || [i.item_code, i.name, i.location, i.materials].some((x) => x?.toLowerCase().includes(s))));
  const count = (k: typeof f) => p.items.filter((i) => k === 'all' || (k === 'exclude' ? i.supply === 'exclude' : i.status === k && i.supply !== 'exclude')).length;
  return (
    <div className="rounded-ms border border-ms-line bg-ms-surface lg:sticky lg:top-4 lg:max-h-[calc(100vh-2rem)] lg:overflow-y-auto">
      <div className="space-y-2 border-b border-ms-line p-2">
        <div className="flex items-center gap-1 rounded-ms border border-ms-line px-2"><Search className="h-3.5 w-3.5 text-ms-muted" />
          <input className="w-full bg-transparent py-1.5 text-sm outline-none" value={q} onChange={(e) => setQ(e.target.value)} placeholder="Code, name, material" /></div>
        <div className="flex flex-wrap gap-1 text-[11px]">
          {(['all', 'to_cost', 'to_check', 'confirmed', 'exclude'] as const).map((k) => (
            <button key={k} onClick={() => setF(k)} className={`rounded-full border px-2 py-0.5 font-semibold ${f === k ? 'border-ms-ink bg-ms-ink text-ms-bg' : 'border-ms-line text-ms-muted'}`}>
              {k === 'all' ? 'All' : k === 'exclude' ? t('excluded') : t(k)} {count(k)}
            </button>
          ))}
        </div>
        {groups.length > 1 && (
          <select className="w-full rounded-ms border border-ms-line bg-ms-surface px-2 py-1 text-xs" value={grp} onChange={(e) => setGrp(e.target.value)}>
            <option value="">All kinds</option>{groups.map((g) => <option key={g} value={g}>{GROUP_LABEL[g] || g}</option>)}
          </select>
        )}
      </div>
      <ul>
        {shown.map((i) => {
          const blocks = i.checks.filter((c) => c.level === 'block').length;
          const warns = i.checks.filter((c) => c.level === 'warn').length;
          return (
            <li key={i.id}>
              <button onClick={() => onSel(i.id)} className={`block w-full border-b border-ms-line/60 px-3 py-2 text-left ${sel === i.id ? 'bg-ms-accent-soft' : 'hover:bg-ms-surface-2'} ${i.supply === 'exclude' ? 'opacity-50' : ''}`}>
                <div className="flex items-center gap-1.5">
                  {i.status === 'confirmed' ? <CheckCircle2 className="h-3.5 w-3.5 shrink-0 text-ms-ok" /> : <span className={`h-2.5 w-2.5 shrink-0 rounded-full ${i.status === 'to_check' ? 'bg-ms-warn' : 'border border-ms-muted'}`} />}
                  <span className="text-xs font-bold">{i.item_code || '—'}</span>
                  <span className="ml-auto text-[11px] tabular-nums text-ms-muted">× {Number(i.qty)}</span>
                </div>
                <div className="truncate text-sm">{i.name}</div>
                <div className="flex items-center gap-2 text-[11px] text-ms-muted">
                  <span>{i.supply === 'buy_in' ? t('buy_in') : i.supply === 'exclude' ? t('excluded') : GROUP_LABEL[i.grp] || i.grp}</span>
                  {i.figures.unit_mrp ? <span className="ml-auto tabular-nums">{rupees(i.figures.unit_mrp)}</span> : null}
                  {i.status !== 'confirmed' && i.supply !== 'exclude' && (blocks > 0 || warns > 0) && <span className={blocks ? 'text-ms-bad' : 'text-ms-warn'}>{blocks || warns}!</span>}
                </div>
              </button>
            </li>
          );
        })}
      </ul>
      {p.can_edit && <div className="p-2"><AddItem projectId={p.id} onAdded={onAdded} compact /></div>}
    </div>
  );
}

function AddItem({ projectId, onAdded, compact }: { projectId: string; onAdded: (id: string) => void; compact?: boolean }) {
  const [open, setOpen] = useState(!compact);
  const [v, setV] = useState({ item_code: '', name: '', qty: '1' });
  const [err, setErr] = useState('');
  if (!open) return <button className="flex items-center gap-1 text-xs font-semibold text-ms-muted hover:text-ms-accent" onClick={() => setOpen(true)}><Plus className="h-3.5 w-3.5" />Add an item</button>;
  return (
    <div className="space-y-2">
      <div className="grid grid-cols-[80px_1fr_56px] gap-1">
        <Input placeholder="Code" value={v.item_code} onChange={(e) => setV({ ...v, item_code: e.target.value })} />
        <Input placeholder="Name" value={v.name} onChange={(e) => setV({ ...v, name: e.target.value })} />
        <Input placeholder="Qty" value={v.qty} inputMode="decimal" onChange={(e) => setV({ ...v, qty: e.target.value })} />
      </div>
      {err && <p className="text-xs text-ms-bad">{err}</p>}
      <Button size="sm" variant="soft" onClick={async () => {
        const { data, error } = await supabase.rpc('os_cproj_item_add', { p_project: projectId, p: v });
        if (error) return setErr(rpcError(error));
        setV({ item_code: '', name: '', qty: '1' }); if (compact) setOpen(false); onAdded(data as string);
      }}>Add</Button>
    </div>
  );
}

// ─────────────────────────────────────────── one item (middle)
type Act = (fn: string, args: Record<string, unknown>, ok?: string) => Promise<unknown>;

function ItemPane({ p, item, files, reload, act, showPage, togglePage }: { p: ProjectView; item: ProjectItem; files: Attachment[]; reload: () => Promise<void>; act: Act; showPage: boolean; togglePage: () => void }) {
  const { t } = useLang();
  const editable = p.can_edit && item.status !== 'confirmed';
  const [d, setD] = useState(() => draftOf(item));
  const [saving, setSaving] = useState(false);
  const drawSrc = useMemo(() => pickSource(files, item.pages), [files, item.pages]);
  const [err, setErr] = useState('');
  const { sheet, reload: reloadSheet } = useSheet(item.supply === 'make' ? item.sheet_id : null);
  useEffect(() => setD(draftOf(item)), [item]);

  const save = async (patch: Record<string, unknown>) => {
    setSaving(true); setErr('');
    const { error } = await supabase.rpc('os_cproj_item_save', { p_item: item.id, p: patch });
    setSaving(false);
    if (error) { setErr(rpcError(error)); return; }
    await reload();
  };
  const field = (k: keyof ReturnType<typeof draftOf>) => ({
    value: d[k] as string, disabled: !editable,
    onChange: (e: React.ChangeEvent<HTMLInputElement | HTMLTextAreaElement>) => setD({ ...d, [k]: e.target.value }),
    onBlur: () => { if (d[k] !== draftOf(item)[k]) save({ [k]: d[k] }); },
  });
  const onSheetSaved = useCallback(() => { reloadSheet(); reload(); }, [reloadSheet, reload]);

  return (
    <div className="space-y-3">
      <Card>
        <div className="flex flex-wrap items-start gap-3">
          <div className="min-w-0 flex-1">
            <div className="flex flex-wrap items-center gap-2">
              <span className="rounded bg-ms-surface-2 px-1.5 py-0.5 text-xs font-bold">{item.item_code || '—'}</span>
              <Badge tone={item.supply === 'exclude' ? 'neutral' : ITEM_TONE[item.status]}>{item.supply === 'exclude' ? t('excluded') : t(item.status)}</Badge>
              {item.pages && <span className="text-xs text-ms-muted">{t('page')} {item.pages}</span>}
              {saving && <Loader2 className="h-3.5 w-3.5 animate-spin text-ms-muted" />}
            </div>
            <input className="mt-1 w-full bg-transparent text-lg font-bold outline-none disabled:opacity-100" {...field('name')} />
          </div>
          <button className="hidden rounded p-1 text-ms-muted hover:bg-ms-surface-2 xl:block" onClick={togglePage} title={t('source_page')}>
            {showPage ? <PanelRightClose className="h-5 w-5" /> : <PanelRightOpen className="h-5 w-5" />}</button>
        </div>
        {err && <div className="mt-2"><Notice tone="bad">{err}</Notice></div>}

        {/* supply */}
        <div className="mt-3 inline-flex overflow-hidden rounded-ms border border-ms-line text-sm">
          {(['make', 'buy_in', 'exclude'] as const).map((s) => (
            <button key={s} disabled={!editable} onClick={() => s !== item.supply && save({ supply: s })}
              className={`px-3 py-1.5 font-semibold ${item.supply === s ? 'bg-ms-ink text-ms-bg' : 'text-ms-muted hover:text-ms-ink'}`}>{t(s === 'exclude' ? 'exclude' : s)}</button>
          ))}
        </div>

        <div className="mt-3 grid gap-3 sm:grid-cols-[100px_80px_1fr]">
          <Field label={t('qty')}><Input inputMode="decimal" {...field('qty')} /></Field>
          <Field label="Unit"><Input {...field('unit')} /></Field>
          <Field label="Location"><Input {...field('location')} /></Field>
        </div>
        {item.qty_schedule != null && item.qty_spec != null && Number(item.qty_schedule) !== Number(item.qty_spec) && (
          <p className="mt-1 text-xs text-ms-warn">Item list says {Number(item.qty_schedule)}, the item&apos;s page says {Number(item.qty_spec)}.</p>
        )}

        <div className="mt-3">
          <div className="mb-1 text-xs font-semibold text-ms-muted">{t('size')} (mm)</div>
          <div className="flex flex-wrap gap-2">
            {DIMS.map(([k, label]) => (
              <label key={k} className="flex items-center gap-1 text-xs">
                <span className="w-6 text-right font-semibold text-ms-muted">{label}</span>
                <Input className="w-20 text-right" inputMode="numeric" disabled={!editable} value={d.dims[k] ?? ''}
                  onChange={(e) => setD({ ...d, dims: { ...d.dims, [k]: e.target.value.replace(/[^\d.]/g, '') } })}
                  onBlur={() => { if (JSON.stringify(d.dims) !== JSON.stringify(draftOf(item).dims)) save({ dims: d.dims }); }} />
              </label>
            ))}
          </div>
          {item.dims_text && <p className="mt-1 text-xs text-ms-muted">As written: {item.dims_text}</p>}
        </div>

        <div className="mt-3 grid gap-3 md:grid-cols-2">
          <Field label={t('materials')}><TextArea {...field('materials')} /></Field>
          <Field label={t('finish')}><TextArea {...field('finish')} /></Field>
          <div className="md:col-span-2"><Field label={t('notes')}><TextArea {...field('notes')} /></Field></div>
        </div>
      </Card>

      {item.supply === 'make' && (
        item.sheet_id && sheet ? (
          <>
            {item.scale && (
              <Notice tone={item.scale.base_dims_known ? 'neutral' : 'warn'}>
                <b>{t('scaled_from')}:</b> {item.scale.base_name}{item.scale.base_size ? ` (${item.scale.base_size})` : ''}
                {item.scale.base_dims_known ? ` → ${dimsText(item.dims)} · size change ${pct(item.scale.change_pct, 0)} · ${rupees(item.scale.base_unit_cost)} → ${rupees(item.scale.scaled_unit_cost)}` : ' · copied without scaling (its size is not on record)'}
                . Figures marked “{t('suggested')}” come from it; check each against the drawing.
              </Notice>
            )}
            <SheetEditor sheet={sheet} onSaved={onSheetSaved} suggested={item.scale?.lines || null} discountPct={p.expected_discount_pct}
              papersEntity={{ type: 'costing_project_item', id: item.id }} compact
              drawing={drawSrc ? { bucket: drawSrc.att.bucket, path: drawSrc.att.path, page: drawSrc.page, label: `${drawSrc.att.filename}${drawSrc.page ? ` p.${drawSrc.page}` : ''}` } : null}
              drawingHint={[item.item_code, item.name, item.dims_text, item.materials].filter(Boolean).join(' · ')} />
            {editable && <StartFrom p={p} item={item} act={act} again />}
          </>
        ) : item.sheet_id ? <p className="text-sm text-ms-muted">…</p> : (
          editable ? <StartFrom p={p} item={item} act={act} /> : <Notice>Not costed.</Notice>
        )
      )}

      {item.supply === 'buy_in' && <BuyIn item={item} editable={editable} save={save} />}
      {item.supply === 'buy_in' && <WorkingPapers entityType="costing_project_item" entityId={item.id} canAdd={p.can_edit} />}

      {item.supply !== 'exclude' && <Checks p={p} item={item} act={act} />}

      {item.supply === 'make' && item.sheet_id && p.can_edit && <CopyTo p={p} item={item} act={act} />}

      {item.past.length > 0 && (
        <Card title={t('earlier')}>
          <ul className="space-y-1 text-sm">
            {item.past.map((s) => (
              <li key={s.sheet_id} className="flex justify-between gap-2">
                <Link className="truncate hover:underline" href={`/costing/sheets/${s.sheet_id}`}>{when(s.created_at)} · {s.notes || s.name}</Link>
                <span className="shrink-0 tabular-nums">{rupees(s.unit_cost)} · MRP {rupees(s.suggested_mrp)}</span>
              </li>
            ))}
          </ul>
        </Card>
      )}
    </div>
  );
}

const draftOf = (i: ProjectItem) => ({
  name: i.name || '', qty: String(Number(i.qty ?? 0)), unit: i.unit || '', location: i.location || '',
  materials: i.materials || '', finish: i.finish || '', notes: i.notes || '',
  dims: Object.fromEntries(Object.entries(i.dims || {}).map(([k, v]) => [k, String(v)])) as Record<string, string>,
});

function TextArea(props: React.TextareaHTMLAttributes<HTMLTextAreaElement>) {
  return <textarea rows={2} {...props} className="w-full rounded-ms border border-ms-line bg-ms-surface px-2.5 py-1.5 text-sm disabled:bg-ms-surface-2 disabled:text-ms-ink" />;
}

function StartFrom({ p, item, act, again }: { p: ProjectView; item: ProjectItem; act: Act; again?: boolean }) {
  const { t } = useLang();
  const [open, setOpen] = useState(!again);
  const [q, setQ] = useState('');
  const [hits, setHits] = useState<{ id: string; name: string; type_label: string | null; size_label: string | null; unit_cost: number }[]>([]);
  const [busy, setBusy] = useState(false);
  useEffect(() => {
    const s = q.trim();
    if (s.length < 2) { setHits([]); return; }
    const h = setTimeout(async () => {
      const { data } = await supabase.from('cost_sheet_list').select('id,name,type_label,size_label,unit_cost').eq('status', 'approved')
        .or(`name.ilike.%${s.replace(/[,()]/g, ' ')}%,type_label.ilike.%${s.replace(/[,()]/g, ' ')}%`).limit(12);
      setHits((data as typeof hits) || []);
    }, 250);
    return () => clearTimeout(h);
  }, [q]);
  // the reader's suggestions that are still approved (older copies of a costing are replaced, not deleted)
  const [live, setLive] = useState<Set<string> | null>(null);
  useEffect(() => {
    const ids = item.candidates.map((c) => c.sheet_id);
    if (!ids.length) { setLive(new Set()); return; }
    supabase.from('cost_sheet_list').select('id').in('id', ids).eq('status', 'approved')
      .then(({ data }) => setLive(new Set(((data as { id: string }[]) || []).map((r) => r.id))));
  }, [item.id]); // eslint-disable-line react-hooks/exhaustive-deps
  const suggested = item.candidates.filter((c) => live?.has(c.sheet_id));
  // closest approved costings by type and shared words, beside what the reader suggested
  const [closest, setClosest] = useState<{ sheet_id: string; name: string; type_label: string | null; size_label: string | null; unit_cost: number }[]>([]);
  useEffect(() => {
    let alive = true;
    supabase.rpc('os_cost_closest', { p_name: item.name, p_more: item.materials, p_exclude: null, p_limit: 6 })
      .then(({ data }) => { if (alive) setClosest(((data as typeof closest) || []).filter((c) => !item.candidates.some((x) => x.sheet_id === c.sheet_id))); });
    return () => { alive = false; };
  }, [item.id]); // eslint-disable-line react-hooks/exhaustive-deps
  // other items of this project already costed: start from a sister item
  const sisters = p.items.filter((i) => i.id !== item.id && i.sheet_id && i.supply === 'make');
  const start = async (base: string | null) => {
    setBusy(true);
    await act('os_cproj_item_start', { p_item: item.id, p_base: base, p_blank: base === null }, base ? 'Started from the similar product, scaled to this size' : 'Started blank');
    setBusy(false); setOpen(false);
  };
  if (!open) return <button className="text-xs font-semibold text-ms-muted hover:text-ms-accent" onClick={() => setOpen(true)}><RefreshCw className="mr-1 inline h-3.5 w-3.5" />Start again from another product</button>;
  return (
    <Card title={t('start_from')} subtitle={again ? 'This replaces the current lines; the current costing is kept in its history.' : 'Its weights and amounts are scaled to this item\'s size. You then check each line.'}>
      {suggested.length > 0 && (
        <div className="mb-3 grid gap-2 md:grid-cols-3">
          {suggested.map((c) => (
            <button key={c.sheet_id} disabled={busy} onClick={() => start(c.sheet_id)} className="rounded-ms border border-ms-line p-3 text-left hover:border-ms-ink">
              <div className="flex items-center gap-1 text-[11px] font-bold uppercase tracking-wider text-ms-accent"><Sparkles className="h-3 w-3" />Suggested</div>
              <div className="font-semibold">{c.name}</div>
              <div className="text-xs text-ms-muted">{[c.type_label, c.size_label].filter(Boolean).join(' · ')} · {rupees(c.unit_cost)}</div>
              {c.why && <div className="mt-1 text-xs">{c.why}</div>}
            </button>
          ))}
        </div>
      )}
      {closest.length > 0 && (
        <div className="mb-3">
          <div className="mb-1 text-[11px] font-bold uppercase tracking-wider text-ms-muted">{t('closest')}</div>
          <div className="grid gap-2 md:grid-cols-3">
            {closest.map((c) => (
              <button key={c.sheet_id} disabled={busy} onClick={() => start(c.sheet_id)} className="rounded-ms border border-ms-line p-2.5 text-left text-sm hover:border-ms-ink">
                <div className="font-semibold">{c.name}</div>
                <div className="text-xs text-ms-muted">{[c.type_label, c.size_label].filter(Boolean).join(' · ')} · {rupees(c.unit_cost)}</div>
              </button>
            ))}
          </div>
        </div>
      )}
      <div className="mb-2 flex items-center gap-1 rounded-ms border border-ms-line px-2"><Search className="h-4 w-4 text-ms-muted" />
        <input className="w-full bg-transparent py-2 text-sm outline-none" value={q} onChange={(e) => setQ(e.target.value)} placeholder="Search our approved cost sheets (name or type)…" /></div>
      {hits.length > 0 && (
        <ul className="mb-3 max-h-60 divide-y divide-ms-line overflow-y-auto rounded-ms border border-ms-line text-sm">
          {hits.map((h) => <li key={h.id}><button disabled={busy} onClick={() => start(h.id)} className="flex w-full justify-between gap-2 px-3 py-2 text-left hover:bg-ms-surface-2">
            <span className="truncate">{h.name} <span className="text-xs text-ms-muted">{[h.type_label, h.size_label].filter(Boolean).join(' · ')}</span></span>
            <span className="shrink-0 tabular-nums">{rupees(h.unit_cost)}</span></button></li>)}
        </ul>
      )}
      {sisters.length > 0 && (
        <div className="mb-3">
          <div className="mb-1 text-xs font-semibold text-ms-muted">Or from another item of this project</div>
          <div className="flex flex-wrap gap-1">
            {sisters.slice(0, 20).map((s) => <button key={s.id} disabled={busy} onClick={() => start(s.sheet_id)} className="rounded-full border border-ms-line px-2.5 py-1 text-xs hover:border-ms-ink">{s.item_code} {s.name}</button>)}
          </div>
        </div>
      )}
      <Button variant="ghost" size="sm" disabled={busy} onClick={() => start(null)}>{t('start_blank')}</Button>
    </Card>
  );
}

function BuyIn({ item, editable, save }: { item: ProjectItem; editable: boolean; save: (p: Record<string, unknown>) => Promise<void> }) {
  const { t } = useLang();
  const init = { buy_cost: item.buy_cost != null ? String(Number(item.buy_cost)) : '', buy_note: item.buy_note || '',
    buy_margin_pct: item.buy_margin_pct != null ? String(Number(item.buy_margin_pct)) : '', offer_mrp: item.offer_mrp != null ? String(Number(item.offer_mrp)) : '' };
  const [v, setV] = useState(init);
  useEffect(() => setV(init), [item]); // eslint-disable-line react-hooks/exhaustive-deps
  const f = (k: keyof typeof init) => ({ value: v[k], disabled: !editable, onChange: (e: React.ChangeEvent<HTMLInputElement>) => setV({ ...v, [k]: e.target.value }),
    onBlur: () => { if (v[k] !== init[k]) save({ [k]: v[k] }); } });
  return (
    <Card title={t('buy_in')} subtitle="Lighting, rugs, planters and decor we buy and supply. The MRP is worked out from the buying cost and the margin.">
      <div className="grid gap-3 sm:grid-cols-2">
        <Field label={t('buy_cost')}><Input inputMode="decimal" {...f('buy_cost')} /></Field>
        <Field label={t('aimed_margin')}><Input inputMode="decimal" placeholder={`${item.figures.floor_pct ?? 30} (floor)`} {...f('buy_margin_pct')} /></Field>
        <Field label={t('supplier_note')}><Input {...f('buy_note')} /></Field>
        <Field label={t('offer_mrp')}><Input inputMode="decimal" placeholder={item.figures.sheet_mrp ? String(item.figures.sheet_mrp) : ''} {...f('offer_mrp')} /></Field>
      </div>
      <div className="mt-3 flex flex-wrap gap-4 text-sm">
        <span>{t('suggested_mrp')}: <b>{rupees(item.figures.sheet_mrp)}</b></span>
        <span>{t('margin')}: <b className={item.figures.margin_pct != null && item.figures.floor_pct != null && item.figures.margin_pct < item.figures.floor_pct ? 'text-ms-bad' : ''}>{pct(item.figures.margin_pct)}</b></span>
      </div>
    </Card>
  );
}

function Checks({ p, item, act }: { p: ProjectView; item: ProjectItem; act: Act }) {
  const { t } = useLang();
  const [ticks, setTicks] = useState<string[]>(item.acknowledged || []);
  useEffect(() => setTicks(item.acknowledged || []), [item]);
  const blocks = item.checks.filter((c) => c.level === 'block');
  const warns = item.checks.filter((c) => c.level === 'warn');
  const f = item.figures;
  const ready = blocks.length === 0 && warns.every((w) => ticks.includes(w.code));
  return (
    <Card title={item.status === 'confirmed' ? t('confirmed') : t('checks')}>
      <div className="mb-3 grid grid-cols-2 gap-2 sm:grid-cols-4">
        <Mini label={t('unit_cost')} value={rupees(f.unit_cost)} />
        <Mini label={`${t('mrp')} / pc`} value={rupees(f.unit_mrp)} accent />
        <Mini label={`${t('project_price')} −${p.expected_discount_pct}%`} value={rupees(f.unit_net)} />
        <Mini label={t('margin')} value={pct(f.margin_pct)} tone={f.margin_pct != null && f.floor_pct != null && f.margin_pct < f.floor_pct ? 'bad' : 'ok'} sub={`${t('floor')} ${pct(f.floor_pct, 0)}`} />
      </div>
      <p className="mb-3 text-sm">{t('total')}: <b>{rupees((f.unit_mrp || 0) * Number(item.qty))}</b> MRP for {Number(item.qty)} {item.unit || 'pcs'}</p>
      {item.status === 'confirmed' ? (
        <div className="flex flex-wrap items-center gap-3">
          <span className="flex items-center gap-1 text-sm text-ms-ok"><CheckCircle2 className="h-4 w-4" />Frozen {item.confirmed_at ? when(item.confirmed_at) : ''}</span>
          {p.can_edit && <Button size="sm" variant="ghost" onClick={() => act('os_cproj_item_unconfirm', { p_item: item.id })}>{t('unconfirm')}</Button>}
        </div>
      ) : (
        <>
          {blocks.length > 0 && (
            <div className="mb-2">
              <div className="mb-1 text-[11px] font-bold uppercase tracking-wider text-ms-bad">{t('must_fix')}</div>
              <ul className="space-y-1 text-sm">{blocks.map((b) => <li key={b.code} className="flex gap-2"><AlertTriangle className="mt-0.5 h-4 w-4 shrink-0 text-ms-bad" />{b.text}</li>)}</ul>
            </div>
          )}
          {warns.length > 0 && (
            <ul className="mb-3 space-y-1.5 text-sm">
              {warns.map((w) => (
                <li key={w.code}>
                  <label className="flex cursor-pointer gap-2">
                    <input type="checkbox" className="mt-0.5 h-4 w-4 shrink-0" disabled={!p.can_edit} checked={ticks.includes(w.code)}
                      onChange={(e) => setTicks(e.target.checked ? [...ticks, w.code] : ticks.filter((x) => x !== w.code))} />
                    <span>{w.text} <span className="text-xs text-ms-muted">— {t('tick_checked')}</span></span>
                  </label>
                </li>
              ))}
            </ul>
          )}
          {p.can_edit && <Button variant="accent" disabled={!ready} onClick={() => act('os_cproj_item_confirm', { p_item: item.id, p_ack: ticks }, `${item.item_code || item.name} confirmed`)}>
            <CheckCircle2 className="mr-1 h-4 w-4" />{t('confirm_item')}</Button>}
        </>
      )}
    </Card>
  );
}

function Mini({ label, value, accent, tone, sub }: { label: string; value: string; accent?: boolean; tone?: 'ok' | 'bad'; sub?: string }) {
  return (
    <div className="rounded-ms border border-ms-line px-2.5 py-2">
      <div className="text-[11px] text-ms-muted">{label}</div>
      <div className={`font-bold tabular-nums ${accent ? 'text-ms-accent' : tone === 'bad' ? 'text-ms-bad' : tone === 'ok' ? 'text-ms-ok' : ''}`}>{value}</div>
      {sub && <div className="text-[11px] text-ms-muted">{sub}</div>}
    </div>
  );
}

function CopyTo({ p, item, act }: { p: ProjectView; item: ProjectItem; act: Act }) {
  const { t } = useLang();
  const [open, setOpen] = useState(false);
  const [pick, setPick] = useState<string[]>([]);
  const others = p.items.filter((i) => i.id !== item.id && i.supply === 'make' && i.status !== 'confirmed');
  if (!others.length) return null;
  // items of the same kind first
  const sorted = [...others].sort((a, b) => Number(b.grp === item.grp) - Number(a.grp === item.grp));
  return (
    <Card title={<span className="flex items-center gap-1"><Copy className="h-4 w-4" />{t('copy_to')}</span>}
      actions={<button className="text-xs font-semibold text-ms-muted hover:text-ms-accent" onClick={() => setOpen(!open)}>{open ? '−' : '+'}</button>}>
      {open ? (
        <>
          <p className="mb-2 text-xs text-ms-muted">Each picked item gets this costing scaled to its own size (e.g. the same pouf in three sizes). Their current draft is kept in history.</p>
          <div className="mb-3 max-h-56 space-y-1 overflow-y-auto text-sm">
            {sorted.map((o) => (
              <label key={o.id} className="flex items-center gap-2">
                <input type="checkbox" checked={pick.includes(o.id)} onChange={(e) => setPick(e.target.checked ? [...pick, o.id] : pick.filter((x) => x !== o.id))} />
                <b className="text-xs">{o.item_code}</b> {o.name} <span className="text-xs text-ms-muted">{dimsText(o.dims)}</span>
              </label>
            ))}
          </div>
          <Button size="sm" variant="soft" disabled={!pick.length} onClick={async () => { const n = await act('os_cproj_copy_to', { p_from: item.id, p_to: pick }); if (n !== null) { setPick([]); setOpen(false); } }}>
            Use for {pick.length || ''} item{pick.length === 1 ? '' : 's'}</Button>
        </>
      ) : <p className="text-xs text-ms-muted">Same build in other sizes or finishes? Copy this costing to them in one step.</p>}
    </Card>
  );
}

function SwapMaterial({ projectId, act }: { projectId: string; act: Act }) {
  const [mats, setMats] = useState<{ id: string; name: string; kind: string; rate: number | null; unit: string }[]>([]);
  const [from, setFrom] = useState(''); const [to, setTo] = useState('');
  useEffect(() => { supabase.from('cost_material_list').select('id,name,kind,rate,unit').eq('is_active', true).order('kind').order('name').then(({ data }) => setMats((data as typeof mats) || [])); }, []);
  return (
    <Card title="Change a material on every item" subtitle="For example when the designer answers that the fabric is a different grade. Every unconfirmed item using it is updated; confirmed ones go back to checking.">
      <div className="grid gap-2 sm:grid-cols-2">
        <Field label="From"><Select value={from} onChange={(e) => setFrom(e.target.value)}><option value="">—</option>{mats.map((m) => <option key={m.id} value={m.id}>{m.name}</option>)}</Select></Field>
        <Field label="To"><Select value={to} onChange={(e) => setTo(e.target.value)}><option value="">—</option>{mats.map((m) => <option key={m.id} value={m.id}>{m.name} {m.rate != null ? `(${rupees(m.rate)}/${m.unit})` : ''}</option>)}</Select></Field>
      </div>
      <Button className="mt-3" size="sm" variant="soft" disabled={!from || !to} onClick={async () => { const n = await act('os_cproj_swap_material', { p_project: projectId, p_from: from, p_to: to }); if (n !== null) { setFrom(''); setTo(''); } }}>Change it</Button>
    </Card>
  );
}

// ─────────────────────────────────────────── questions: Costing answers what it knows, sends the rest on
const FROM: [string, WordKey][] = [['meeting', 'q_meeting'], ['client_call', 'q_client_call'], ['email', 'q_email'], ['own', 'q_own']];
const priRank = (q: ProjectQuestion) => (q.priority === 'high' ? 0 : q.priority === 'medium' ? 1 : 2);

function Questions({ p, act }: { p: ProjectView; act: Act }) {
  const { t } = useLang();
  const [add, setAdd] = useState({ question: '', item_codes: '', assumption: '', priority: 'medium', route: 'costing' });
  const [showDone, setShowDone] = useState(false);
  const editor = p.status !== 'cancelled' && (p.can_edit || p.can_reopen);
  const open = p.questions.filter((q) => q.status === 'open').sort((x, y) => priRank(x) - priRank(y) || x.sort - y.sort);
  const mine = open.filter((q) => q.route === 'costing');
  const des = open.filter((q) => q.route === 'designer');
  const cli = open.filter((q) => q.route === 'client');
  const done = p.questions.filter((q) => q.status !== 'open');
  return (
    <div className="space-y-5">
      <section>
        <div className="mb-2">
          <h3 className="text-base font-bold">{t('q_mine')} <span className="text-ms-muted">({mine.length})</span></h3>
          <p className="text-sm text-ms-muted">{t('q_mine_sub')}</p>
        </div>
        {mine.length === 0 && <Notice tone="ok">{t('q_all_done')}</Notice>}
        <div className="space-y-2">{mine.map((q) => <QuestionCard key={q.id} q={q} editor={editor} act={act} />)}</div>
      </section>

      {([['designer', des, 'q_designer', 'q_pdf_designer'], ['client', cli, 'q_client', 'q_pdf_client']] as const).map(([route, list, title, pdf]) => (
        <section key={route}>
          <div className="mb-2 flex flex-wrap items-center gap-2">
            <h3 className="text-base font-bold">{t(title)} <span className="text-ms-muted">({list.length})</span></h3>
            {list.length > 0 && <Link href={`/costing/projects/${p.id}/questions?to=${route}`} className="ml-auto"><Button size="sm" variant="ghost"><Printer className="mr-1 h-4 w-4" />{t(pdf)}</Button></Link>}
          </div>
          {list.length === 0 ? <p className="text-sm text-ms-muted">—</p> : <div className="space-y-2">{list.map((q) => <QuestionCard key={q.id} q={q} editor={editor} act={act} />)}</div>}
        </section>
      ))}

      {done.length > 0 && (
        <section>
          <button className="text-base font-bold hover:text-ms-accent" onClick={() => setShowDone(!showDone)}>{showDone ? '▾' : '▸'} {t('q_done')} <span className="text-ms-muted">({done.length})</span></button>
          {showDone && <div className="mt-2 space-y-2">{done.map((q) => <QuestionCard key={q.id} q={q} editor={editor} act={act} />)}</div>}
        </section>
      )}

      {editor && (
        <Card title={t('add_question')}>
          <div className="grid gap-2 sm:grid-cols-[120px_1fr_120px_150px]">
            <Input placeholder="Item codes" value={add.item_codes} onChange={(e) => setAdd({ ...add, item_codes: e.target.value })} />
            <Input placeholder="Question" value={add.question} onChange={(e) => setAdd({ ...add, question: e.target.value })} />
            <Select value={add.priority} onChange={(e) => setAdd({ ...add, priority: e.target.value })}>{(['high', 'medium', 'low'] as const).map((k) => <option key={k} value={k}>{t(k)}</option>)}</Select>
            <Select value={add.route} onChange={(e) => setAdd({ ...add, route: e.target.value })}>
              <option value="costing">{t('q_mine')}</option><option value="designer">{t('q_ask_designer')}</option><option value="client">{t('q_ask_client')}</option>
            </Select>
          </div>
          <Input className="mt-2" placeholder={`${t('assumption')}…`} value={add.assumption} onChange={(e) => setAdd({ ...add, assumption: e.target.value })} />
          <Button className="mt-2" size="sm" variant="soft" disabled={!add.question.trim()} onClick={async () => { const r = await act('os_cproj_question_save', { p_id: null, p_project: p.id, p: add }); if (r !== null) setAdd({ question: '', item_codes: '', assumption: '', priority: 'medium', route: 'costing' }); }}>Add</Button>
        </Card>
      )}
    </div>
  );
}

function QuestionCard({ q, editor, act }: { q: ProjectQuestion; editor: boolean; act: Act }) {
  const { t, lang } = useLang();
  const [ans, setAns] = useState(q.answer || '');
  const [from, setFrom] = useState(q.answer_from && FROM.some(([k]) => k === q.answer_from) ? q.answer_from : 'meeting');
  const [knowing, setKnowing] = useState(false);
  const tone = q.priority === 'high' ? 'bad' : q.priority === 'medium' ? 'warn' : 'neutral';
  const save = (p: Record<string, unknown>, ok?: string) => act('os_cproj_question_save', { p_id: q.id, p_project: null, p }, ok);
  const routedTo = q.route === 'designer' ? t('q_designer') : q.route === 'client' ? t('q_client') : null;
  const fromKey = FROM.find(([k]) => k === q.answer_from)?.[1];
  const fromLabel = q.answer_from === 'designer' ? t('q_designer') : q.answer_from === 'client' ? t('q_client') : fromKey ? t(fromKey) : null;
  const ansBox = (placeholder: string, payload: Record<string, unknown>) => (
    <div className="mt-2 flex flex-wrap gap-2">
      <Input className="min-w-[220px] flex-1" autoFocus placeholder={placeholder} value={ans} onChange={(e) => setAns(e.target.value)}
        onKeyDown={(e) => { if (e.key === 'Enter' && ans.trim()) save({ status: 'answered', answer: ans, ...payload }, 'Answer saved. Change the affected items if needed.'); }} />
      <VoiceButton defaultLang={lang} label={t('voice_speak')} stopLabel={t('voice_stop')} onText={(w) => setAns((x) => (x ? `${x} ${w}` : w))} />
      <Button size="sm" variant="primary" disabled={!ans.trim()} onClick={() => save({ status: 'answered', answer: ans, ...payload }, 'Answer saved. Change the affected items if needed.')}>{t('q_save')}</Button>
    </div>
  );
  return (
    <div className={`rounded-ms border bg-ms-surface p-3 ${q.status === 'open' ? 'border-ms-line' : 'border-ms-line/50'}`}>
      <div className="flex flex-wrap items-center gap-2 text-xs">
        <Badge tone={tone}>{t(q.priority)}</Badge>
        {q.item_codes && <b>{q.item_codes}</b>}
        {q.source !== 'manual' && <span className="flex items-center gap-0.5 text-ms-muted"><Sparkles className="h-3 w-3" />from the files</span>}
        {q.status === 'open' && routedTo && q.routed_at && <span className="text-ms-muted">· {routedTo} · {new Date(q.routed_at).toLocaleDateString('en-IN', { day: 'numeric', month: 'short' })}</span>}
        {q.status === 'answered' && <Badge tone="ok">{t('answered')}{fromLabel ? ` · ${fromLabel}` : ''}</Badge>}
        {q.status === 'dropped' && <Badge tone="neutral">{t('q_not_needed')}</Badge>}
        {editor && q.status === 'open' && (
          <select className="ml-auto rounded border border-ms-line bg-ms-surface px-1 py-0.5" value={q.priority} onChange={(e) => save({ priority: e.target.value })}>
            {(['high', 'medium', 'low'] as const).map((k) => <option key={k} value={k}>{t(k)}</option>)}
          </select>
        )}
      </div>
      <p className="mt-1 font-semibold">{q.question}</p>
      {q.why && <p className="text-sm text-ms-muted">{q.why}</p>}
      {q.assumption && <p className="mt-1 text-sm"><span className="text-ms-muted">{t('assumption')}:</span> {q.assumption}</p>}
      {q.status === 'answered' && q.answer && <p className="mt-1 text-sm text-ms-ok">{t('answer')}: {q.answer}</p>}

      {editor && q.status === 'open' && q.route === 'costing' && (
        knowing ? (
          <div className="mt-2 rounded-ms bg-ms-bg p-2">
            <div className="flex flex-wrap items-center gap-1.5 text-xs">
              <span className="text-ms-muted">{t('q_from')}</span>
              {FROM.map(([k, label]) => (
                <button key={k} onClick={() => setFrom(k)} className={`rounded-full border px-2.5 py-1 font-semibold ${from === k ? 'border-ms-ink bg-ms-ink text-ms-bg' : 'border-ms-line text-ms-muted'}`}>{t(label)}</button>
              ))}
              <button className="ml-auto text-ms-muted hover:text-ms-accent" onClick={() => setKnowing(false)}>✕</button>
            </div>
            {ansBox(`${t('answer')}…`, { answer_from: from })}
          </div>
        ) : (
          <div className="mt-2 flex flex-wrap gap-2">
            <Button size="sm" variant="primary" onClick={() => setKnowing(true)}><Check className="mr-1 h-4 w-4" />{t('q_i_know')}</Button>
            <Button size="sm" variant="soft" onClick={() => save({ route: 'designer' })}>{t('q_ask_designer')}</Button>
            <Button size="sm" variant="soft" onClick={() => save({ route: 'client' })}>{t('q_ask_client')}</Button>
            <Button size="sm" variant="ghost" onClick={() => save({ status: 'dropped' })}>{t('q_not_needed')}</Button>
          </div>
        )
      )}

      {editor && q.status === 'open' && q.route !== 'costing' && (
        <>
          {ansBox(t('q_reply'), {})}
          <div className="mt-1 flex gap-3 text-xs">
            <button className="text-ms-muted hover:text-ms-accent" onClick={() => save({ route: q.route === 'designer' ? 'client' : 'designer' })}>{q.route === 'designer' ? t('q_ask_client') : t('q_ask_designer')}</button>
            <button className="text-ms-muted hover:text-ms-accent" onClick={() => save({ route: 'costing' })}>{t('q_back')}</button>
            <button className="text-ms-muted hover:text-ms-accent" onClick={() => save({ status: 'dropped' })}>{t('q_not_needed')}</button>
          </div>
        </>
      )}
      {editor && q.status !== 'open' && <button className="mt-1 text-xs text-ms-muted hover:text-ms-accent" onClick={() => save({ status: 'open' })}>Open again</button>}
    </div>
  );
}
