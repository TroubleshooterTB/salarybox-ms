'use client';

// Quote requests: before agreeing a rate for a new item, or a big order, ask two or three vendors for a price. Each
// answers through their own link (or purchase types in what they said), and the quotes are compared side by side.

import Link from 'next/link';
import { useRouter } from 'next/navigation';
import { useCallback, useEffect, useMemo, useState } from 'react';
import { Badge, Button, Card, Field, Input, Notice, PageHeader, Select } from '@ms/ui/components';
import { supabase } from '@/lib/supabase';
import { allPages, allRows } from '@/lib/allRows';
import { rpcError } from '@/lib/sales';
import { useWorkspaceAccess } from '@/components/os/WorkspaceShell';
import { RFQ_STATUS, RFQ_TONE, UNITS, qty, rate, shortDate, type Rfq, type RfqStatus, type StockItem, type Vendor } from '@/lib/purchase';

export default function QuoteRequests() {
  const access = useWorkspaceAccess();
  const canEdit = access.can('purchase', 'edit');
  const [rows, setRows] = useState<Rfq[]>([]);
  const [loaded, setLoaded] = useState(false);
  const [tab, setTab] = useState<RfqStatus | 'all'>('open');
  const [adding, setAdding] = useState(false);

  const load = useCallback(async () => {
    const { data } = await supabase.from('rfq_list').select('*').order('created_at', { ascending: false }).limit(300);
    setRows((data as Rfq[]) || []);
    setLoaded(true);
  }, []);
  useEffect(() => { load(); }, [load]);
  const shown = rows.filter((r) => tab === 'all' || r.status === tab);

  return (
    <>
      <PageHeader title="Quote requests" subtitle="Ask two or three vendors for a price, compare them side by side and choose one. The chosen rate becomes the vendor's agreed rate."
        actions={canEdit ? <Button onClick={() => setAdding((a) => !a)} variant={adding ? 'ghost' : 'primary'}>{adding ? 'Close' : 'Ask for quotes'}</Button> : undefined} />
      {adding && <NewRfq />}
      <div className="mb-3 flex flex-wrap gap-2">
        {(['open', 'decided', 'cancelled', 'all'] as const).map((k) => (
          <button key={k} onClick={() => setTab(k)} className={`rounded-ms border px-3 py-1.5 text-sm font-semibold ${tab === k ? 'border-ms-ink bg-ms-ink text-ms-bg' : 'border-ms-line text-ms-muted'}`}>
            {k === 'all' ? 'All' : RFQ_STATUS[k]}{k !== 'all' ? ` (${rows.filter((r) => r.status === k).length})` : ''}
          </button>
        ))}
      </div>
      {!loaded ? <p className="text-sm text-ms-muted">Loading…</p> : shown.length === 0 ? <Notice>Nothing here.</Notice> : (
        <ul className="space-y-2">
          {shown.map((r) => (
            <li key={r.id}>
              <Link href={`/purchase/quotes/${r.id}`} className="flex items-center justify-between gap-3 rounded-ms border border-ms-line bg-ms-surface p-4 hover:bg-ms-bg">
                <div className="min-w-0">
                  <div className="font-bold">{r.item_name}</div>
                  <div className="text-xs text-ms-muted">{[r.number, qty(r.qty, r.unit), r.need_by ? 'needed by ' + shortDate(r.need_by) : null,
                    r.status === 'decided' && r.chosen_vendor_name ? 'chose ' + r.chosen_vendor_name : null].filter(Boolean).join(' · ')}</div>
                </div>
                <div className="flex shrink-0 flex-col items-end gap-1">
                  <Badge tone={RFQ_TONE[r.status]}>{RFQ_STATUS[r.status]}</Badge>
                  <span className="text-xs text-ms-muted">{r.quote_count} of {r.vendor_count} quoted{r.best_rate != null ? ` · best ${rate(r.best_rate)}` : ''}</span>
                </div>
              </Link>
            </li>
          ))}
        </ul>
      )}
    </>
  );
}

