'use client';

// One stock item: how it is stocked, where it is (by shade batch), who supplies it, every movement, and
// corrections (opening stock and count differences) by the Purchase Manager or GM.

import Link from 'next/link';
import { useParams } from 'next/navigation';
import { useCallback, useEffect, useState } from 'react';
import { Badge, Button, Card, Field, Input, Notice, PageHeader, Select, Toggle } from '@ms/ui/components';
import { supabase } from '@/lib/supabase';
import { allPages } from '@/lib/allRows';
import { rpcError, when } from '@/lib/sales';
import { useWorkspaceAccess } from '@/components/os/WorkspaceShell';
import { ITEM_KIND, MOVE_REASON, qty, rate, shadeText, type Location, type OnHand, type StockItem, type StockMove, type VendorItem } from '@/lib/purchase';

interface Shade { id: string; code: string | null; name: string }

export default function StockItemPage() {
  const { id } = useParams<{ id: string }>();
  const access = useWorkspaceAccess();
  const [item, setItem] = useState<StockItem | null>(null);
  const [onHand, setOnHand] = useState<OnHand[]>([]);
  const [moves, setMoves] = useState<StockMove[]>([]);
  const [vendors, setVendors] = useState<VendorItem[]>([]);
  const [loaded, setLoaded] = useState(false);

  const load = useCallback(async () => {
    const [i, h, m, v] = await Promise.all([
      supabase.from('stock_item_list').select('*').eq('id', id).maybeSingle(),
      supabase.from('stock_on_hand').select('*').eq('item_id', id).order('location_code'),
      supabase.from('stock_move_list').select('*').eq('item_id', id).order('moved_at', { ascending: false }).limit(60),
      supabase.from('vendor_item_list').select('*').eq('item_id', id).order('preferred', { ascending: false }),
    ]);
    setItem(i.data as StockItem | null);
    setOnHand((h.data as OnHand[]) || []);
    setMoves((m.data as StockMove[]) || []);
    setVendors((v.data as VendorItem[]) || []);
    setLoaded(true);
  }, [id]);
  useEffect(() => { load(); }, [load]);

  if (!loaded) return <p className="text-sm text-ms-muted">Loading…</p>;
  if (!item) return <Notice>This item was not found, or you cannot see it.</Notice>;
  const canAdjust = access.can('inventory', 'approve');

  return (
    <>
      <div className="mb-2 text-sm"><Link href="/purchase/items" className="text-ms-muted hover:text-ms-ink">← Stock items</Link></div>
      <PageHeader title={item.name} subtitle={[item.code, ITEM_KIND[item.kind] || item.kind, 'counted in ' + item.unit].join(' · ')} />
      <div className="mb-4 grid grid-cols-2 gap-3 md:grid-cols-5">
        {[['In store', item.store_qty], ['Kept aside for orders', item.reserved_qty], ['In quality check', item.qc_qty], ['On the factory floor', item.wip_qty], ['On order', item.on_order_qty]]
          .map(([l, v]) => <div key={l as string} className="rounded-ms border border-ms-line bg-ms-surface p-3"><div className="text-xs text-ms-muted">{l}</div><div className="text-lg font-bold">{qty(v as number, item.unit)}</div></div>)}
      </div>
      <div className="grid gap-4 lg:grid-cols-3">
        <div className="space-y-4 lg:col-span-2">
          <Card title="Where it is">
            {onHand.length === 0 ? <p className="text-sm text-ms-muted">None in stock.</p> : (
              <ul className="divide-y divide-ms-line text-sm">
                {onHand.map((h) => (
                  <li key={h.location_id + (h.lot_id || '')} className="flex flex-wrap items-center justify-between gap-2 py-2">
                    <div>
                      <div className="font-semibold">{h.location_name}</div>
                      <div className="text-xs text-ms-muted">{h.lot_no ? [`batch ${h.lot_no}`, shadeText(h.shade_code, h.shade_name), h.vendor_batch ? 'vendor batch ' + h.vendor_batch : null].filter(Boolean).join(' · ') : 'no batch'}</div>
                    </div>
                    <div className="text-right"><div className="font-semibold">{qty(h.qty, h.unit)}</div>
                      {Number(h.reserved) > 0 && <div className="text-xs text-ms-muted">{qty(h.reserved, h.unit)} kept aside</div>}</div>
                  </li>
                ))}
              </ul>
            )}
          </Card>
          <Card title="Movements">
            {moves.length === 0 ? <p className="text-sm text-ms-muted">No movements yet.</p> : (
              <ul className="divide-y divide-ms-line text-sm">
                {moves.map((m) => (
                  <li key={m.id} className="flex flex-wrap items-center justify-between gap-2 py-2">
                    <div className="min-w-0">
                      <div className="font-semibold">{MOVE_REASON[m.reason] || m.reason}{m.order_number ? <span className="font-normal text-ms-muted"> · {m.order_number}</span> : null}</div>
                      <div className="text-xs text-ms-muted">{when(m.moved_at)} · {m.from_name} → {m.to_name}{m.lot_no ? ' · batch ' + m.lot_no : ''}{m.created_by_name ? ' · ' + m.created_by_name : ''}{m.note ? ' · ' + m.note : ''}</div>
                    </div>
                    <div className="text-right"><div className="font-semibold">{qty(m.qty, m.unit)}</div>{m.unit_cost != null && <div className="text-xs text-ms-muted">{rate(m.unit_cost)} each</div>}</div>
                  </li>
                ))}
              </ul>
            )}
          </Card>
        </div>
        <div className="space-y-4">
          {item.is_stocked && <Levels item={item} canEdit={!!item.can_edit} onDone={load} />}
          {item.can_edit && <StockSettings item={item} onSaved={load} />}
          <Card title="Vendors">
            {vendors.length === 0 ? <p className="text-sm text-ms-muted">No vendor yet. Add it on the vendor&apos;s page.</p> : (
              <ul className="divide-y divide-ms-line text-sm">
                {vendors.map((v) => (
                  <li key={v.id} className="flex items-center justify-between gap-2 py-2">
                    <Link href={`/purchase/vendors?open=${v.vendor_id}`} className="font-semibold hover:text-ms-accent">{v.preferred && '★ '}{v.vendor_name}</Link>
                    <span className="text-xs">{v.rate != null ? rate(v.rate) + ' / ' + v.unit : ''}</span>
                  </li>
                ))}
              </ul>
            )}
          </Card>
          {canAdjust && <Correction item={item} batches={onHand} onDone={load} />}
        </div>
      </div>
    </>
  );
}

