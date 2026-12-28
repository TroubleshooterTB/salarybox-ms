'use client';

// Manufacturing orders: one for every order released to the factory (made by itself on release), sometimes in parts.
// The factory works from the MO; job work orders and purchase orders for it carry its number.
import Link from 'next/link';
import { useEffect, useMemo, useState } from 'react';
import { Badge, Input, PageHeader, Stat } from '@ms/ui/components';
import { supabase } from '@/lib/supabase';
import { allPages } from '@/lib/allRows';
import ProductPhoto from '@/components/products/ProductPhoto';
import { when } from '@/lib/sales';
import { MO_STATUS, MO_TONE, type MoItem, type MoRow, WORK_STATUS, WORK_TONE, type WorkStatus, moProgress, moTitle, plural } from '@/lib/factory';

type Tab = 'start' | 'making' | 'done' | 'all';

export default function MoListPage() {
  const [rows, setRows] = useState<MoRow[]>([]);
  const [loaded, setLoaded] = useState(false);
  const [tab, setTab] = useState<Tab>('start');
  const [q, setQ] = useState('');
  const [items, setItems] = useState<MoItem[]>([]);
  const [ws, setWs] = useState<WorkStatus | ''>('');

  useEffect(() => {
    (async () => {
      const all: MoItem[] = [];
      for (let from = 0; ; from += 1000) {
        const { data } = await supabase.from('mo_item_list').select('id, mo_id, item_name, steps').range(from, from + 999);
        all.push(...((data as MoItem[]) || []));
        if (!data || data.length < 1000) break;
      }
      setItems(all);
    })();
  }, []);
  const itemNames = useMemo(() => {
    const m = new Map<string, string[]>();
    for (const i of items) m.set(i.mo_id, [...(m.get(i.mo_id) || []), i.item_name]);
    return m;
  }, [items]);
  const progress = useMemo(() => {
    const by = new Map<string, MoItem[]>();
    for (const i of items) by.set(i.mo_id, [...(by.get(i.mo_id) || []), i]);
    return new Map([...by.entries()].map(([k, v]) => [k, moProgress(v)]));
  }, [items]);

  useEffect(() => {
    allPages(() => supabase.from('mo_list').select('*').order('created_at', { ascending: false }).order('id'))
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
  const shown = lists[tab].filter((r) => !ws || r.work_status === ws).filter((r) => !s || [r.number, r.legacy_number, r.order_number, r.customer_name, r.client_name].some((x) => x?.toLowerCase().includes(s)));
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
        <select value={ws} onChange={(e) => setWs(e.target.value as WorkStatus | '')} className="rounded-ms border border-ms-line bg-ms-surface px-2 py-1.5 text-sm">
          <option value="">Any factory status</option>
          {(Object.keys(WORK_STATUS) as WorkStatus[]).map((k) => <option key={k} value={k}>{WORK_STATUS[k]} ({lists[tab].filter((r) => r.work_status === k).length})</option>)}
        </select>
        <Input placeholder="Search MO, order or customer" value={q} onChange={(e) => setQ(e.target.value)} className="ml-auto max-w-xs" />
      </div>
      {!loaded ? <p className="text-sm text-ms-muted">Loading…</p> : shown.length === 0 ? <p className="text-sm text-ms-muted">Nothing here.</p> : (
        <div className="overflow-x-auto rounded-ms border border-ms-line">
          <table className="w-full text-sm">
            <thead className="bg-ms-surface-2 text-left text-xs text-ms-muted">
              <tr><th className="px-3 py-2">MO</th><th className="px-3 py-2">Order · customer</th><th className="px-3 py-2">Items</th>
                <th className="px-3 py-2">Where it is now</th><th className="px-3 py-2">Work done</th><th className="px-3 py-2">Vendor orders</th><th className="px-3 py-2">Deliver by</th></tr>
            </thead>
            <tbody>
              {shown.map((r) => {
                const late = r.status === 'open' && r.deliver_by && r.deliver_by < new Date().toISOString().slice(0, 10);
                return (
                  <tr key={r.id} className="border-t border-ms-line">
                    <td className="px-3 py-2"><Link href={`/production/mo/${r.id}`} className="font-semibold hover:underline">{moTitle(r)}</Link>
                      <div>{r.work_status ? <Badge tone={WORK_TONE[r.work_status]}>{WORK_STATUS[r.work_status]}</Badge> : <Badge tone={MO_TONE[r.status]}>{MO_STATUS[r.status]}</Badge>}</div></td>
                    <td className="px-3 py-2">{r.order_number || r.order_legacy_number || <span className="text-ms-muted">No order yet</span>}<div className="text-xs text-ms-muted">{r.customer_name || '—'}{r.brand_code ? ` · ${r.brand_code}` : ''}{r.site_location ? ` · ${r.site_location}` : ''}</div></td>
                    <td className="px-3 py-2">{r.line_count ? `${plural(r.line_count, 'item')} · ${Number(r.pieces)} pcs` : r.tracker_items ? plural(r.tracker_items, 'item') : '—'}
                      {r.stage_note && <div className="text-xs text-ms-muted">{r.stage_note.split(';')[0]}</div>}
                      <ItemPhotos names={itemNames.get(r.id) || []} /></td>
                    <td className="px-3 py-2 text-xs">
                      {r.source === 'tracker' ? <NowAt p={progress.get(r.id)} note={r.work_status_note} /> : <>
                        <div>{r.queries_cleared_at ? '✓' : '○'} Questions cleared</div>
                        <div>{r.materials_checked_at ? '✓' : '○'} Materials checked</div></>}
                    </td>
                    <td className="px-3 py-2">{r.cards ? `${r.cards_done} of ${r.cards} steps` : r.tracker_items ? `${r.tracker_ready} of ${r.tracker_items} items ready` : 'No job cards yet'}</td>
                    <td className="px-3 py-2 text-xs">{r.vendor_orders?.length ? r.vendor_orders.map((v) => v.kind).filter((k, i, a) => a.indexOf(k) === i).join(', ')
                      : r.job_work_orders + r.purchase_orders === 0 ? 'None yet' : `${r.job_work_orders} job work · ${r.purchase_orders} purchase`}</td>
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

function NowAt({ p, note }: { p?: ReturnType<typeof moProgress>; note?: string | null }) {
  if (!p) return <span className="text-ms-muted">—</span>;
  if (p.total && p.ready === p.total) return <span className="font-semibold text-ms-ok">All items ready</span>;
  const extra = (note || '').split('; ').filter((x) => x && !x.startsWith('Sheet:') && !x.startsWith('On hold at')).slice(0, 1);
  return (
    <div className="space-y-0.5">
      {p.moving.length > 0 && <div>In progress: <b>{p.moving.map((m) => m.name + (m.n > 1 ? ` (${m.n})` : '')).join(', ')}</b></div>}
      {p.held.length > 0 && <div className="text-ms-bad">Waiting: {p.held.map((m) => m.name + (m.n > 1 ? ` (${m.n})` : '')).join(', ')}</div>}
      {p.slowest && <div className="text-ms-muted">Slowest: {p.slowest.name.slice(0, 28)}{p.slowest.lastDone ? ` · done up to ${p.slowest.lastDone}` : ' · not started'}</div>}
      {extra.map((x) => <div key={x} className="text-ms-muted">{x}</div>)}
    </div>
  );
}

function ItemPhotos({ names }: { names: string[] }) {
  if (!names.length) return null;
  return (
    <div className="mt-1.5 flex items-center gap-1">
      {names.slice(0, 4).map((n, i) => <span key={i} title={n}><ProductPhoto name={n} size="xs" rounded="rounded-md" /></span>)}
      {names.length > 4 && <span className="text-[11px] font-semibold text-ms-muted">+{names.length - 4}</span>}
    </div>
  );
}
