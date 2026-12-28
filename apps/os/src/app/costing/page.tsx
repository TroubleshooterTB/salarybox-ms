'use client';

// Costing desk: one place for everything waiting for the Cost Accountant (projects and single requests from Sales),
// most urgent first, with one search over every costing ever done.

import Link from 'next/link';
import { useEffect, useMemo, useState } from 'react';
import { Badge, Button, Notice, PageHeader, Stat } from '@ms/ui/components';
import { BadgeCheck, Calculator, Clock, FileStack, ListChecks, Search, Timer } from 'lucide-react';
import { supabase } from '@/lib/supabase';
import { type QueueRow, REQ_STATUS, REQ_TONE, isOpenReq, slaLabel } from '@/lib/costing';
import { type ProjectListRow, STATUS_LABEL, STATUS_TONE, progress } from '@/lib/costingProjects';
import { useLang } from '@/lib/costingLang';
import { ago } from '@/lib/sales';

interface Hit { kind: string; id: string; ref: string | null; title: string; sub: string | null; parent: string | null }
const hitHref = (h: Hit) => h.kind === 'project' ? `/costing/projects/${h.id}` : h.kind === 'item' ? `/costing/projects/${h.parent}?item=${h.id}`
  : h.kind === 'request' ? `/costing/requests/${h.id}` : h.kind === 'sheet' ? `/costing/sheets/${h.id}` : '/costing/rates';
const KIND: Record<string, string> = { project: 'Project', item: 'Item', request: 'Request', sheet: 'Cost sheet', material: 'Material' };

type Work = { key: string; kind: 'project' | 'request'; href: string; title: string; sub: string; due: string | null; overdue: boolean; badge: React.ReactNode; mine: boolean; extra?: React.ReactNode };

