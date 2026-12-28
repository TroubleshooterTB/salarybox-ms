'use client';

// Every costing project ever made (none are deleted), newest first, with progress and value.
import Link from 'next/link';
import { useEffect, useState } from 'react';
import { Badge, Button, Input, Notice, PageHeader } from '@ms/ui/components';
import { supabase } from '@/lib/supabase';
import { rupees } from '@/lib/costing';
import { type ProjectListRow, type ProjectStatus, STATUS_LABEL, STATUS_TONE, progress } from '@/lib/costingProjects';
import { useLang } from '@/lib/costingLang';
import { when } from '@/lib/sales';

const TABS: (ProjectStatus | 'all')[] = ['to_cost', 'waiting_approval', 'approved', 'sent', 'all'];

export default function Projects() {
  const { t } = useLang();
  const [rows, setRows] = useState<ProjectListRow[] | null>(null);
  const [error, setError] = useState('');
  const [tab, setTab] = useState<ProjectStatus | 'all'>('to_cost');
  const [q, setQ] = useState('');
  useEffect(() => { supabase.rpc('os_cproj_list').then(({ data, error: e }) => { if (e) setError(e.message); setRows((data as ProjectListRow[]) || []); }); }, []);
  const s = q.trim().toLowerCase();
  const shown = (rows || []).filter((r) => (tab === 'all' || r.status === tab) && (!s || [r.number, r.name, r.client].some((x) => x?.toLowerCase().includes(s))));
  return (
    <>
      <PageHeader title={t('projects')} subtitle="A client's whole spec pack costed as one job: read by the AI, costed item by item, checked, approved, sent to Sales."
        actions={<Link href="/costing/projects/new"><Button variant="accent">{t('new_project')}</Button></Link>} />
      {error && <Notice tone="bad">{error}</Notice>}
      <div className="mb-4 flex flex-wrap items-center gap-2">
        {TABS.map((k) => (
          <button key={k} onClick={() => setTab(k)} className={`rounded-ms border px-3 py-1.5 text-sm font-semibold ${tab === k ? 'border-ms-ink bg-ms-ink text-ms-bg' : 'border-ms-line text-ms-muted hover:text-ms-ink'}`}>
            {k === 'all' ? 'All' : STATUS_LABEL[k]} ({(rows || []).filter((r) => k === 'all' || r.status === k).length})
          </button>
        ))}
        <Input value={q} onChange={(e) => setQ(e.target.value)} placeholder="Search number, name, client" className="ml-auto w-full sm:w-64" />
      </div>
      {!rows ? <p className="text-sm text-ms-muted">…</p> : shown.length === 0 ? <Notice>{t('nothing')}</Notice> : (
        <div className="overflow-x-auto rounded-ms border border-ms-line">
          <table className="w-full text-sm">
            <thead className="bg-ms-surface-2 text-left text-[11px] uppercase tracking-wider text-ms-muted">
              <tr><th className="px-3 py-2">{t('project')}</th><th className="px-3 py-2">Progress</th><th className="px-3 py-2 text-right">{t('items')}</th>
                <th className="px-3 py-2 text-right">{t('mrp')} {t('total')}</th><th className="px-3 py-2">Status</th><th className="px-3 py-2">{t('due')}</th></tr>
            </thead>
            <tbody>
              {shown.map((r) => (
                <tr key={r.id} className="border-t border-ms-line hover:bg-ms-surface-2">
                  <td className="px-3 py-2"><Link href={`/costing/projects/${r.id}`} className="font-semibold hover:underline">{r.number} · {r.name}</Link>
                    <div className="text-xs text-ms-muted">{[r.client, r.owner_name, `updated ${when(r.updated_at, false)}`].filter(Boolean).join(' · ')}</div></td>
                  <td className="px-3 py-2 w-40"><div className="h-1.5 overflow-hidden rounded-full bg-ms-surface-2"><div className="h-full bg-ms-ok" style={{ width: `${progress(r.totals)}%` }} /></div>
                    <div className="mt-0.5 text-[11px] text-ms-muted">{r.totals.confirmed}/{r.totals.items} {t('confirmed').toLowerCase()}{r.totals.open_questions ? ` · ${r.totals.open_questions} ?` : ''}</div></td>
                  <td className="px-3 py-2 text-right tabular-nums">{r.totals.items}</td>
                  <td className="px-3 py-2 text-right tabular-nums">{r.totals.mrp ? rupees(r.totals.mrp) : '—'}</td>
                  <td className="px-3 py-2"><Badge tone={STATUS_TONE[r.status]}>{STATUS_LABEL[r.status]}</Badge>{r.read_status === 'reading' && <Badge tone="warn">Reading</Badge>}</td>
                  <td className="px-3 py-2 text-xs">{r.due_on ? when(r.due_on, false) : '—'}</td>
                </tr>
              ))}
            </tbody>
          </table>
        </div>
      )}
    </>
  );
}
