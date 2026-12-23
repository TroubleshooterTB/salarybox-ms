'use client';

// One partner order from our side: the items, the partner's credit position, and the decision. Custom items need
// an MRP (the partner's discount then applies); a credit hold is released only by the GM or MD, with a reason.
import Link from 'next/link';
import { useParams } from 'next/navigation';
import { useCallback, useEffect, useState } from 'react';
import { Badge, Button, Card, Field, Input, Notice, PageHeader, Stat, Table } from '@ms/ui/components';
import { supabase } from '@/lib/supabase';
import ProductPhoto from '@/components/products/ProductPhoto';
import { money, moneyShort, rpcError } from '@/lib/sales';
import { shortDate } from '@/lib/purchase';
import { ORDER_STATUS, orderProgress, type Exposure, type PartnerOrderRow } from '@/lib/partners';

interface Line { id: string; image_path?: string | null; product_id: string | null; description: string; qty: number; finish_note: string | null; unit_mrp: number | null; discount_pct: number | null; amount: number | null }
interface View { order: PartnerOrderRow; lines: Line[]; exposure: Exposure | null; can: { decide: boolean; release: boolean; edit: boolean; cancel: boolean } }

export default function NetworkOrderPage() {
  const { id } = useParams<{ id: string }>();
  const [v, setV] = useState<View | null>(null);
  const [err, setErr] = useState('');
  const [prices, setPrices] = useState<Record<string, string>>({});
  const [note, setNote] = useState('');
  const [busy, setBusy] = useState(false);
  const load = useCallback(async () => {
    const { data, error } = await supabase.rpc('os_partner_order_view', { p_id: id });
    if (error) setErr(rpcError(error)); else setV(data as View);
  }, [id]);
  useEffect(() => { load(); }, [load]);
  if (err && !v) return <Card><p className="text-sm text-ms-muted">{err}</p></Card>;
  if (!v) return <p className="text-sm text-ms-muted">Loading…</p>;
  const o = v.order; const ex = v.exposure;
  const decide = async (accept: boolean) => {
    setBusy(true); setErr('');
    const list = v.lines.filter((l) => !l.product_id).map((l) => ({ line_id: l.id, unit_mrp: prices[l.id] || l.unit_mrp }));
    const { error } = await supabase.rpc('os_partner_order_decide', { p_id: id, p: { accept, note, prices: list } });
    setBusy(false);
    if (error) setErr(rpcError(error)); else { setNote(''); load(); }
  };
  return (
    <>
      <PageHeader title={`Partner order ${o.number || ''}`} subtitle={`${o.partner_name} · placed ${shortDate(o.submitted_at)}`}
        actions={<Badge tone={ORDER_STATUS[o.status].tone}>{ORDER_STATUS[o.status].label}</Badge>} />
      {o.hold_reason && o.status === 'on_hold' && <div className="mb-4"><Notice tone="bad">{o.hold_reason}. It goes ahead by itself once they pay.</Notice></div>}
      {o.decision_note && <div className="mb-4"><Notice>{o.decision_note}</Notice></div>}
      {ex && (
        <div className="mb-4 grid grid-cols-2 gap-3 sm:grid-cols-4">
          <Stat label="Their balance" value={moneyShort(ex.balance)} />
          <Stat label="Overdue" value={moneyShort(ex.overdue)} />
          <Stat label="Credit left" value={ex.limit > 0 ? moneyShort(ex.available) : '—'} note={ex.limit > 0 ? `of ${moneyShort(ex.limit)}` : 'pays before dispatch'} />
          <Stat label="This order" value={money(o.total)} note={o.total_mrp ? `MRP ${moneyShort(o.total_mrp)}` : undefined} />
        </div>
      )}
      <Card title="Items">
        <Table head={['Item', 'Qty', 'Finish / note', 'MRP each', 'Discount', 'Amount']}>
          {v.lines.map((l) => (
            <tr key={l.id} className="border-t border-ms-line align-top">
              <td className="py-2 pr-3"><div className="flex items-center gap-3"><ProductPhoto catalogue={l.image_path} name={l.description} size="sm" /><div className="min-w-0">{l.description}{!l.product_id && <div><Badge tone="warn">Custom</Badge></div>}</div></div></td>
              <td className="py-2 pr-3">{l.qty}</td>
              <td className="py-2 pr-3 text-xs">{l.finish_note || '—'}</td>
              <td className="py-2 pr-3">{!l.product_id && v.can.decide
                ? <Input className="w-28" value={prices[l.id] ?? (l.unit_mrp ? String(l.unit_mrp) : '')} onChange={(e) => setPrices({ ...prices, [l.id]: e.target.value })} placeholder="MRP ₹" />
                : money(l.unit_mrp)}</td>
              <td className="py-2 pr-3">{l.discount_pct != null ? `${l.discount_pct}%` : '—'}</td>
              <td className="py-2 pr-3">{money(l.amount)}</td>
            </tr>
          ))}
        </Table>
        <div className="mt-3 text-sm">
          Deliver to: {o.deliver_to === 'customer' ? `their customer ${o.customer_name || ''}${o.site_city ? `, ${o.site_city}` : ''} (we deliver and install)` : 'their store'}
        </div>
      </Card>
      {v.can.decide && (
        <Card title={o.status === 'on_hold' ? 'Release the hold' : 'Price and accept'} className="mt-5">
          {o.status === 'on_hold' && !v.can.release && <p className="mb-2 text-sm text-ms-muted">Only the GM or MD release a credit hold. You can decline it.</p>}
          <Field label="Note to the partner" hint={o.status === 'on_hold' ? 'A reason is needed to release' : 'Needed to decline'}>
            <Input value={note} onChange={(e) => setNote(e.target.value)} />
          </Field>
          {err && <div className="mt-3"><Notice tone="bad">{err}</Notice></div>}
          <div className="mt-3 flex gap-2">
            {(o.status === 'to_review' || v.can.release) && <Button onClick={() => decide(true)} disabled={busy}>{o.status === 'on_hold' ? 'Release and book' : 'Accept and book'}</Button>}
            <Button variant="danger" onClick={() => decide(false)} disabled={busy}>Decline</Button>
          </div>
        </Card>
      )}
      {o.order_id && (
        <Card title="Booked order" className="mt-5">
          <p className="text-sm"><Link className="underline" href={`/orders/${o.order_id}`}>{o.order_number}</Link> · {orderProgress(o.order_status)}
            {o.promised_date && <> · promised {shortDate(o.promised_date)}</>}</p>
          <p className="mt-1 text-xs text-ms-muted">It runs like any order: design, factory, dispatch and invoice. The partner follows it on their portal.</p>
        </Card>
      )}
    </>
  );
}
