'use client';

// Give materials to the factory for an order, from what is kept aside for it, and take back what was not used.

import Link from 'next/link';
import { useCallback, useEffect, useMemo, useState } from 'react';
import { Badge, Button, Card, Input, Notice, PageHeader } from '@ms/ui/components';
import { supabase } from '@/lib/supabase';
import { allPages } from '@/lib/allRows';
import { rpcError, when } from '@/lib/sales';
import { useWorkspaceAccess } from '@/components/os/WorkspaceShell';
import { qty, shadeText, type MaterialStatus } from '@/lib/purchase';
import { pcs, type MaterialRequest } from '@/lib/floor';

interface Hold {
  id: string; order_id: string; order_number: string | null; contact_name: string | null; item_id: string; item_name: string; unit: string;
  lot_id: string | null; lot_no: string | null; shade_code: string | null; shade_name: string | null; held_qty: number; issued_qty: number;
}

export default function GiveToFactory() {
  const access = useWorkspaceAccess();
  const canMove = access.can('inventory', 'edit');
  const [holds, setHolds] = useState<Hold[]>([]);
  const [status, setStatus] = useState<MaterialStatus[]>([]);
  const [loaded, setLoaded] = useState(false);
  const [orderId, setOrderId] = useState<string | null>(null);
  const [q, setQ] = useState('');

  const load = useCallback(async () => {
    const [h, s] = await Promise.all([
      allPages(() => supabase.from('order_stock_holds').select('*').order('order_number').order('id')),
      allPages(() => supabase.from('order_material_status').select('*').order('order_id').order('item_id')),
    ]);
    setHolds((h.data as Hold[]) || []);
    setStatus((s.data as MaterialStatus[]) || []);
    setLoaded(true);
  }, []);
  useEffect(() => { load(); }, [load]);

  const orders = useMemo(() => {
    const m = new Map<string, { id: string; number: string | null; contact: string | null; held: number; short: number }>();
    for (const s of status) {
      const o = m.get(s.order_id) || { id: s.order_id, number: s.order_number, contact: null, held: 0, short: 0 };
      if (Number(s.reserved_qty) > 0) o.held += 1;
      if (Number(s.short_qty) > 0) o.short += 1;
      m.set(s.order_id, o);
    }
    for (const h of holds) { const o = m.get(h.order_id); if (o) o.contact = h.contact_name; }
    return [...m.values()].sort((a, b) => (a.number || '').localeCompare(b.number || ''));
  }, [status, holds]);
  const s = q.trim().toLowerCase();
  const shownOrders = orders.filter((o) => !s || [o.number, o.contact].some((x) => x?.toLowerCase().includes(s)));
  const open = orders.find((o) => o.id === orderId);

  if (!loaded) return <p className="text-sm text-ms-muted">Loading…</p>;
  if (open) {
    const oh = holds.filter((h) => h.order_id === open.id);
    const os = status.filter((x) => x.order_id === open.id && Number(x.short_qty) > 0);
    return (
      <>
        <div className="mb-2 text-sm"><button onClick={() => setOrderId(null)} className="text-ms-muted hover:text-ms-ink">← All orders</button></div>
        <PageHeader title={open.number || 'Order'} subtitle={[open.contact, 'materials kept aside in the store for this order'].filter(Boolean).join(' · ')}
          actions={<Link href={`/production/orders/${open.id}`}><Button variant="ghost">Materials list</Button></Link>} />
        {oh.length === 0 ? <Notice>Nothing is kept aside for this order yet.</Notice> : (
          <ul className="space-y-2">{oh.map((h) => <HoldRow key={h.id} h={h} canMove={canMove} onDone={load} />)}</ul>
        )}
        {os.length > 0 && (
          <Card title="Still waiting for" className="mt-4">
            <ul className="divide-y divide-ms-line text-sm">
              {os.map((x) => (
                <li key={x.item_id + (x.finish_option_id || '')} className="flex items-center justify-between gap-2 py-2">
                  <span>{x.item_name}{x.shade_code ? <span className="text-ms-muted"> · {shadeText(x.shade_code, x.shade_name)}</span> : null}</span>
                  <span className="text-xs">{qty(x.short_qty, x.unit)} short{Number(x.on_po_qty) > 0 ? (x.po_not_approved ? ' · order not approved yet' : ` · ${qty(x.on_po_qty, x.unit)} on order`) : ' · not ordered yet'}</span>
                </li>
              ))}
            </ul>
          </Card>
        )}
      </>
    );
  }

  return (
    <>
      <PageHeader title="Give to factory" subtitle="Orders whose materials list is locked. Open one to give its kept-aside materials to the factory, or take back what was not used." />
      <FloorAsks />
      <Input value={q} onChange={(e) => setQ(e.target.value)} placeholder="Search order or customer" className="mb-3 w-full" />
      {shownOrders.length === 0 ? <Notice>No orders with locked materials lists yet.</Notice> : (
        <ul className="space-y-2">
          {shownOrders.map((o) => (
            <li key={o.id}>
              <button onClick={() => setOrderId(o.id)} className="flex w-full items-center justify-between gap-3 rounded-ms border border-ms-line bg-ms-surface p-4 text-left active:bg-ms-bg">
                <div className="min-w-0"><div className="font-bold">{o.number}</div><div className="truncate text-xs text-ms-muted">{o.contact || ''}</div></div>
                <div className="flex shrink-0 gap-1">
                  {o.held > 0 && <Badge tone="ok">{o.held} ready</Badge>}
                  {o.short > 0 && <Badge tone="warn">{o.short} waiting</Badge>}
                </div>
              </button>
            </li>
          ))}
        </ul>
      )}
    </>
  );
}