export default function CostingDesk() {
  const { t } = useLang();
  const [reqs, setReqs] = useState<QueueRow[]>([]);
  const [projects, setProjects] = useState<ProjectListRow[]>([]);
  const [loaded, setLoaded] = useState(false);
  const [error, setError] = useState('');
  const [q, setQ] = useState('');
  const [hits, setHits] = useState<Hit[]>([]);
  const [mineOnly, setMineOnly] = useState(true);

  useEffect(() => {
    (async () => {
      const [r, p] = await Promise.all([
        supabase.from('costing_queue').select('*').order('created_at', { ascending: false }).limit(500),
        supabase.rpc('os_cproj_list'),
      ]);
      if (p.error) setError(p.error.message);
      setReqs((r.data as QueueRow[]) || []);
      setProjects((p.data as ProjectListRow[]) || []);
      setLoaded(true);
    })();
  }, []);
  useEffect(() => {
    const s = q.trim();
    if (s.length < 2) { setHits([]); return; }
    const h = setTimeout(async () => { const { data } = await supabase.rpc('os_costing_search', { p_q: s }); setHits((data as Hit[]) || []); }, 250);
    return () => clearTimeout(h);
  }, [q]);

  const today = new Date().toISOString().slice(0, 10);
  const work: Work[] = useMemo(() => {
    const w: Work[] = [];
    for (const p of projects.filter((x) => x.status === 'to_cost' || x.status === 'waiting_approval')) {
      w.push({ key: 'p' + p.id, kind: 'project', href: `/costing/projects/${p.id}`, title: `${p.number} · ${p.name}`,
        sub: [p.client, `${p.totals.items} items`, p.owner_name].filter(Boolean).join(' · '), due: p.due_on, overdue: !!p.due_on && p.due_on < today,
        badge: <Badge tone={STATUS_TONE[p.status]}>{STATUS_LABEL[p.status]}</Badge>, mine: p.mine,
        extra: <div className="mt-2 flex items-center gap-2 text-xs"><div className="h-1.5 flex-1 overflow-hidden rounded-full bg-ms-surface-2">
          <div className="h-full bg-ms-ok" style={{ width: `${progress(p.totals)}%` }} /></div>
          <span className="tabular-nums text-ms-muted">{p.totals.confirmed}/{p.totals.items}</span>
          {p.totals.open_questions > 0 && <span className="text-ms-warn">{p.totals.open_questions} ?</span>}</div> });
    }
    for (const r of reqs.filter((x) => isOpenReq(x.status) || x.status === 'waiting_approval')) {
      const sla = slaLabel(r.due_at, r.paused_at, false);
      w.push({ key: 'r' + r.id, kind: 'request', href: `/costing/requests/${r.id}`, title: `${r.number} · ${r.title}`,
        sub: [r.brand_code, `× ${Number(r.qty)}`, r.requested_by_name, ago(r.created_at)].filter(Boolean).join(' · '),
        due: r.due_at, overdue: r.overdue, badge: <Badge tone={REQ_TONE[r.status]}>{REQ_STATUS[r.status]}</Badge>, mine: r.mine || r.tagged_me,
        extra: <div className={`mt-2 text-xs ${sla.tone === 'bad' ? 'font-semibold text-ms-bad' : sla.tone === 'warn' ? 'text-ms-warn' : 'text-ms-muted'}`}>{sla.text}{r.urgent ? ' · Urgent' : ''}</div> });
    }
    return w.sort((a, b) => Number(b.overdue) - Number(a.overdue) || (a.due || '9').localeCompare(b.due || '9'));
  }, [projects, reqs, today]);
  const shown = work.filter((w) => !mineOnly || w.mine);

  const openReqs = reqs.filter((r) => isOpenReq(r.status));
  const itemsToCheck = projects.filter((p) => p.status === 'to_cost').reduce((n, p) => n + p.totals.to_check + p.totals.to_cost, 0);
  const month = today.slice(0, 7);
  const doneMonth = projects.filter((p) => (p.status === 'approved' || p.status === 'sent') && p.updated_at.slice(0, 7) === month).length
    + reqs.filter((r) => (r.status === 'costed' || r.status === 'approved') && (r.created_at || '').slice(0, 7) === month).length;
  const priced = reqs.filter((r) => r.turnaround_hours != null);
  const avg = priced.length ? priced.reduce((n, r) => n + Number(r.turnaround_hours), 0) / priced.length : null;

  return (
    <>
      <PageHeader title={t('desk')} subtitle={t('desk_sub')} actions={<>
        <Link href="/costing/projects/new"><Button variant="accent"><FileStack className="mr-1 h-4 w-4" />{t('new_project')}</Button></Link>
        <Link href="/costing/calculator"><Button variant="ghost"><Calculator className="mr-1 h-4 w-4" />{t('new_product')}</Button></Link>
      </>} />
      <div className="relative mb-5">
        <div className="flex items-center gap-2 rounded-ms border border-ms-line bg-ms-surface px-3 py-2.5 focus-within:border-ms-ink">
          <Search className="h-4 w-4 text-ms-muted" />
          <input className="w-full bg-transparent text-sm outline-none" value={q} onChange={(e) => setQ(e.target.value)} placeholder={t('search_all')} />
        </div>
        {hits.length > 0 && (
          <ul className="absolute z-30 mt-1 max-h-96 w-full overflow-y-auto rounded-ms border border-ms-line bg-ms-surface shadow-lg">
            {hits.map((h) => (
              <li key={h.kind + h.id}><Link href={hitHref(h)} className="flex items-center gap-3 px-3 py-2 text-sm hover:bg-ms-surface-2">
                <Badge>{KIND[h.kind] || h.kind}</Badge>
                <span className="min-w-0 flex-1 truncate"><b>{h.ref}</b> {h.title}</span>
                <span className="shrink-0 truncate text-xs text-ms-muted">{h.sub}</span>
              </Link></li>
            ))}
          </ul>
        )}
      </div>
      {error && <div className="mb-3"><Notice tone="warn">{error}</Notice></div>}
      <div className="mb-6 grid grid-cols-2 gap-3 md:grid-cols-5">
        <Stat label={t('waiting_you')} value={work.filter((w) => w.mine).length} icon={<ListChecks />} tone="accent" />
        <Stat label={t('overdue')} value={work.filter((w) => w.overdue).length} icon={<Clock />} tone={work.some((w) => w.overdue) ? 'bad' : 'ok'} />
        <Stat label={t('items_to_check')} value={itemsToCheck} icon={<FileStack />} tone={itemsToCheck ? 'warn' : 'neutral'} />
        <Stat label={t('with_gm')} value={projects.filter((p) => p.status === 'waiting_approval').length + reqs.filter((r) => r.status === 'waiting_approval').length} icon={<BadgeCheck />} />
        <Stat label={t('turnaround')} value={avg == null ? '—' : `${avg.toFixed(1)} h`} icon={<Timer />} note={`${t('done_month')}: ${doneMonth}`} />
      </div>
      <div className="mb-3 flex items-center gap-2">
        <h2 className="text-base font-bold">{t('work_list')}</h2>
        <div className="ml-auto flex gap-1 text-xs">
          {[true, false].map((v) => (
            <button key={String(v)} onClick={() => setMineOnly(v)} className={`rounded-full border px-3 py-1 font-semibold ${mineOnly === v ? 'border-ms-ink bg-ms-ink text-ms-bg' : 'border-ms-line text-ms-muted'}`}>
              {v ? t('waiting_you') : 'All'} ({v ? work.filter((w) => w.mine).length : work.length})
            </button>
          ))}
        </div>
      </div>
      {!loaded ? <p className="text-sm text-ms-muted">…</p> : shown.length === 0 ? <Notice>{t('nothing')}</Notice> : (
        <ul className="grid gap-3 md:grid-cols-2">
          {shown.map((w) => (
            <li key={w.key}>
              <Link href={w.href} className={`block rounded-ms border bg-ms-surface p-4 transition hover:border-ms-ink ${w.overdue ? 'border-ms-bad/60' : 'border-ms-line'}`}>
                <div className="flex items-start justify-between gap-2">
                  <div className="min-w-0">
                    <div className="flex items-center gap-2 text-[11px] font-bold uppercase tracking-wider text-ms-muted">
                      {w.kind === 'project' ? <FileStack className="h-3.5 w-3.5" /> : <Calculator className="h-3.5 w-3.5" />}{w.kind === 'project' ? t('project') : t('requests')}
                    </div>
                    <div className="truncate font-bold">{w.title}</div>
                    <div className="truncate text-xs text-ms-muted">{w.sub}</div>
                  </div>
                  {w.badge}
                </div>
                {w.extra}
              </Link>
            </li>
          ))}
        </ul>
      )}
      {openReqs.length === 0 && projects.length === 0 && loaded && (
        <div className="mt-6 rounded-ms border border-dashed border-ms-line p-6 text-center text-sm text-ms-muted">
          {t('new_project')} → <Link className="font-semibold text-ms-accent" href="/costing/projects/new">{t('open')}</Link>
        </div>
      )}
    </>
  );
}
