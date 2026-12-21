'use client';

// One order in production planning: the BOM of each line, the lock (standard orders and prototypes), and the
// total of what the order needs to buy or issue.

import Link from 'next/link';
import { useParams } from 'next/navigation';
import { useCallback, useEffect, useState } from 'react';
import { Badge, Button, Card, Notice, PageHeader, Table } from '@ms/ui/components';
import { supabase } from '@/lib/supabase';
import { rpcError, when } from '@/lib/sales';
import { dimsText } from '@/lib/design';
import MaterialStatus from '@/components/purchase/MaterialStatus';
import OutsideWorkStatus from '@/components/purchase/OutsideWorkStatus';
import { BOM_STATUS, BOM_TONE, ORDER_KIND, type BomRow, type MaterialNeed, type ProdOrderRow, qty } from '@/lib/production';

export default function ProductionOrderPage() {
  const { id } = useParams<{ id: string }>();
  const [order, setOrder] = useState<ProdOrderRow | null>(null);
  const [boms, setBoms] = useState<BomRow[]>([]);
  const [needs, setNeeds] = useState<MaterialNeed[]>([]);
  const [loaded, setLoaded] = useState(false);
  const [busy, setBusy] = useState(false);
  const [msg, setMsg] = useState<{ tone: 'ok' | 'bad'; text: string } | null>(null);

  const load = useCallback(async () => {
    const [o, b, n] = await Promise.all([
      supabase.from('production_order_list').select('*').eq('id', id).maybeSingle(),
      supabase.from('production_bom_list').select('*').eq('order_id', id).order('line_sort'),
      supabase.from('order_material_needs').select('*').eq('order_id', id).order('kind').order('item_name'),
    ]);
    setOrder((o.data as ProdOrderRow) || null);
    setBoms((b.data as BomRow[]) || []);
    setNeeds((n.data as MaterialNeed[]) || []);
    setLoaded(true);
  }, [id]);
  useEffect(() => { load(); }, [load]);

  const lock = async () => {
    setBusy(true);
    setMsg(null);
    const { error } = await supabase.rpc('os_bom_lock_order', { p_order: id });
    setMsg(error ? { tone: 'bad', text: rpcError(error) } : { tone: 'ok', text: 'Materials lists and making steps locked. Purchase and the factory work from them now.' });
    setBusy(false);
    load();
  };

  if (!loaded) return <p className="text-sm text-ms-muted">Loading…</p>;
  if (!order) return <Notice tone="bad">This order has no materials lists, or you cannot see production planning.</Notice>;

  const canEdit = boms.some((b) => b.can_edit);
  const drafts = boms.filter((b) => b.status === 'draft').length;
  const lockable = order.design_status === 'not_needed' && order.bom_status === 'checked' && canEdit;

  return (
    <>
      <PageHeader
        title={<>{order.number || 'Order'}{(order.order_kind === 'prototype' || order.contact_name) && <span className="text-ms-muted"> · {order.order_kind === 'prototype' ? 'Prototype' : order.contact_name}</span>}</>}
        subtitle={[ORDER_KIND[order.order_kind], order.brand_code, order.released_at && 'released ' + when(order.released_at, false),
          order.design_status === 'not_needed' ? 'standard items only: you lock the materials lists'
            : order.design_status === 'frozen' ? 'design frozen ' + when(order.design_frozen_at, false)
              : 'in design: the materials lists lock at the final design sign-off'].filter(Boolean).join(' · ')}
        actions={<div className="flex flex-wrap gap-2">
          <Badge tone={BOM_TONE[order.bom_status]}>{BOM_STATUS[order.bom_status]}</Badge>
          {order.npd_idea_id && <Link href={`/design/npd/${order.npd_idea_id}`}><Button variant="ghost" size="sm">New product idea</Button></Link>}
          {lockable && <Button onClick={lock} disabled={busy}>Lock materials and making steps</Button>}
        </div>}
      />
      {msg && <div className="mb-4"><Notice tone={msg.tone}>{msg.text}</Notice></div>}
      {order.design_status === 'not_needed' && order.bom_status === 'draft' && canEdit && (
        <div className="mb-4"><Notice>Check every line ({drafts} left), then lock them here.</Notice></div>
      )}
      <Card title="Lines">
        <ul className="divide-y divide-ms-line">
          {boms.map((b) => (
            <li key={b.id}>
              <Link href={`/production/boms/${b.id}`} className="flex flex-wrap items-start justify-between gap-3 py-3 hover:bg-ms-surface-2">
                <div className="min-w-0">
                  <div className="font-semibold">{b.line_qty} × {b.product_name || b.line_description || 'Line'}
                    {b.product_code && <span className="ml-2 text-xs text-ms-muted">{b.product_code}</span>}</div>
                  <div className="text-xs text-ms-muted">
                    {[dimsText(b.line_dims), b.sheet_name ? 'sheet: ' + b.sheet_name : 'no cost sheet', b.route_template_name && 'route: ' + b.route_template_name,
                      `${b.line_count} items · ${b.step_count} steps`, b.version > 1 && 'version ' + b.version].filter(Boolean).join(' · ')}
                  </div>
                  {b.customisation_note && <div className="mt-1 text-xs">Customisation: {b.customisation_note}</div>}
                  {b.issues.length > 0 && b.status === 'draft' && (
                    <ul className="mt-1 text-xs text-ms-bad">{b.issues.map((x) => <li key={x}>• {x}</li>)}</ul>
                  )}
                </div>
                <div className="text-right text-xs">
                  <Badge tone={BOM_TONE[b.status]}>{BOM_STATUS[b.status]}</Badge>
                  {b.checked_by_name && <div className="mt-1 text-ms-muted">checked by {b.checked_by_name}</div>}
                </div>
              </Link>
            </li>
          ))}
        </ul>
      </Card>
      <div className="mt-5">
        {order.bom_status === 'locked' && <div className="mt-4"><MaterialStatus orderId={order.id} locked /></div>}
        {order.bom_status === 'locked' && <div className="mt-4"><OutsideWorkStatus orderId={order.id} /></div>}
        <Card title="What this order needs">
          {needs.length === 0 ? <p className="text-sm text-ms-muted">No material or bought lines yet.</p> : (
            <Table head={['Item', 'Shade', 'Kind', 'Total']}>
              {needs.map((n, i) => (
                <tr key={i}>
                  <td>{n.item_name}</td>
                  <td>{n.shade_code ? `${n.shade_code} · ${n.shade_name}` : '—'}</td>
                  <td className="text-ms-muted">{n.kind === 'bought' ? 'Bought' : 'Material'}</td>
                  <td className="text-right font-semibold">{qty(n.total_qty, n.unit)}</td>
                </tr>
              ))}
            </Table>
          )}
          <p className="mt-2 text-xs text-ms-muted">Purchase plans from this list once the materials lists are locked.</p>
        </Card>
      </div>
    </>
  );
}