function HoldRow({ h, canMove, onDone }: { h: Hold; canMove: boolean; onDone: () => void }) {
  const [n, setN] = useState(String(Number(h.held_qty) || ''));
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState('');
  const act = async (fn: 'os_stock_issue' | 'os_stock_return') => {
    setBusy(true); setError('');
    const { error: e } = await supabase.rpc(fn, { p_order: h.order_id, p_item: h.item_id, p_lot: h.lot_id, p_qty: Number(n) });
    setBusy(false);
    if (e) setError(rpcError(e)); else onDone();
  };
  return (
    <li className="rounded-ms border border-ms-line bg-ms-surface p-3">
      <div className="flex items-start justify-between gap-2">
        <div className="min-w-0">
          <div className="font-semibold">{h.item_name}</div>
          <div className="text-xs text-ms-muted">{[shadeText(h.shade_code, h.shade_name), h.lot_no ? 'batch ' + h.lot_no : null].filter(Boolean).join(' · ') || 'no batch'}</div>
        </div>
        <div className="text-right text-xs">
          <div className="font-semibold">{qty(h.held_qty, h.unit)} in store</div>
          {Number(h.issued_qty) > 0 && <div className="text-ms-muted">{qty(h.issued_qty, h.unit)} given</div>}
        </div>
      </div>
      {canMove && (
        <div className="mt-2 flex flex-wrap items-center gap-2">
          <Input type="number" inputMode="decimal" min="0" step="any" value={n} onChange={(e) => setN(e.target.value)} className="w-28" aria-label={`Quantity in ${h.unit}`} />
          <span className="text-sm text-ms-muted">{h.unit}</span>
          <Button size="sm" disabled={busy || !Number(n)} onClick={() => act('os_stock_issue')}>Give to factory</Button>
          {Number(h.issued_qty) > 0 && <Button size="sm" variant="ghost" disabled={busy || !Number(n)} onClick={() => act('os_stock_return')}>Take back</Button>}
        </div>
      )}
      {error && <div className="mt-2"><Notice tone="bad">{error}</Notice></div>}
    </li>
  );
}

// Material the factory floor asked for (from the tablet or a supervisor)
function FloorAsks() {
  const [rows, setRows] = useState<MaterialRequest[]>([]);
  const [error, setError] = useState('');
  const load = useCallback(async () => {
    const { data } = await supabase.from('material_request_list').select('*').eq('status', 'open').order('created_at');
    setRows((data as MaterialRequest[]) || []);
  }, []);
  useEffect(() => { load(); const t = setInterval(load, 60000); return () => clearInterval(t); }, [load]);
  const close = async (id: string, status: 'done' | 'cancelled') => {
    const note = status === 'cancelled' ? window.prompt('Why can it not be given?') : null;
    if (status === 'cancelled' && !note) return;
    const { error: e } = await supabase.rpc('os_material_request_close', { p_id: id, p_status: status, p_note: note });
    if (e) setError(rpcError(e)); else load();
  };
  if (rows.length === 0) return null;
  return (
    <Card title={`Asked for by the factory (${rows.length})`} className="mb-4">
      {error && <div className="mb-2"><Notice tone="bad">{error}</Notice></div>}
      <ul className="divide-y divide-ms-line">
        {rows.map((r) => (
          <li key={r.id} className="flex flex-wrap items-center justify-between gap-2 py-3">
            <div className="min-w-0">
              <div className="font-bold">{r.description}{r.qty != null ? ` · ${pcs(r.qty)} ${r.unit || ''}` : ''}</div>
              <div className="text-xs text-ms-muted">{[r.requested_by_name, r.work_centre_name, r.card_number, r.order_number].filter(Boolean).join(' · ')} · {when(r.created_at)}</div>
              {r.note && <div className="text-xs">{r.note}</div>}
            </div>
            {r.can_close && <div className="flex gap-1">
              <Button size="sm" onClick={() => close(r.id, 'done')}>Given</Button>
              <Button size="sm" variant="ghost" onClick={() => close(r.id, 'cancelled')}>Cannot give</Button>
            </div>}
          </li>
        ))}
      </ul>
    </Card>
  );
}