const CLASS_TEXT: Record<string, string> = { A: 'Fast mover · counted every month', B: 'Middle · counted every 2 months', C: 'Slow mover · counted every 3 months' };

function Levels({ item, canEdit, onDone }: { item: StockItem; canEdit: boolean; onDone: () => void }) {
  const [msg, setMsg] = useState<{ tone: 'ok' | 'bad'; text: string } | null>(null);
  const backToAuto = async () => {
    const { error } = await supabase.rpc('os_item_reorder_auto', { p_item: item.id });
    setMsg(error ? { tone: 'bad', text: rpcError(error) } : { tone: 'ok', text: 'Back to automatic. The numbers follow usage again.' });
    if (!error) onDone();
  };
  const perDay = item.usage_90d != null ? Number(item.usage_90d) / 90 : null;
  return (
    <Card title="Minimum level">
      <div className="space-y-2 text-sm">
        <div className="flex items-center justify-between gap-2">
          <span>{qty(item.reorder_min, item.unit)} minimum · fill up to {qty(item.reorder_max, item.unit)}</span>
          <Badge tone={item.reorder_manual ? 'warn' : 'ok'}>{item.reorder_manual ? 'Set by hand' : 'Automatic'}</Badge>
        </div>
        <p className="text-xs text-ms-muted">
          Used in the last 90 days: {qty(item.usage_90d ?? 0, item.unit)}{perDay != null && perDay > 0 ? ` (about ${qty(Math.round(perDay * 100) / 100, item.unit)} a day)` : ''}.
          {item.abc_class ? ' ' + (CLASS_TEXT[item.abc_class] || '') + '.' : ''}
        </p>
        {item.reorder_manual && (item.reorder_auto_min != null) && (
          <p className="text-xs text-ms-muted">Usage suggests {qty(item.reorder_auto_min, item.unit)} minimum and {qty(item.reorder_auto_max, item.unit)} fill-up.</p>
        )}
        <p className="text-xs text-ms-muted">{item.reorder_calc_at ? 'Last worked out ' + when(item.reorder_calc_at) + '. ' : 'Not worked out yet. '}Minimum = daily use × (vendor&apos;s delivery days + safety days). Worked out every week.</p>
        {msg && <Notice tone={msg.tone}>{msg.text}</Notice>}
        {canEdit && item.reorder_manual && <Button size="sm" variant="ghost" onClick={backToAuto}>Back to automatic</Button>}
      </div>
    </Card>
  );
}

