'use client';

// Manufacturing orders: one for every order released to the factory (made by itself on release), sometimes in parts.
// The factory works from the MO; job work orders and purchase orders for it carry its number.
import Link from 'next/link';
import { useEffect, useMemo, useState } from 'react';
import { Badge, Input, PageHeader, Stat } from '@ms/ui/components';
import { supabase } from '@/lib/supabase';
import { when } from '@/lib/sales';
import { MO_STATUS, MO_TONE, type MoRow, moTitle, plural } from '@/lib/factory';

type Tab = 'start' | 'making' | 'done' | 'all';

export default function MoListPage() {
  const [rows, setRows] = useState<MoRow[]>([]);
  const [loaded, setLoaded] = useState(false);
  const [tab, setTab] = useState<Tab>('start');
  const [q, setQ] = useState('');

  useEffect(() => {
    supabase.from('mo_list').select('*').order('created_at', { ascending: false }).limit(1000)
      .then(({ data }) => {
        const r = (data as MoRow[]) || [];
        setRows(r); setLoaded(true);
        if (!r.some((x) => x.status === 'open' && x.source !== 'tracker' && (!x.queries_cleared_at || !x.materials_checked_at))) setTab('making');
      });
  }, []);

  const lists: Record<Tab, MoRow[]> = useMemo(() => ({
    start: rows.filter((r) => r.status === 'open' && r.source !== 'tracker' && (!r.queries_cleared_at || !r.materials_checked_at)),
    making: rows.filter((r) => r.status === 'open' && (r.source === 'tracker' || (r.queries_cleared_at && r.materials_checked_at))),
    done: rows.filter((r) => r.status === 'done'),
    all: rows,
  }), [rows]);
  const s = q.trim().toLowerCase();
  const shown = lists[tab].filter((r) => !s || [r.number, r.legacy_number, r.order_number, r.customer_name, r.client_name].some((x) => x?.toLowerCase().includes(s)));
  const late = rows.filter((r) => r.status === 'open' && r.deliver_by && r.deliver_by < new Date().toISOString().slice(0, 10)).length;
  const tabs: [Tab, string][] = [['start', 'To start'], ['making', 'Being made'], ['done', 'Done'], ['all', 'All']];

  return (
    <>
      <PageHeader title="Manufacturing orders"
        subtitle="The factory's order for each customer order. Made by itself when an order is released; clear the questions and check the materials, then the factory starts." />
      <div className="mb-5 grid grid-cols-2 gap-3 md:grid-cols-4">
        <Stat label="To start" value={lists.start.length} note="questions or materials not checked" />
        <Stat label="Being made" value={lists.making.length} />
        <Stat label="Past deliver-by date" value={late} />
        <Stat label="Pieces in the factory" value={rows.filter((r) => r.status === 'open').reduce((n, r) => n + Number(r.pieces) + Number(r.tracker_pieces || 0), 0)} />
      </div>
      <div className="mb-4 flex flex-wrap items-center gap-2">
        {tabs.map(([k, label]) => (
          <button key={k} onClick={() => setTab(k)}
            className={`rounded-ms border px-3 py-1.5 text-sm font-semibold ${tab === k ? 'border-ms-ink bg-ms-ink text-ms-bg' : 'border-ms-line text-ms-muted hover:text-ms-ink'}`}>
            {label} ({lists[k].length})
          </button>
        ))}
        <Input placeholder="Search MO, order or customer" value={q} onChange={(e) => setQ(e.target.value)} className="ml-auto max-w-xs" />
      </div>
      {!loaded ? <p className="text-sm text-ms-muted">Loading…</p> : shown.length === 0 ? <p className="text-sm text-ms-muted">Nothing here.</p> : (
        <div className="overflow-x-auto rounded-ms border border-ms-line">
          <table className="w-full text-sm">
            <thead className="bg-ms-surface-2 text-left text-xs text-ms-muted">
              <tr><th className="px-3 py-2">MO</th><th className="px-3 py-2">Order · customer</th><th className="px-3 py-2">Items</th>
                <th className="px-3 py-2">Checks</th><th className="px-3 py-2">Work done</th><th className="px-3 py-2">Vendor orders</th><th className="px-3 py-2">Deliver by</th></tr>
            </thead>
            <tbody>
              {shown.map((r) => {
                const late = r.status === 'open' && r.deliver_by && r.deliver_by < new Date().toISOString().slice(0, 10);
                return (
                  <tr key={r.id} className="border-t border-ms-line">
                    <td className="px-3 py-2"><Link href={`/production/mo/${r.id}`} className="font-semibold hover:underline">{moTitle(r)}</Link>
                      <div><Badge tone={MO_TONE[r.status]}>{MO_STATUS[r.status]}</Badge></div></td>
                    <td className="px-3 py-2">{r.order_number || r.order_legacy_number || <span className="text-ms-muted">No order yet</span>}<div className="text-xs text-ms-muted">{r.customer_name || '—'}{r.brand_code ? ` · ${r.brand_code}` : ''}{r.site_location ? ` · ${r.site_location}` : ''}</div></td>
                    <td className="px-3 py-2">{r.line_count ? `${plural(r.line_count, 'item')} · ${Number(r.pieces)} pcs` : r.tracker_items ? plural(r.tracker_items, 'item') : '—'}
                      {r.stage_note && <div className="text-xs text-ms-muted">{r.stage_note.split(';')[0]}</div>}</td>
                    <td className="px-3 py-2 text-xs">
                      {r.source === 'tracker' ? <span className="text-ms-muted">From the factory tracker</span> : <>
                        <div>{r.queries_cleared_at ? '✓' : '○'} Questions cleared</div>
                        <div>{r.materials_checked_at ? '✓' : '○'} Materials checked</div></>}
                    </td>
                    <td className="px-3 py-2">{r.cards ? `${r.cards_done} of ${r.cards} steps` : r.tracker_items ? `${r.tracker_ready} of ${r.tracker_items} items ready` : 'No job cards yet'}</td>
                    <td className="px-3 py-2 text-xs">{r.job_work_orders + r.purchase_orders === 0 ? 'None yet' : `${r.job_work_orders} job work · ${r.purchase_orders} purchase`}</td>
                    <td className={`px-3 py-2 ${late ? 'font-semibold text-ms-bad' : ''}`}>{r.deliver_by ? when(r.deliver_by, false) : '—'}</td>
                  </tr>
                );
              })}
            </tbody>
          </table>
        </div>
      )}
    </>
  );
}
