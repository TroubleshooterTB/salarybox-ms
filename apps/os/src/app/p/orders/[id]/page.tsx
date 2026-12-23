'use client';

// One order from the partner's side: what was ordered, its status and dates. Owners see prices.
// A held order goes ahead by itself once the payment reaches us; "Check again" tries straight away.
import { useParams, useSearchParams } from 'next/navigation';
import { Suspense, useCallback, useEffect, useState } from 'react';
import { Badge, Button, Card, Notice, PageHeader, Table } from '@ms/ui/components';
import { supabase } from '@/lib/supabase';
import ProductPhoto from '@/components/products/ProductPhoto';
import { money, rpcError } from '@/lib/sales';
import { shortDate } from '@/lib/purchase';
import { ORDER_STATUS, orderProgress, type PartnerOrderRow } from '@/lib/partners';
import { usePartner } from '../../PartnerShell';

interface Line { id: string; image_path?: string | null; description: string; qty: number; finish_note: string | null; unit_mrp: number | null; discount_pct: number | null; amount: number | null }
interface View { order: PartnerOrderRow; lines: Line[]; can: { cancel: boolean; edit: boolean } }

export default function Page() { return <Suspense fallback={<p className="text-sm text-ms-muted">Loading…</p>}><PortalOrder /></Suspense>; }

function PortalOrder() {
  const { id } = useParams<{ id: string }>();
  const sent = useSearchParams().get('sent');
  const { home, reload } = usePartner();
  const [v, setV] = useState<View | null>(null);
  const [msg, setMsg] = useState<{ tone: 'ok' | 'bad' | 'warn'; text: string } | null>(null);
  const load = useCallback(async () => {
    const { data, error } = await supabase.rpc('os_partner_order_view', { p_id: id });
    if (error) setMsg({ tone: 'bad', text: rpcError(error) }); else setV(data as View);
  }, [id]);
  useEffect(() => { load(); }, [load]);
  useEffect(() => {
    if (sent === 'accepted') setMsg({ tone: 'ok', text: 'Sent and booked. We will keep you posted on the dates.' });
    else if (sent === 'to_review') setMsg({ tone: 'warn', text: 'Sent. We will price the custom items today and book the order.' });
    else if (sent === 'on_hold') setMsg({ tone: 'bad', text: 'Sent, but on hold for payment. It goes ahead by itself once the payment reaches us.' });
  }, [sent]);
  if (!v) return msg ? <Notice tone="bad">{msg.text}</Notice> : <p className="text-sm text-ms-muted">Loading…</p>;
  const o = v.order;
  const act = async (fn: 'retry' | 'cancel' | 'submit') => {
    const r = fn === 'retry' ? await supabase.rpc('os_partner_order_retry', { p_id: id })
      : fn === 'submit' ? await supabase.rpc('os_partner_order_submit', { p_id: id })
        : await supabase.rpc('os_partner_order_cancel', { p_id: id });
    if (r.error) setMsg({ tone: 'bad', text: rpcError(r.error) });
    else if (fn === 'retry' && r.data === 'on_hold') setMsg({ tone: 'warn', text: 'Still on hold: the payment has not reached us yet.' });
    else { setMsg(null); reload(); }
    load();
  };
  return (
    <>
      <PageHeader title={`Order ${o.number || '(not sent yet)'}`} subtitle={o.submitted_at ? `Placed ${shortDate(o.submitted_at)}` : 'Not sent yet'}
        actions={<Badge tone={ORDER_STATUS[o.status].tone}>{ORDER_STATUS[o.status].label}</Badge>} />
      {msg && <div className="mb-4"><Notice tone={msg.tone}>{msg.text}</Notice></div>}
      {o.status === 'on_hold' && o.hold_reason && <div className="mb-4"><Notice tone="bad">{o.hold_reason}. Pay the overdue amount and the order goes ahead by itself.</Notice></div>}
      {o.status === 'declined' && o.decision_note && <div className="mb-4"><Notice tone="bad">Declined: {o.decision_note}</Notice></div>}
      {o.order_id && (
        <Card title="Progress" className="mb-5">
          <div className="text-sm font-semibold">{orderProgress(o.order_status)}</div>
          <div className="mt-1 text-sm text-ms-muted">
            {o.delivered_at ? `Delivered ${shortDate(o.delivered_at)}` : o.dispatched_at ? `Left our factory ${shortDate(o.dispatched_at)}`
              : (o.forecast_date || o.promised_date) ? `Expected ready by ${shortDate(o.forecast_date || o.promised_date)}` : 'Dates follow once the factory plans it.'}
          </div>
          <div className="mt-1 text-xs text-ms-muted">Our order number: {o.order_number}</div>
        </Card>
      )}
      <Card title="Items">
        <Table head={['Item', 'Finish / note', 'Qty', 'MRP each', ...(home.owner ? ['Your discount', 'Amount'] : [])]}>
          {v.lines.map((l) => (
            <tr key={l.id} className="border-t border-ms-line">
              <td className="py-2 pr-3"><div className="flex items-center gap-3"><ProductPhoto catalogue={l.image_path} name={l.description} size="sm" /><div className="min-w-0">{l.description}</div></div></td>
              <td className="py-2 pr-3 text-xs">{l.finish_note || '—'}</td>
              <td className="py-2 pr-3">{l.qty}</td>
              <td className="py-2 pr-3">{l.unit_mrp ? money(l.unit_mrp) : 'we will price it'}</td>
              {home.owner && <><td className="py-2 pr-3">{l.discount_pct != null ? `${l.discount_pct}%` : '—'}</td><td className="py-2 pr-3">{money(l.amount)}</td></>}
            </tr>
          ))}
        </Table>
        {home.owner && o.total != null && <div className="mt-3 text-sm font-semibold">Total {money(o.total)} incl. GST</div>}
        <div className="mt-2 text-sm text-ms-muted">Deliver to {o.deliver_to === 'customer' ? `${o.customer_name || 'your customer'}${o.site_city ? `, ${o.site_city}` : ''}` : 'your store'}.</div>
      </Card>
      <div className="mt-4 flex gap-2">
        {o.status === 'draft' && <Button onClick={() => act('submit')}>Send order</Button>}
        {o.status === 'on_hold' && <Button onClick={() => act('retry')}>I have paid: check again</Button>}
        {v.can.cancel && <Button variant="ghost" onClick={() => act('cancel')}>Cancel this order</Button>}
      </div>
    </>
  );
}