function StockSettings({ item, onSaved }: { item: StockItem; onSaved: () => void }) {
  const [f, setF] = useState({
    is_stocked: item.is_stocked, track_lots: item.track_lots, reorder_min: item.reorder_min == null ? '' : String(item.reorder_min),
    reorder_max: item.reorder_max == null ? '' : String(item.reorder_max), purchase_unit: item.purchase_unit || '', purchase_factor: String(item.purchase_factor),
    hsn: item.hsn || '', gst_pct: String(item.gst_pct),
  });
  const [msg, setMsg] = useState<{ tone: 'ok' | 'bad'; text: string } | null>(null);
  const save = async () => {
    const { error } = await supabase.rpc('os_item_save', { p: { ...f, id: item.id } });
    setMsg(error ? { tone: 'bad', text: rpcError(error) } : { tone: 'ok', text: 'Saved' });
    if (!error) onSaved();
  };
  return (
    <Card title="How it is stocked">
      <div className="space-y-3">
        <label className="flex items-center gap-2 text-sm"><Toggle checked={f.is_stocked} onChange={(v) => setF({ ...f, is_stocked: v })} label="We keep it in stock" /> We keep it in stock</label>
        <label className="flex items-center gap-2 text-sm"><Toggle checked={f.track_lots} onChange={(v) => setF({ ...f, track_lots: v })} label="Track by shade batch (fabric, rope, wicker)" /> Track by shade batch (fabric, rope, wicker)</label>
        <div className="grid grid-cols-2 gap-2">
          <Field label={`Minimum (${item.unit})`} hint="Below this, it is added to items to buy"><Input type="number" min="0" step="any" value={f.reorder_min} onChange={(e) => setF({ ...f, reorder_min: e.target.value })} /></Field>
          <Field label={`Fill up to (${item.unit})`}><Input type="number" min="0" step="any" value={f.reorder_max} onChange={(e) => setF({ ...f, reorder_max: e.target.value })} /></Field>
          <Field label="Bought in" hint="e.g. roll, box"><Input value={f.purchase_unit} onChange={(e) => setF({ ...f, purchase_unit: e.target.value })} /></Field>
          <Field label={`${item.unit} in one`}><Input type="number" min="0" step="any" value={f.purchase_factor} onChange={(e) => setF({ ...f, purchase_factor: e.target.value })} /></Field>
          <Field label="HSN code"><Input value={f.hsn} onChange={(e) => setF({ ...f, hsn: e.target.value })} /></Field>
          <Field label="GST %"><Input type="number" value={f.gst_pct} onChange={(e) => setF({ ...f, gst_pct: e.target.value })} /></Field>
        </div>
        {msg && <Notice tone={msg.tone}>{msg.text}</Notice>}
        <Button size="sm" onClick={save}>Save</Button>
      </div>
    </Card>
  );
}