function NewRfq() {
  const router = useRouter();
  const [items, setItems] = useState<StockItem[]>([]);
  const [vendors, setVendors] = useState<Vendor[]>([]);
  const [q, setQ] = useState('');
  const [item, setItem] = useState<StockItem | null>(null);
  const [f, setF] = useState({ description: '', qty: '', unit: 'nos', need_by: '', note: '' });
  const [picked, setPicked] = useState<string[]>([]);
  const [error, setError] = useState('');
  useEffect(() => {
    allRows<StockItem>('stock_item_list', '*', { is_active: true }, ['name', 'id']).then(setItems);
    allPages(() => supabase.from('vendor_list').select('*').eq('is_active', true).order('name').order('id')).then(({ data }) => setVendors((data as Vendor[]) || []));
  }, []);
  const s = q.trim().toLowerCase();
  const found = useMemo(() => (s && !item ? items.filter((i) => [i.name, i.code].some((x) => x?.toLowerCase().includes(s))).slice(0, 8) : []), [items, s, item]);
  const make = async () => {
    setError('');
    const { data, error: e } = await supabase.rpc('os_rfq_save', { p_id: null, p: { ...f, item_id: item?.id || null, unit: item?.unit || f.unit, vendor_ids: picked } });
    if (e) setError(rpcError(e)); else router.push(`/purchase/quotes/${data}`);
  };
  return (
    <Card title="Ask for quotes" className="mb-4">
      <div className="grid gap-3 sm:grid-cols-2">
        <div className="sm:col-span-2">
          <Field label="Item" hint="Pick a stock item, or leave empty and describe something new below">
            {item ? <div className="text-sm font-semibold">{item.name} <button className="ml-2 text-xs font-normal text-ms-muted" onClick={() => setItem(null)}>change</button></div>
              : <Input value={q} onChange={(e) => setQ(e.target.value)} placeholder="Search stock items" />}
          </Field>
          {found.length > 0 && <ul className="mt-1 divide-y divide-ms-line rounded-ms border border-ms-line text-sm">{found.map((i) => <li key={i.id}><button className="w-full px-3 py-1.5 text-left hover:bg-ms-bg" onClick={() => { setItem(i); setQ(''); }}>{i.name} <span className="text-ms-muted">· {i.code}</span></button></li>)}</ul>}
        </div>
        {!item && <div className="sm:col-span-2"><Field label="What to buy"><Input value={f.description} onChange={(e) => setF({ ...f, description: e.target.value })} placeholder="e.g. Teak table top, 1200 mm round, 40 mm thick" /></Field></div>}
        <Field label="Quantity"><Input type="number" min="0" step="any" value={f.qty} onChange={(e) => setF({ ...f, qty: e.target.value })} /></Field>
        {!item ? <Field label="Unit"><Select value={f.unit} onChange={(e) => setF({ ...f, unit: e.target.value })}>{UNITS.map((u) => <option key={u}>{u}</option>)}</Select></Field>
          : <Field label="Unit"><div className="py-2 text-sm">{item.unit}</div></Field>}
        <Field label="Needed by"><Input type="date" value={f.need_by} onChange={(e) => setF({ ...f, need_by: e.target.value })} /></Field>
        <Field label="Note for vendors (optional)"><Input value={f.note} onChange={(e) => setF({ ...f, note: e.target.value })} placeholder="e.g. Delivery to Plant A, sample needed" /></Field>
      </div>
      <div className="mt-3">
        <div className="mb-1 text-sm font-semibold">Vendors to ask <span className="font-normal text-ms-muted">(two or three)</span></div>
        <div className="flex flex-wrap gap-2">
          {vendors.map((v) => (
            <button key={v.id} onClick={() => setPicked(picked.includes(v.id) ? picked.filter((x) => x !== v.id) : [...picked, v.id])}
              className={`rounded-ms border px-3 py-1 text-sm ${picked.includes(v.id) ? 'border-ms-ink bg-ms-ink text-ms-bg' : 'border-ms-line'}`}>{v.name}</button>
          ))}
        </div>
      </div>
      {error && <div className="mt-3"><Notice tone="bad">{error}</Notice></div>}
      <div className="mt-3"><Button onClick={make} disabled={!(Number(f.qty) > 0) || (!item && !f.description.trim())}>Make the request</Button></div>
    </Card>
  );
}
