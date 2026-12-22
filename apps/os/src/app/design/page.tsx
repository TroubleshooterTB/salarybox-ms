'use client';

// Design jobs: the designer's queue (mine first), what waits on the customer, what is ready to freeze.

import Link from 'next/link';
import { useCallback, useEffect, useMemo, useState } from 'react';
import { Badge, Input, Notice, PageHeader, Stat } from '@ms/ui/components';
import { Clock, PenTool, Ruler, UserCheck } from 'lucide-react';
import { supabase } from '@/lib/supabase';
import useStore from '@/store';
import { JOB_STATUS, JOB_TONE, type JobRow, dueLabel } from '@/lib/design';

type Tab = 'mine' | 'open' | 'customer' | 'freeze' | 'frozen';

export default function DesignJobsPage() {
  const { session } = useStore();
  const me = session?.user?.id;
  const [rows, setRows] = useState<JobRow[]>([]);
  const [loaded, setLoaded] = useState(false);
  const [tab, setTab] = useState<Tab>('mine');
  const [q, setQ] = useState('');

  const load = useCallback(async () => {
    const { data } = await supabase.from('design_job_list').select('*').order('due_at').limit(500);
    setRows((data as JobRow[]) || []);
    setLoaded(true);
  }, []);
  useEffect(() => { load(); }, [load]);

  const lead = rows.some((r) => r.is_lead);
  const active = rows.filter((r) => r.status !== 'frozen' && r.status !== 'cancelled');
  const lists: Record<Tab, JobRow[]> = useMemo(() => ({
    mine: active.filter((r) => r.designer_id === me),
    open: active,
    customer: active.filter((r) => r.waiting_customer > 0),
    freeze: active.filter((r) => r.freeze_missing.length === 0),
    frozen: rows.filter((r) => r.status === 'frozen').sort((a, b) => (b.frozen_at || '').localeCompare(a.frozen_at || '')),
  }), [rows, active, me]);
  useEffect(() => { if (loaded && lists.mine.length === 0 && active.length > 0) setTab('open'); }, [loaded]); // eslint-disable-line react-hooks/exhaustive-deps

  const s = q.trim().toLowerCase();
  const shown = lists[tab].filter((r) => !s || [r.order_ref, r.contact_name, r.site_city, r.designer_name].some((x) => x?.toLowerCase().includes(s)));
  const tabs: [Tab, string][] = [['mine', 'Mine'], ['open', 'All open'], ['customer', 'With the customer'], ['freeze', 'Ready for final sign-off'], ['frozen', 'Signed off']];

  return (
    <>
      <PageHeader title="Design jobs" subtitle="Custom lines from released orders. Drawings go to the customer, technical drawings to the Design Lead, then the final design sign-off." />
      <div className="mb-5 grid grid-cols-2 gap-3 md:grid-cols-4">
        <Stat label="Mine, open" value={lists.mine.length} icon={<PenTool />} tone={lists.mine.length ? 'accent' : 'neutral'} />
        <Stat label="Overdue" value={(lead ? active : lists.mine).filter((r) => r.overdue).length} icon={<Clock />} tone={(lead ? active : lists.mine).some((r) => r.overdue) ? 'bad' : 'ok'} />
        <Stat label="With the customer" value={lists.customer.length} icon={<UserCheck />} />
        <Stat label={lead ? 'Technical drawings to approve' : 'Ready for final sign-off'} value={lead ? active.reduce((n, r) => n + r.waiting_lead, 0) : lists.freeze.length} icon={<Ruler />} tone="warn" />
      </div>
      <div className="mb-4 flex flex-wrap items-center gap-2">
        {tabs.map(([k, label]) => (
          <button key={k} onClick={() => setTab(k)}
            className={`rounded-ms border px-3 py-1.5 text-sm font-semibold ${tab === k ? 'border-ms-ink bg-ms-ink text-ms-bg' : 'border-ms-line text-ms-muted hover:text-ms-ink'}`}>
            {label} ({lists[k].length})
          </button>
        ))}
        <Input value={q} onChange={(e) => setQ(e.target.value)} placeholder="Search order, customer, city" className="ml-auto w-full sm:w-64" />
      </div>
      {!loaded ? <p className="text-sm text-ms-muted">Loading…</p> : shown.length === 0 ? (
        <Notice>{tab === 'mine' ? 'No design jobs on you. New ones arrive when an order with custom lines is released.' : 'Nothing here.'}</Notice>
      ) : (
        <ul className="grid gap-3 md:grid-cols-2">
          {shown.map((j) => (
            <li key={j.id}>
              <Link href={`/design/jobs/${j.id}`} className="block rounded-ms border border-ms-line bg-ms-surface p-4 transition hover:border-ms-ink">
                <div className="flex items-start justify-between gap-2">
                  <div className="min-w-0">
                    <div className="font-bold">{j.order_ref}{j.contact_name && <span className="font-semibold text-ms-muted"> · {j.contact_name}</span>}</div>
                    <div className="text-xs text-ms-muted">{[j.site_city, j.brand_code, j.salesperson_name].filter(Boolean).join(' · ')}</div>
                  </div>
                  <Badge tone={JOB_TONE[j.status]}>{JOB_STATUS[j.status]}</Badge>
                </div>
                <div className="mt-3 flex flex-wrap items-center gap-x-3 gap-y-1 text-xs">
                  <span>{j.line_count} line{j.line_count === 1 ? '' : 's'}</span>
                  <span>{j.designer_name || <span className="text-ms-warn">No designer</span>}</span>
                  {j.status === 'frozen' ? <span className="text-ms-ok">Frozen</span>
                    : <span className={j.overdue ? 'font-semibold text-ms-bad' : 'text-ms-muted'}>{dueLabel(j.due_at)}</span>}
                  {j.waiting_customer > 0 && <span className="text-ms-warn">{j.waiting_customer} with customer</span>}
                  {j.waiting_lead > 0 && <span className="text-ms-warn">{j.waiting_lead} for Design Lead</span>}
                  {j.open_changes > 0 && <span className="font-semibold text-ms-bad">{j.open_changes} change request</span>}
                  {j.reopened_count > 0 && <span className="text-ms-muted">reopened ×{j.reopened_count}</span>}
                </div>
                {j.status !== 'frozen' && (
                  <div className="mt-2 h-1.5 overflow-hidden rounded-full bg-ms-surface-2">
                    <div className="h-full bg-ms-ok" style={{ width: `${Math.max(4, 100 - Math.min(100, j.freeze_missing.length * 100 / Math.max(1, j.line_count * 2)))}%` }} />
                  </div>
                )}
              </Link>
            </li>
          ))}
        </ul>
      )}
    </>
  );
}
