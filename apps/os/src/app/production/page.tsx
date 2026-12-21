'use client';

// BOMs and routes by order: what the Production Engineer still has to check, what is checked and waits for
// design freeze (or a lock), and what is locked for purchase and the floor.

import Link from 'next/link';
import { useCallback, useEffect, useMemo, useState } from 'react';
import { Badge, Input, Notice, PageHeader, Stat } from '@ms/ui/components';
import { supabase } from '@/lib/supabase';
import useStore from '@/store';
import { dueLabel } from '@/lib/design';
import { BOM_STATUS, BOM_TONE, ORDER_KIND, type ProdOrderRow } from '@/lib/production';

type Tab = 'check' | 'checked' | 'locked' | 'prototype';

export default function ProductionPage() {
  const { session } = useStore();
  const me = session?.user?.id;
  const [rows, setRows] = useState<ProdOrderRow[]>([]);
  const [loaded, setLoaded] = useState(false);
  const [tab, setTab] = useState<Tab>('check');
  const [q, setQ] = useState('');

  const load = useCallback(async () => {
    const { data } = await supabase.from('production_order_list').select('*').order('released_at', { ascending: false }).limit(500);
    setRows((data as ProdOrderRow[]) || []);
    setLoaded(true);
  }, []);
  useEffect(() => { load(); }, [load]);

  const lists: Record<Tab, ProdOrderRow[]> = useMemo(() => ({
    check: rows.filter((r) => r.draft_count > 0).sort((a, b) => (a.check_due_at || '9').localeCompare(b.check_due_at || '9')),
    checked: rows.filter((r) => r.bom_status === 'checked'),
    locked: rows.filter((r) => r.bom_status === 'locked'),
    prototype: rows.filter((r) => r.order_kind === 'prototype'),
  }), [rows]);

  const s = q.trim().toLowerCase();
  const shown = lists[tab].filter((r) => !s || [r.number, r.contact_name, r.brand_code].some((x) => x?.toLowerCase().includes(s)));
  const tabs: [Tab, string][] = [['check', 'To check'], ['checked', 'Checked'], ['locked', 'Locked'], ['prototype', 'Prototypes']];
  const overdue = lists.check.filter((r) => r.check_due_at && new Date(r.check_due_at).getTime() < Date.now()).length;

  return (
    <>
      <PageHeader title="Materials and making steps"
        subtitle="Every order that starts gets a draft materials list and making steps for each item, from its cost sheet and finish choices. Check them; the final design sign-off (or a lock for standard orders) locks them." />
      <div className="mb-5 grid grid-cols-2 gap-3 md:grid-cols-4">
        <Stat label="Orders to check" value={lists.check.length} note={lists.check.filter((r) => r.check_assigned_to === me).length + ' on you'} />
        <Stat label="Overdue checks" value={overdue} />
        <Stat label="Items with problems" value={rows.reduce((n, r) => n + r.issue_count, 0)} />
        <Stat label="Locked orders" value={lists.locked.length} />
      </div>
      <div className="mb-4 flex flex-wrap items-center gap-2">
        {tabs.map(([k, label]) => (
          <button key={k} onClick={() => setTab(k)}
            className={`rounded-ms border px-3 py-1.5 text-sm font-semibold ${tab === k ? 'border-ms-ink bg-ms-ink text-ms-bg' : 'border-ms-line text-ms-muted hover:text-ms-ink'}`}>
            {label} ({lists[k].length})
          </button>
        ))}
        <Input value={q} onChange={(e) => setQ(e.target.value)} placeholder="Search order, customer" className="ml-auto w-full sm:w-64" />
      </div>
      {!loaded ? <p className="text-sm text-ms-muted">Loading…</p> : shown.length === 0 ? (
        <Notice>{tab === 'check' ? 'Nothing to check. Drafts arrive when an order is released.' : 'Nothing here.'}</Notice>
      ) : (
        <ul className="grid gap-3 md:grid-cols-2">
          {shown.map((o) => {
            const late = o.check_due_at && new Date(o.check_due_at).getTime() < Date.now();
            return (
              <li key={o.id}>
                <Link href={`/production/orders/${o.id}`} className="block rounded-ms border border-ms-line bg-ms-surface p-4 transition hover:border-ms-ink">
                  <div className="flex items-start justify-between gap-2">
                    <div className="min-w-0">
                      <div className="font-bold">{o.number || 'Order'}{(o.order_kind === 'prototype' || o.contact_name) && <span className="font-semibold text-ms-muted"> · {o.order_kind === 'prototype' ? 'Prototype' : o.contact_name}</span>}</div>
                      <div className="text-xs text-ms-muted">{[o.brand_code, ORDER_KIND[o.order_kind], o.design_status === 'not_needed' ? 'standard only' : o.design_status === 'frozen' ? 'design frozen' : 'in design'].filter(Boolean).join(' · ')}</div>
                    </div>
                    <Badge tone={BOM_TONE[o.bom_status]}>{BOM_STATUS[o.bom_status]}</Badge>
                  </div>
                  <div className="mt-3 flex flex-wrap items-center gap-x-3 gap-y-1 text-xs">
                    <span>{o.bom_count} item{o.bom_count === 1 ? '' : 's'}</span>
                    {o.draft_count > 0 && <span className="text-ms-warn">{o.draft_count} to check</span>}
                    {o.issue_count > 0 && <span className="font-semibold text-ms-bad">{o.issue_count} with problems</span>}
                    {o.draft_count > 0 && <span className={late ? 'font-semibold text-ms-bad' : 'text-ms-muted'}>{dueLabel(o.check_due_at)}</span>}
                    {o.check_assigned_to === me && o.draft_count > 0 && <span className="font-semibold">On you</span>}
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
