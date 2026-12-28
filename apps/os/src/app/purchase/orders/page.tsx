'use client';

// Purchase orders by stage: drafts, waiting for approval, with the vendor, delivered, cancelled.

import Link from 'next/link';
import { useSearchParams } from 'next/navigation';
import { Suspense, useCallback, useEffect, useMemo, useState } from 'react';
import { Badge, Input, Notice, PageHeader } from '@ms/ui/components';
import { supabase } from '@/lib/supabase';
import { allPages } from '@/lib/allRows';
import { money } from '@/lib/sales';
import { dueText, PO_STATUS, PO_TONE, shortDate, type PoRow } from '@/lib/purchase';

type Tab = 'draft' | 'to_approve' | 'open' | 'received' | 'cancelled';

export default function PurchaseOrdersPage() {
  return <Suspense fallback={null}><PurchaseOrders /></Suspense>;
}

function PurchaseOrders() {
  const params = useSearchParams();
  const made = Number(params.get('made') || 0);
  const [rows, setRows] = useState<PoRow[]>([]);
  const [loaded, setLoaded] = useState(false);
  const [tab, setTab] = useState<Tab>(made ? 'draft' : 'open');
  const [q, setQ] = useState('');

  const load = useCallback(async () => {
    const { data } = await allPages(() => supabase.from('purchase_order_list').select('*').order('created_at', { ascending: false }).order('id'));
    setRows((data as PoRow[]) || []);
    setLoaded(true);
  }, []);
  useEffect(() => { load(); }, [load]);

  const lists: Record<Tab, PoRow[]> = useMemo(() => ({
    draft: rows.filter((r) => r.status === 'draft'),
    to_approve: rows.filter((r) => r.status === 'to_approve'),
    open: rows.filter((r) => ['approved', 'sent', 'partial'].includes(r.status)).sort((a, b) => (a.due_date || '9').localeCompare(b.due_date || '9')),
    received: rows.filter((r) => r.status === 'received'),
    cancelled: rows.filter((r) => r.status === 'cancelled'),
  }), [rows]);
  const s = q.trim().toLowerCase();
  const shown = lists[tab].filter((r) => !s || [r.number, r.vendor_name].some((x) => x?.toLowerCase().includes(s)));
  const tabs: [Tab, string][] = [['draft', 'Drafts'], ['to_approve', 'Waiting for approval'], ['open', 'With the vendor'], ['received', 'Fully delivered'], ['cancelled', 'Cancelled']];
  const seesRates = rows.some((r) => r.sees_rates);

  return (
    <>
      <PageHeader title="Purchase orders" subtitle="Every purchase order needs the Purchase Manager's approval before it goes to the vendor. Deliveries are received in Stores." />
      {made > 0 && <div className="mb-4"><Notice tone="ok">{made} draft purchase orders made, one per vendor. Open each to check and send it for approval.</Notice></div>}
      <div className="mb-4 flex flex-wrap items-center gap-2">
        {tabs.map(([k, label]) => (
          <button key={k} onClick={() => setTab(k)}
            className={`rounded-ms border px-3 py-1.5 text-sm font-semibold ${tab === k ? 'border-ms-ink bg-ms-ink text-ms-bg' : 'border-ms-line text-ms-muted hover:text-ms-ink'}`}>
            {label} ({lists[k].length})
          </button>
        ))}
        <Input value={q} onChange={(e) => setQ(e.target.value)} placeholder="Search number or vendor" className="ml-auto w-full sm:w-64" />
      </div>
      {!loaded ? <p className="text-sm text-ms-muted">Loading…</p> : shown.length === 0 ? <Notice>Nothing here.</Notice> : (
        <ul className="grid gap-3 md:grid-cols-2">
          {shown.map((p) => (
            <li key={p.id}>
              <Link href={`/purchase/orders/${p.id}`} className="block rounded-ms border border-ms-line bg-ms-surface p-4 transition hover:border-ms-ink">
                <div className="flex items-start justify-between gap-2">
                  <div className="min-w-0">
                    <div className="truncate font-bold">{p.vendor_name}</div>
                    <div className="text-xs text-ms-muted">{p.number || 'Draft, not numbered yet'} · made {shortDate(p.created_at.slice(0, 10))}</div>
                  </div>
                  <Badge tone={p.late ? 'bad' : PO_TONE[p.status]}>{PO_STATUS[p.status]}</Badge>
                </div>
                <div className="mt-3 flex flex-wrap items-center gap-x-3 gap-y-1 text-xs">
                  <span>{p.line_count} line{p.line_count === 1 ? '' : 's'}</span>
                  {seesRates && p.total != null && <span className="font-semibold">{money(p.total)} with GST</span>}
                  {p.due_date && <span className={p.late ? 'font-semibold text-ms-bad' : 'text-ms-muted'}>due {shortDate(p.due_date)}{p.late ? ` (${dueText(p.due_date)})` : ''}</span>}
                  {p.flags.length > 0 && <span className="text-ms-warn">{p.flags.length} thing{p.flags.length === 1 ? '' : 's'} to look at</span>}
                </div>
              </Link>
            </li>
          ))}
        </ul>
      )}
    </>
  );
}