function Correction({ item, batches, onDone }: { item: StockItem; batches: OnHand[]; onDone: () => void }) {
  const [locs, setLocs] = useState<Location[]>([]);
  const [shades, setShades] = useState<Shade[]>([]);
  const [dir, setDir] = useState<'add' | 'remove'>('add');
  const [loc, setLoc] = useState('');
  const [lot, setLot] = useState('');
  const [shade, setShade] = useState('');
  const [n, setN] = useState('');
  const [cost, setCost] = useState('');
  const [reason, setReason] = useState('');
  const [msg, setMsg] = useState<{ tone: 'ok' | 'bad'; text: string } | null>(null);
  useEffect(() => {
    supabase.from('stock_location_list').select('*').eq('kind', 'store').eq('is_active', true).order('sort').then(({ data }) => {
      const l = (data as Location[]) || []; setLocs(l); if (l[0]) setLoc(l[0].id);
    });
    if (item.track_lots) allPages(() => supabase.from('finish_options').select('id, code, name').eq('is_active', true).order('code').order('id')).then(({ data }) => setShades((data as Shade[]) || []));
  }, [item.track_lots]);
  const lots = batches.filter((b) => b.lot_id && b.location_id === loc);
  const save = async () => {
    setMsg(null);
    const { error } = await supabase.rpc('os_stock_adjust', {
      p_item: item.id, p_shade: shade || null, p_lot: lot || null, p_location: loc,
      p_qty: dir === 'add' ? Number(n) : -Number(n), p_cost: dir === 'add' && cost ? Number(cost) : null, p_reason: reason,
    });
    if (error) { setMsg({ tone: 'bad', text: rpcError(error) }); return; }
    setMsg({ tone: 'ok', text: 'Stock corrected.' }); setN(''); setReason(''); setCost(''); onDone();
  };
  return (
    <Card title="Correct the stock">
      <p className="mb-3 text-xs text-ms-muted">For opening stock and differences found in a count. Every correction is recorded with your name and reason.</p>
      <div className="space-y-2">
        <div className="flex gap-2">
          {(['add', 'remove'] as const).map((d) => (
            <button key={d} onClick={() => setDir(d)} className={`flex-1 rounded-ms border px-3 py-1.5 text-sm font-semibold ${dir === d ? 'border-ms-ink bg-ms-ink text-ms-bg' : 'border-ms-line text-ms-muted'}`}>
              {d === 'add' ? 'Add stock' : 'Take away'}
            </button>
          ))}
        </div>
        <Field label="Where"><Select value={loc} onChange={(e) => setLoc(e.target.value)}>{locs.map((l) => <option key={l.id} value={l.id}>{l.name}</option>)}</Select></Field>
        {item.track_lots && (
          <Field label="Batch">
            <Select value={lot} onChange={(e) => setLot(e.target.value)}>
              {dir === 'add' && <option value="">New batch</option>}
              {dir === 'remove' && <option value="">Pick a batch…</option>}
              {lots.map((b) => <option key={b.lot_id!} value={b.lot_id!}>{b.lot_no} · {shadeText(b.shade_code, b.shade_name) || 'no shade'} · {qty(b.qty, b.unit)}</option>)}
            </Select>
          </Field>
        )}
        {item.track_lots && dir === 'add' && !lot && (
          <Field label="Shade of the new batch">
            <Select value={shade} onChange={(e) => setShade(e.target.value)}>
              <option value="">No shade</option>
              {shades.map((s) => <option key={s.id} value={s.id}>{shadeText(s.code, s.name)}</option>)}
            </Select>
          </Field>
        )}
        <Field label={`Quantity (${item.unit})`}><Input type="number" min="0" step="any" value={n} onChange={(e) => setN(e.target.value)} /></Field>
        {dir === 'add' && item.avg_cost != null && <Field label="Price each, before GST" hint="Fill in for opening stock; empty keeps the average price"><Input type="number" min="0" step="any" value={cost} onChange={(e) => setCost(e.target.value)} /></Field>}
        <Field label="Why"><Input value={reason} onChange={(e) => setReason(e.target.value)} placeholder="e.g. Opening stock, count on 1 Jan" /></Field>
        {msg && <Notice tone={msg.tone}>{msg.text}</Notice>}
        <Button size="sm" onClick={save} disabled={!loc || !n || !reason.trim()}>Save correction</Button>
        {dir === 'remove' && <div><Badge tone="warn">Stock kept aside for orders cannot be taken away</Badge></div>}
      </div>
    </Card>
  );
}
