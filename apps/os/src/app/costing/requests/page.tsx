'use client';

// Costing queue: every request from Sales with its 24 h target (8 h when urgent). Mine first for the Cost
// Accountant, "Tagged for me" for the Production Engineer, prices waiting for the GM / MD.

import Link from 'next/link';
import { useCallback, useEffect, useMemo, useState } from 'react';
import { Badge, Input, Notice, PageHeader, Stat } from '@ms/ui/components';
import { BadgeCheck, Calculator, Clock, Gauge, Timer } from 'lucide-react';
import { supabase } from '@/lib/supabase';
import { REQ_STATUS, REQ_TONE, type QueueRow, isOpenReq, pct, rupees, slaLabel } from '@/lib/costing';
import { ago } from '@/lib/sales';

type Tab = 'mine' | 'tagged' | 'open' | 'need_info' | 'approval' | 'done' | 'all';

export default function CostingRequests() {
  const [rows, setRows] = useState<QueueRow[]>([]);
  const [loaded, setLoaded] = useState(false);
  const [tab, setTab] = useState<Tab>('mine');
  const [q, setQ] = useState('');

  const load = useCallback(async () => {
    const { data } = await supabase.from('costing_queue').select('*').order('created_at', { ascending: false }).limit(500);
    setRows((data as QueueRow[]) || []);
    setLoaded(true);
  }, []);
  useEffect(() => { load(); }, [load]);

  const open = rows.filter((r) => isOpenReq(r.status));
  const lists: Record<Tab, QueueRow[]> = useMemo(() => ({
    mine: open.filter((r) => r.mine).sort((a, b) => (a.due_at || '').localeCompare(b.due_at || '')),
    tagged: open.filter((r) => r.tagged_me),
    open: [...open].sort((a, b) => (a.due_at || '').localeCompare(b.due_at || '')),
    need_info: rows.filter((r) => r.status === 'need_info'),
    approval: rows.filter((r) => r.status === 'waiting_approval'),
    done: rows.filter((r) => r.status === 'costed' || r.status === 'approved'),
    all: rows,
  }), [rows, open]);
  useEffect(() => {
    if (!loaded) return;
    if (lists.mine.length) return;
    setTab(lists.tagged.length ? 'tagged' : lists.approval.length && !open.length ? 'approval' : 'open');
  }, [loaded]); // eslint-disable-line react-hooks/exhaustive-deps

  const priced = rows.filter((r) => r.turnaround_hours != null);
  const avg = priced.length ? priced.reduce((n, r) => n + Number(r.turnaround_hours), 0) / priced.length : null;
  const within = priced.length ? priced.filter((r) => Number(r.turnaround_hours) <= 24).length / priced.length * 100 : null;
  const s = q.trim().toLowerCase();
  const shown = lists[tab].filter((r) => !s || [r.number, r.title, r.requested_by_name, r.assigned_name, r.brand_code].some((x) => x?.toLowerCase().includes(s)));
  const tabs: [Tab, string][] = [['mine', 'Mine'], ['tagged', 'Tagged for me'], ['open', 'All open'], ['need_info', 'Waiting for Sales'],
    ['approval', 'With GM / MD'], ['done', 'Priced'], ['all', 'All']];

  return (
    <>
      <PageHeader title="Requests from Sales" subtitle="Custom items from Sales. Start from a similar sheet, price it, and Sales gets the MRP only." />
      <div className="mb-5 grid grid-cols-2 gap-3 md:grid-cols-5">
        <Stat label="Open" value={open.length} icon={<Calculator />} tone={open.length ? 'accent' : 'neutral'} />
        <Stat label="Overdue" value={open.filter((r) => r.overdue).length} icon={<Clock />} tone={open.some((r) => r.overdue) ? 'bad' : 'ok'} />
        <Stat label="With GM / MD" value={lists.approval.length} icon={<BadgeCheck />} tone={lists.approval.length ? 'warn' : 'neutral'} />
        <Stat label="Average turnaround" value={avg == null ? '—' : `${avg.toFixed(1)} h`} icon={<Timer />} />
        <Stat label="Within 24 h" value={within == null ? '—' : pct(within, 0)} icon={<Gauge />} tone="ok" />
      </div>
      <div className="mb-4 flex flex-wrap items-center gap-2">
        {tabs.map(([k, label]) => (
          <button key={k} onClick={() => setTab(k)}
            className={`rounded-ms border px-3 py-1.5 text-sm font-semibold ${tab === k ? 'border-ms-ink bg-ms-ink text-ms-bg' : 'border-ms-line text-ms-muted hover:text-ms-ink'}`}>
            {label} ({lists[k].length})
          </button>
        ))}
        <Input value={q} onChange={(e) => setQ(e.target.value)} placeholder="Search number, item, salesperson" className="ml-auto w-full sm:w-64" />
      </div>
      {!loaded ? <p className="text-sm text-ms-muted">Loading…</p> : shown.length === 0 ? (
        <Notice>{tab === 'mine' ? 'Nothing on you. New requests are given to the Cost Accountant with the fewest open ones.' : 'Nothing here.'}</Notice>
      ) : (
        <ul className="grid gap-3 md:grid-cols-2">
          {shown.map((r) => {
            const sla = slaLabel(r.due_at, r.paused_at, !isOpenReq(r.status));
            const below = r.margin_pct != null && r.floor_pct != null && Number(r.margin_pct) < Number(r.floor_pct);
            return (
              <li key={r.id}>
                <Link href={`/costing/requests/${r.id}`} className="block rounded-ms border border-ms-line bg-ms-surface p-4 transition hover:border-ms-ink">
                  <div className="flex items-start justify-between gap-2">
                    <div className="min-w-0">
                      <div className="font-bold">{r.number} {r.urgent && <Badge tone="bad">Urgent</Badge>}</div>
                      <div className="truncate text-sm">{r.title} <span className="text-ms-muted">× {Number(r.qty)}</span></div>
                      <div className="text-xs text-ms-muted">{[r.brand_code, r.requested_by_name, ago(r.created_at)].filter(Boolean).join(' · ')}</div>
                    </div>
                    <Badge tone={REQ_TONE[r.status]}>{REQ_STATUS[r.status]}</Badge>
                  </div>
                  <div className="mt-3 flex flex-wrap items-center gap-x-3 gap-y-1 text-xs">
                    <span className={sla.tone === 'bad' ? 'font-semibold text-ms-bad' : sla.tone === 'warn' ? 'text-ms-warn' : 'text-ms-muted'}>{sla.text}</span>
                    <span>{r.assigned_name || <span className="text-ms-warn">Not assigned</span>}</span>
                    {r.engineer_name && <span className="text-ms-muted">Engineer: {r.engineer_name}</span>}
                    {r.escalation_level > 0 && <span className="font-semibold text-ms-bad">Escalated{r.escalation_level > 1 ? ' to MD' : ' to GM'}</span>}
                    {r.unit_cost != null && Number(r.unit_cost) > 0 && <span className="text-ms-muted">Cost {rupees(r.unit_cost)}</span>}
                    {r.offered_unit_mrp != null && <span>MRP {rupees(r.offered_unit_mrp)}</span>}
                    {r.margin_pct != null && <span className={below ? 'font-semibold text-ms-bad' : 'text-ms-ok'}>Margin {pct(r.margin_pct)}</span>}
                    {r.approval_reason && <span className="text-ms-warn">{r.approval_reason}</span>}
                  </div>
                </Link>
              </li>
            );
          })}
        </ul>
      )}
    </>
  );
}
