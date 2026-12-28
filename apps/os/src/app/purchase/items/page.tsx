'use client';

// Stock items: the same list Costing and the materials lists use, with what is in the store, kept aside for
// orders, on order from vendors, and the minimum to keep.

import Link from 'next/link';
import { useCallback, useEffect, useState } from 'react';
import { Badge, Button, Card, Field, Input, Notice, PageHeader, Select, Toggle } from '@ms/ui/components';
import { supabase } from '@/lib/supabase';
import { allPages } from '@/lib/allRows';
import { money, rpcError } from '@/lib/sales';
import { useWorkspaceAccess } from '@/components/os/WorkspaceShell';
import { ITEM_KIND, qty, rate, type StockItem } from '@/lib/purchase';

export default function StockItems() {
  const access = useWorkspaceAccess();
  const canEdit = access.can('purchase', 'edit');
  const [rows, setRows] = useState<StockItem[]>([]);
  const [loaded, setLoaded] = useState(false);
  const [q, setQ] = useState('');
  const [kind, setKind] = useState('');
  const [onlyStocked, setOnlyStocked] = useState(true);
  const [onlyLow, setOnlyLow] = useState(false);
  const [adding, setAdding] = useState(false);

  const load = useCallback(async () => {
    const { data } = await allPages(() => supabase.from('stock_item_list').select('*').order('name').order('id'));
    setRows((data as StockItem[]) || []);
    setLoaded(true);
  }, []);
  useEffect(() => { load(); }, [load]);
  const [calcMsg, setCalcMsg] = useState<{ tone: 'ok' | 'bad'; text: string } | null>(null);
  const recalc = async () => {
    setCalcMsg(null);
    const { data, error } = await supabase.rpc('os_reorder_recalc');
    if (error) { setCalcMsg({ tone: 'bad', text: rpcError(error) }); return; }
    const n = (data as { automatic?: number } | null)?.automatic;
    setCalcMsg({ tone: 'ok', text: `Minimum levels worked out from the last 90 days of use${n != null ? ` (${n} items follow usage)` : ''}. Items set by hand keep their numbers.` });
    load();
  };

  const s = q.trim().toLowerCase();
  const shown = rows.filter((r) => r.is_active && (!onlyStocked || r.is_stocked) && (!kind || r.kind === kind) && (!onlyLow || r.below_min)
    && (!s || [r.name, r.code].some((x) => x?.toLowerCase().includes(s))));
  const seesValue = rows.some((r) => r.avg_cost != null);
  const totalValue = shown.reduce((n, r) => n + Number(r.stock_value || 0), 0);

  return (
    <>
      <PageHeader title="Stock items"
        subtitle="Materials with a costing rate are added in Costing; here you set how each is stocked. Bought-in parts and ready-made products to resell can be added here."
        actions={canEdit ? <div className="flex gap-2"><Button variant="ghost" onClick={recalc}>Work out minimum levels now</Button><Button variant="ghost" onClick={() => setAdding((a) => !a)}>{adding ? 'Close' : 'Add a bought-in part'}</Button></div> : undefined} />
      {calcMsg && <div className="mb-4"><Notice tone={calcMsg.tone}>{calcMsg.text}</Notice></div>}
      {adding && <AddItem onDone={() => { setAdding(false); load(); }} />}
      <div className="mb-4 flex flex-wrap items-center gap-3">
        <Input value={q} onChange={(e) => setQ(e.target.value)} placeholder="Search name or code" className="w-full sm:w-64" />
        <Select value={kind} onChange={(e) => setKind(e.target.value)} className="w-48">
          <option value="">All kinds</option>
          {Object.entries(ITEM_KIND).filter(([k]) => !['process', 'labour'].includes(k)).map(([k, v]) => <option key={k} value={k}>{v}</option>)}
        </Select>
        <label className="flex items-center gap-2 text-sm"><Toggle checked={onlyStocked} onChange={setOnlyStocked} label="Only items we stock" /> Only items we stock</label>
        <label className="flex items-center gap-2 text-sm"><Toggle checked={onlyLow} onChange={setOnlyLow} label="Only below minimum" /> Only below minimum</label>
        {seesValue && <span className="ml-auto text-sm text-ms-muted">Value of what is shown: <b className="text-ms-ink">{money(totalValue)}</b></span>}
      </div>
      {!loaded ? <p className="text-sm text-ms-muted">Loading…</p> : shown.length === 0 ? <Notice>Nothing matches.</Notice> : (
        <div className="overflow-x-auto rounded-ms border border-ms-line bg-ms-surface">
          <table className="w-full text-sm">
            <thead className="border-b border-ms-line text-left text-xs uppercase tracking-wide text-ms-muted">
              <tr><th className="px-3 py-2">Item</th><th className="px-3 py-2 text-right">In store</th><th className="px-3 py-2 text-right">Kept aside</th>
                <th className="px-3 py-2 text-right">Free</th><th className="px-3 py-2 text-right">In quality check</th><th className="px-3 py-2 text-right">On order</th>
                <th className="px-3 py-2 text-right">Minimum</th>{seesValue && <th className="px-3 py-2 text-right">Average price</th>}</tr>
            </thead>
            <tbody className="divide-y divide-ms-line">
              {shown.map((r) => {
                const free = Number(r.store_qty) - Number(r.reserved_qty);
                return (
                  <tr key={r.id} className="hover:bg-ms-bg">
                    <td className="px-3 py-2">
                      <Link href={`/purchase/items/${r.id}`} className="font-semibold hover:text-ms-accent">{r.name}</Link>
                      <div className="text-xs text-ms-muted">{[r.code, ITEM_KIND[r.kind] || r.kind, r.track_lots ? 'tracked by shade batch' : null].filter(Boolean).join(' · ')}</div>
                    </td>
                    <td className="px-3 py-2 text-right">{qty(r.store_qty, r.unit)}</td>
                    <td className="px-3 py-2 text-right">{Number(r.reserved_qty) ? qty(r.reserved_qty, r.unit) : '—'}</td>
                    <td className={`px-3 py-2 text-right font-semibold ${free < 0 ? 'text-ms-bad' : ''}`}>{qty(free, r.unit)}</td>
                    <td className="px-3 py-2 text-right">{Number(r.qc_qty) ? qty(r.qc_qty, r.unit) : '—'}</td>
                    <td className="px-3 py-2 text-right">{Number(r.on_order_qty) ? qty(r.on_order_qty, r.unit) : '—'}</td>
                    <td className="px-3 py-2 text-right">{r.reorder_min != null ? <span className={r.below_min ? 'font-semibold text-ms-bad' : ''}>{qty(r.reorder_min, r.unit)}</span> : '—'}
                      {r.below_min && <div><Badge tone="bad">Below</Badge></div>}
                      {r.reorder_min != null && <div className="text-xs text-ms-muted">{r.reorder_manual ? 'by hand' : 'automatic'}</div>}</td>
                    {seesValue && <td className="px-3 py-2 text-right">{r.avg_cost != null && Number(r.avg_cost) > 0 ? rate(r.avg_cost) : '—'}</td>}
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

function AddItem({ onDone }: { onDone: () => void }) {
  const [f, setF] = useState({ name: '', code: '', kind: 'bought', unit: 'nos', hsn: '', gst_pct: '18' });
  const [error, setError] = useState('');
  const save = async () => {
    setError('');
    const { error: e } = await supabase.rpc('os_item_save', { p: f });
    if (e) setError(rpcError(e)); else onDone();
  };
  return (
    <Card title="Add a bought-in part or a product to resell" className="mb-4">
      <div className="grid gap-3 sm:grid-cols-3">
        <Field label="Name"><Input value={f.name} onChange={(e) => setF({ ...f, name: e.target.value })} placeholder="e.g. Stainless steel swivel hook" /></Field>
        <Field label="Code" hint="Empty: one is made for you"><Input value={f.code} onChange={(e) => setF({ ...f, code: e.target.value })} /></Field>
        <Field label="Kind">
          <Select value={f.kind} onChange={(e) => setF({ ...f, kind: e.target.value })}>
            <option value="bought">Bought-in part</option><option value="traded">Ready-made product to resell</option><option value="other">Other</option>
          </Select>
        </Field>
        <Field label="Unit"><Select value={f.unit} onChange={(e) => setF({ ...f, unit: e.target.value })}>{['nos', 'pc', 'set', 'kg', 'm', 'sqft', 'ltr', 'lot'].map((u) => <option key={u}>{u}</option>)}</Select></Field>
        <Field label="HSN code"><Input value={f.hsn} onChange={(e) => setF({ ...f, hsn: e.target.value })} /></Field>
        <Field label="GST %"><Input type="number" value={f.gst_pct} onChange={(e) => setF({ ...f, gst_pct: e.target.value })} /></Field>
      </div>
      {error && <div className="mt-3"><Notice tone="bad">{error}</Notice></div>}
      <div className="mt-3"><Button onClick={save} disabled={!f.name.trim()}>Add</Button></div>
    </Card>
  );
}
