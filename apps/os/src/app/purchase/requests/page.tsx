'use client';

// Items to buy: shortfalls for locked orders, stock below minimum and items added by hand. Pick a vendor, tick rows,
// and turn them into draft purchase orders (one per vendor).

import Link from 'next/link';
import { useRouter } from 'next/navigation';
import { useCallback, useEffect, useMemo, useState } from 'react';
import { Badge, Button, Card, Field, Input, Notice, PageHeader, Select } from '@ms/ui/components';
import { supabase } from '@/lib/supabase';
import { allPages, allRows } from '@/lib/allRows';
import { rpcError } from '@/lib/sales';
import { useWorkspaceAccess } from '@/components/os/WorkspaceShell';
import { dueText, qty, rate, shadeText, SOURCE, type ItemToBuy, type StockItem, type Vendor, type VendorItem } from '@/lib/purchase';

type Tab = 'open' | 'late' | 'order' | 'stock' | 'on_po';

export default function ItemsToBuy() {
  const router = useRouter();
  const access = useWorkspaceAccess();
  const canEdit = access.can('purchase', 'edit');
  const canAdd = canEdit || access.can('purchase', 'create');
  const [rows, setRows] = useState<ItemToBuy[]>([]);
  const [vendors, setVendors] = useState<Vendor[]>([]);
  const [vitems, setVitems] = useState<VendorItem[]>([]);
  const [loaded, setLoaded] = useState(false);
  const [tab, setTab] = useState<Tab>('open');
  const [q, setQ] = useState('');
  const [picked, setPicked] = useState<Set<string>>(new Set());
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState('');
  const [adding, setAdding] = useState(false);

  const load = useCallback(async () => {
    const [r, v, vi] = await Promise.all([
      allPages(() => supabase.from('purchase_request_list').select('*').in('status', ['open', 'on_po']).order('need_by', { ascending: true, nullsFirst: false }).order('id')),
      supabase.from('vendor_list').select('*').eq('is_active', true).order('name'),
      allPages(() => supabase.from('vendor_item_list').select('*').order('id')),
    ]);
    setRows((r.data as ItemToBuy[]) || []);
    setVendors((v.data as Vendor[]) || []);
    setVitems((vi.data as VendorItem[]) || []);
    setLoaded(true);
  }, []);
  useEffect(() => { load(); }, [load]);

  const open = rows.filter((r) => r.status === 'open');
  const lists: Record<Tab, ItemToBuy[]> = useMemo(() => ({
    open, late: open.filter((r) => r.late), order: open.filter((r) => r.order_id), stock: open.filter((r) => !r.order_id),
    on_po: rows.filter((r) => r.status === 'on_po'),
  }), [rows]); // eslint-disable-line react-hooks/exhaustive-deps
  const s = q.trim().toLowerCase();
  const shown = lists[tab].filter((r) => !s || [r.item_name, r.order_number, r.vendor_name, r.shade_code, r.contact_name].some((x) => x?.toLowerCase().includes(s)));
  const tabs: [Tab, string][] = [['open', 'All to buy'], ['late', 'Needed already'], ['order', 'For orders'], ['stock', 'For stock'], ['on_po', 'On a purchase order']];

  const setVendor = async (r: ItemToBuy, vendorId: string) => {
    setError('');
    const { error: e } = await supabase.rpc('os_purchase_request_update', { p_id: r.id, p: { vendor_id: vendorId } });
    if (e) setError(rpcError(e)); else load();
  };
  const cancel = async (r: ItemToBuy) => {
    if (!confirm(`Remove "${r.item_name}" from the list of items to buy?`)) return;
    const { error: e } = await supabase.rpc('os_purchase_request_update', { p_id: r.id, p: { cancel: true, note: 'Removed by hand' } });
    if (e) setError(rpcError(e)); else load();
  };
  const makePos = async () => {
    setBusy(true); setError('');
    const { data, error: e } = await supabase.rpc('os_po_from_requests', { p_requests: [...picked] });
    setBusy(false);
    if (e) { setError(rpcError(e)); return; }
    const ids = (data as string[]) || [];
    setPicked(new Set());
    if (ids.length === 1) router.push(`/purchase/orders/${ids[0]}`); else router.push('/purchase/orders?made=' + ids.length);
  };
  const toggle = (id: string) => setPicked((p) => { const n = new Set(p); if (n.has(id)) n.delete(id); else n.add(id); return n; });
  const pickedRows = open.filter((r) => picked.has(r.id));
  const noVendor = pickedRows.filter((r) => !r.vendor_id).length;
  const vendorCount = new Set(pickedRows.map((r) => r.vendor_id).filter(Boolean)).size;

  return (
    <>
      <PageHeader title="Items to buy"
        subtitle="Worked out from orders whose materials list is locked, from stock below its minimum, and from items added by hand. Tick items and make purchase orders: one per vendor."
        actions={canAdd ? <Button variant="ghost" onClick={() => setAdding((a) => !a)}>{adding ? 'Close' : 'Add an item to buy'}</Button> : undefined} />
      {adding && <AddRequest onDone={() => { setAdding(false); load(); }} />}
      {error && <div className="mb-4"><Notice tone="bad">{error}</Notice></div>}
      <div className="mb-4 flex flex-wrap items-center gap-2">
        {tabs.map(([k, label]) => (
          <button key={k} onClick={() => { setTab(k); setPicked(new Set()); }}
            className={`rounded-ms border px-3 py-1.5 text-sm font-semibold ${tab === k ? 'border-ms-ink bg-ms-ink text-ms-bg' : 'border-ms-line text-ms-muted hover:text-ms-ink'}`}>
            {label} ({lists[k].length})
          </button>
        ))}
        <Input value={q} onChange={(e) => setQ(e.target.value)} placeholder="Search item, order, vendor" className="ml-auto w-full sm:w-64" />
      </div>
      {canEdit && tab !== 'on_po' && picked.size > 0 && (
        <div className="sticky top-2 z-10 mb-3 flex flex-wrap items-center gap-3 rounded-ms border border-ms-ink bg-ms-surface p-3 text-sm shadow-sm">
          <span className="font-semibold">{picked.size} ticked</span>
          {noVendor > 0 ? <span className="text-ms-bad">{noVendor} without a vendor: pick one first</span>
            : <span className="text-ms-muted">makes {vendorCount} draft purchase order{vendorCount === 1 ? '' : 's'}</span>}
          <Button size="sm" className="ml-auto" disabled={busy || noVendor > 0} onClick={makePos}>{busy ? 'Making…' : 'Make purchase orders'}</Button>
        </div>
      )}
      {!loaded ? <p className="text-sm text-ms-muted">Loading…</p> : shown.length === 0 ? (
        <Notice>{tab === 'open' ? 'Nothing to buy right now.' : 'Nothing here.'}</Notice>
      ) : (
        <div className="overflow-x-auto rounded-ms border border-ms-line bg-ms-surface">
          <table className="w-full text-sm">
            <thead className="border-b border-ms-line text-left text-xs uppercase tracking-wide text-ms-muted">
              <tr>
                {canEdit && tab !== 'on_po' && <th className="w-8 px-3 py-2"><input type="checkbox" aria-label="Tick all"
                  checked={shown.length > 0 && shown.every((r) => picked.has(r.id))}
                  onChange={(e) => setPicked(e.target.checked ? new Set(shown.map((r) => r.id)) : new Set())} /></th>}
                <th className="px-3 py-2">Item</th><th className="px-3 py-2">For</th><th className="px-3 py-2 text-right">Quantity</th>
                <th className="px-3 py-2">Needed</th><th className="px-3 py-2">Vendor</th><th className="px-3 py-2"></th>
              </tr>
            </thead>
            <tbody className="divide-y divide-ms-line">
              {shown.map((r) => {
                const offers = vitems.filter((v) => v.item_id === r.item_id);
                return (
                  <tr key={r.id} className={picked.has(r.id) ? 'bg-ms-bg' : ''}>
                    {canEdit && tab !== 'on_po' && <td className="px-3 py-2"><input type="checkbox" checked={picked.has(r.id)} onChange={() => toggle(r.id)} aria-label="Tick" /></td>}
                    <td className="px-3 py-2">
                      <div className="font-semibold">{r.item_name}</div>
                      <div className="text-xs text-ms-muted">{[shadeText(r.shade_code, r.shade_name), r.item_id ? null : 'one-off part for the order'].filter(Boolean).join(' · ')}</div>
                    </td>
                    <td className="px-3 py-2">
                      {r.order_id ? <Link href={`/orders/${r.order_id}`} className="font-semibold hover:text-ms-accent">{r.order_number}</Link> : <span>Stock</span>}
                      <div className="text-xs text-ms-muted">{r.order_id ? r.contact_name || '' : SOURCE[r.source]}</div>
                    </td>
                    <td className="px-3 py-2 text-right font-semibold">{qty(r.qty, r.unit)}</td>
                    <td className={`px-3 py-2 ${r.late ? 'text-ms-bad' : ''}`}>{r.need_by ? dueText(r.need_by) : '—'}</td>
                    <td className="px-3 py-2">
                      {r.status === 'on_po' ? <Link href={`/purchase/orders/${r.po_id}`} className="font-semibold text-ms-accent">{r.po_number || 'Draft PO'}</Link>
                        : canEdit ? (
                          <Select value={r.vendor_id || ''} onChange={(e) => setVendor(r, e.target.value)} className="w-48">
                            <option value="">Pick a vendor…</option>
                            {(offers.length ? vendors.filter((v) => offers.some((o) => o.vendor_id === v.id)) : vendors).map((v) => {
                              const o = offers.find((x) => x.vendor_id === v.id);
                              return <option key={v.id} value={v.id}>{v.name}{o?.rate != null ? ` · ${rate(o.rate)}` : ''}{o?.preferred ? ' ★' : ''}</option>;
                            })}
                          </Select>
                        ) : <span>{r.vendor_name || '—'}</span>}
                      {r.status === 'open' && r.rate != null && <div className="text-xs text-ms-muted">agreed {rate(r.rate)} / {r.unit}</div>}
                    </td>
                    <td className="px-3 py-2 text-right">
                      {canEdit && r.status === 'open' && <button onClick={() => cancel(r)} className="text-xs font-semibold text-ms-muted hover:text-ms-bad">Remove</button>}
                      {r.source !== 'mrp' && <div><Badge>{SOURCE[r.source]}</Badge></div>}
                    </td>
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

function AddRequest({ onDone }: { onDone: () => void }) {
  const [items, setItems] = useState<StockItem[]>([]);
  const [itemId, setItemId] = useState('');
  const [desc, setDesc] = useState('');
  const [n, setN] = useState('');
  const [unit, setUnit] = useState('nos');
  const [needBy, setNeedBy] = useState('');
  const [note, setNote] = useState('');
  const [error, setError] = useState('');
  const [busy, setBusy] = useState(false);
  useEffect(() => {
    allRows<StockItem>('stock_item_list', '*', { is_active: true, is_stocked: true }, ['name', 'id']).then(setItems);
  }, []);
  const item = items.find((i) => i.id === itemId);
  const save = async () => {
    setBusy(true); setError('');
    const { error: e } = await supabase.rpc('os_purchase_request_add', {
      p: { item_id: itemId || null, description: itemId ? null : desc, qty: n, unit, need_by: needBy || null, note },
    });
    setBusy(false);
    if (e) setError(rpcError(e)); else onDone();
  };
  return (
    <Card title="Add an item to buy" className="mb-4">
      <div className="grid gap-3 md:grid-cols-3">
        <Field label="Stock item" hint="Or leave empty and describe a one-off part">
          <Select value={itemId} onChange={(e) => setItemId(e.target.value)}>
            <option value="">One-off part (describe it)</option>
            {items.map((i) => <option key={i.id} value={i.id}>{i.name} ({i.unit})</option>)}
          </Select>
        </Field>
        {!itemId && <Field label="What to buy"><Input value={desc} onChange={(e) => setDesc(e.target.value)} placeholder="e.g. 8 mm toughened glass 600 × 600" /></Field>}
        <Field label={`Quantity${item ? ' (' + item.unit + ')' : ''}`}>
          <div className="flex gap-2">
            <Input type="number" min="0" step="any" value={n} onChange={(e) => setN(e.target.value)} />
            {!itemId && <Select value={unit} onChange={(e) => setUnit(e.target.value)} className="w-24">{['nos', 'pc', 'set', 'kg', 'm', 'sqft', 'ltr'].map((u) => <option key={u}>{u}</option>)}</Select>}
          </div>
        </Field>
        <Field label="Needed by" hint="Empty: the vendor's usual delivery time"><Input type="date" value={needBy} onChange={(e) => setNeedBy(e.target.value)} /></Field>
        <Field label="Note"><Input value={note} onChange={(e) => setNote(e.target.value)} /></Field>
      </div>
      {error && <div className="mt-3"><Notice tone="bad">{error}</Notice></div>}
      <div className="mt-3"><Button onClick={save} disabled={busy || !n || (!itemId && !desc.trim())}>{busy ? 'Adding…' : 'Add'}</Button></div>
    </Card>
  );
}
