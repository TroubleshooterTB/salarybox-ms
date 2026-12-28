'use client';

// Every costing ever done, to look back: search across projects, items, Sales requests, cost sheets and materials,
// and the full list of projects (none are deleted). Each cost sheet keeps every saved version on its own page.

import Link from 'next/link';
import { useEffect, useState } from 'react';
import { Badge, Card, Notice, PageHeader } from '@ms/ui/components';
import { Search } from 'lucide-react';
import { supabase } from '@/lib/supabase';
import { rupees } from '@/lib/costing';
import { type ProjectListRow, STATUS_LABEL, STATUS_TONE } from '@/lib/costingProjects';
import { useLang } from '@/lib/costingLang';
import { when } from '@/lib/sales';

interface Hit { kind: string; id: string; ref: string | null; title: string; sub: string | null; at: string | null; parent: string | null }
const KIND: Record<string, string> = { project: 'Project', item: 'Project item', request: 'Sales request', sheet: 'Cost sheet', material: 'Material' };
const href = (h: Hit) => h.kind === 'project' ? `/costing/projects/${h.id}` : h.kind === 'item' ? `/costing/projects/${h.parent}?item=${h.id}`
  : h.kind === 'request' ? `/costing/requests/${h.id}` : h.kind === 'sheet' ? `/costing/sheets/${h.id}` : '/costing/rates';

export default function History() {
  const { t } = useLang();
  const [q, setQ] = useState('');
  const [hits, setHits] = useState<Hit[] | null>(null);
  const [projects, setProjects] = useState<ProjectListRow[]>([]);
  useEffect(() => { supabase.rpc('os_cproj_list').then(({ data }) => setProjects((data as ProjectListRow[]) || [])); }, []);
  useEffect(() => {
    const s = q.trim();
    if (s.length < 2) { setHits(null); return; }
    const h = setTimeout(async () => { const { data } = await supabase.rpc('os_costing_search', { p_q: s }); setHits((data as Hit[]) || []); }, 250);
    return () => clearTimeout(h);
  }, [q]);
  return (
    <>
      <PageHeader title={t('history')} subtitle="Nothing done in Costing is thrown away: every project, every item's earlier costings, every saved version of a cost sheet and the photos of the working papers stay here." />
      <div className="mb-5 flex items-center gap-2 rounded-ms border border-ms-line bg-ms-surface px-3 py-2.5 focus-within:border-ms-ink">
        <Search className="h-4 w-4 text-ms-muted" />
        <input autoFocus className="w-full bg-transparent text-sm outline-none" value={q} onChange={(e) => setQ(e.target.value)} placeholder={t('search_all')} />
      </div>
      {hits && (
        <Card title={`${hits.length} found`} className="mb-5">
          {hits.length === 0 ? <p className="text-sm text-ms-muted">{t('nothing')}</p> : (
            <ul className="divide-y divide-ms-line">
              {hits.map((h) => (
                <li key={h.kind + h.id}><Link href={href(h)} className="flex items-center gap-3 py-2 text-sm hover:bg-ms-surface-2">
                  <span className="w-24 shrink-0"><Badge>{KIND[h.kind] || h.kind}</Badge></span>
                  <span className="min-w-0 flex-1 truncate"><b>{h.ref}</b> {h.title}</span>
                  <span className="hidden shrink-0 truncate text-xs text-ms-muted sm:block">{h.sub}</span>
                  <span className="w-24 shrink-0 text-right text-xs text-ms-muted">{h.at ? when(h.at, false) : ''}</span>
                </Link></li>
              ))}
            </ul>
          )}
        </Card>
      )}
      <Card title={`${t('projects')} (${projects.length})`}>
        {projects.length === 0 ? <Notice>{t('nothing')}</Notice> : (
          <ul className="divide-y divide-ms-line text-sm">
            {projects.map((p) => (
              <li key={p.id}><Link href={`/costing/projects/${p.id}`} className="flex items-center gap-3 py-2 hover:bg-ms-surface-2">
                <span className="min-w-0 flex-1 truncate"><b>{p.number}</b> {p.name} <span className="text-xs text-ms-muted">{p.client}</span></span>
                <span className="shrink-0 tabular-nums">{p.totals.mrp ? rupees(p.totals.mrp) : ''}</span>
                <Badge tone={STATUS_TONE[p.status]}>{STATUS_LABEL[p.status]}</Badge>
                <span className="w-24 shrink-0 text-right text-xs text-ms-muted">{when(p.updated_at, false)}</span>
              </Link></li>
            ))}
          </ul>
        )}
      </Card>
    </>
  );
}
